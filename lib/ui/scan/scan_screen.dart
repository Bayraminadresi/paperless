import 'dart:io';

import 'package:camera/camera.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:paperless/data/models.dart';
import 'package:paperless/scan/corner_smoother.dart';
import 'package:paperless/scan/cv_service.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/library/library_screen.dart' show AppLogo;
import 'package:paperless/ui/scan/crop_screen.dart';
import 'package:paperless/ui/scan/pages_screen.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final ScanSession _session = ScanSession.instance;
  CameraController? _controller;
  bool _loading = true;
  bool _denied = false;
  String? _error;
  bool _torch = false;
  bool _busy = false;

  // Canlı algılama
  List<Offset>? _quad; // ekran (portre) normalize koordinatları
  bool _streaming = false;
  bool _detecting = false;
  final CornerSmoother _smoother = CornerSmoother();
  int _lastFrameMs = 0;
  Animation<double>? _secAnim;

  // Otomatik çekim
  bool _auto = true; // capture_mode == 'auto'
  bool _autoDetectOn = true; // auto_detect ayarı
  List<Offset>? _stableRef;
  int _stableSinceMs = 0;
  int _cooldownUntilMs = 0;

  bool get _autoActive => _auto && _autoDetectOn;

  @override
  void initState() {
    super.initState();
    _loadMode();
    _initCamera();
  }

  Future<void> _loadMode() async {
    final v = await Services.settings.get('capture_mode', 'auto');
    if (!mounted) return;
    setState(() => _auto = v != 'manual');
  }

  Future<void> _setAuto(bool value) async {
    setState(() => _auto = value);
    _stableRef = null;
    await Services.settings.set('capture_mode', value ? 'auto' : 'manual');
  }

  static bool _isStable(List<Offset> a, List<Offset> b) {
    for (var i = 0; i < 4; i++) {
      if ((a[i].dx - b[i].dx).abs() >= 0.02 ||
          (a[i].dy - b[i].dy).abs() >= 0.02) {
        return false;
      }
    }
    return true;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Üstüne ekran açılınca akışı durdur, kapanınca yeniden başlat.
    final a = ModalRoute.of(context)?.secondaryAnimation;
    if (a != _secAnim) {
      _secAnim?.removeStatusListener(_onCoveredStatus);
      _secAnim = a;
      a?.addStatusListener(_onCoveredStatus);
    }
  }

  @override
  void dispose() {
    _secAnim?.removeStatusListener(_onCoveredStatus);
    _streaming = false;
    final c = _controller;
    if (c != null) {
      // Meşale açık kalmasın: önce kapat, sonra denetleyiciyi bırak.
      c
          .setFlashMode(FlashMode.off)
          .catchError((_) {})
          .whenComplete(c.dispose);
    }
    super.dispose();
  }

  void _onCoveredStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward) {
      _stopStream();
    } else if (status == AnimationStatus.dismissed) {
      _trimIdPages();
      _startStream();
    }
  }

  /// Kimlik modunda kırpma uygulanmadan dönülürse fazla sayfayı siler
  /// (kural: `pages.length == idStep.index`).
  void _trimIdPages() {
    if (_session.mode != ScanMode.idCard || _session.idStep == IdStep.done) {
      return;
    }
    while (_session.pages.length > _session.idStep.index) {
      _session.removeAt(_session.pages.length - 1);
    }
  }

  Future<void> _startStream() async {
    final c = _controller;
    if (c == null || _streaming || !mounted || !c.value.isInitialized) return;
    final setting = await Services.settings.get('auto_detect', 'true');
    final detectOn = setting != 'false';
    if (mounted && detectOn != _autoDetectOn) {
      setState(() => _autoDetectOn = detectOn);
    }
    if (!detectOn || !mounted || _streaming) return;
    _streaming = true;
    _stableRef = null;
    _cooldownUntilMs = DateTime.now().millisecondsSinceEpoch + 2000;
    try {
      await c.startImageStream(_onFrame);
    } on CameraException {
      _streaming = false;
    }
  }

  Future<void> _stopStream() async {
    final c = _controller;
    if (c == null || !_streaming) return;
    _streaming = false;
    _smoother.reset();
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } on CameraException {
      // yok say
    }
    if (mounted) setState(() => _quad = null);
  }

  Future<void> _onFrame(CameraImage image) async {
    if (_detecting) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastFrameMs < 100) return; // ~10 kare/sn
    _lastFrameMs = now;
    _detecting = true;
    var shoot = false;
    try {
      final plane = image.planes[0];
      final quad = await CvService.detectQuadFromY(
        plane.bytes,
        image.width,
        image.height,
        plane.bytesPerRow,
      );
      if (!mounted || !_streaming) return;
      final screenQuad = quad == null ? null : _toScreen(quad);
      final shown = _smoother.update(screenQuad);
      setState(() => _quad = shown);
      // Otomatik çekim yalnız gerçek algılamaya bakar (tutulan çerçeveye değil).
      shoot = _checkStable(screenQuad == null ? null : shown, now);
    } catch (_) {
      // tek kare hatası önemsiz
    } finally {
      _detecting = false;
    }
    if (shoot && mounted) _capture();
  }

  /// Köşeler ≥1 sn sabitse true döner (otomatik mod, bekleme dışında).
  bool _checkStable(List<Offset>? q, int now) {
    if (!_autoActive || q == null || q.length != 4) {
      _stableRef = null;
      return false;
    }
    final ref = _stableRef;
    if (ref == null || !_isStable(ref, q)) {
      _stableRef = q;
      _stableSinceMs = now;
      return false;
    }
    if (now < _cooldownUntilMs || _busy) return false;
    if (now - _stableSinceMs < 1000) return false;
    _stableRef = null;
    return true;
  }

  /// Sensör normalize (x,y) → portre ekran normalize. 90° için (1−y, x).
  List<Offset> _toScreen(List<Offset> q) {
    final o = _controller?.description.sensorOrientation ?? 90;
    Offset m(Offset p) => switch (o) {
          90 => Offset(1 - p.dy, p.dx),
          180 => Offset(1 - p.dx, 1 - p.dy),
          270 => Offset(p.dy, 1 - p.dx),
          _ => p,
        };
    return [for (final p in q) m(p)];
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Kamera bulunamadı.';
        });
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        ResolutionPreset.max,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      try {
        await controller.setFlashMode(FlashMode.off);
      } on CameraException {
        // yok say
      }
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
      _startStream();
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (e.code.contains('Denied') || e.code.contains('Restricted')) {
          _denied = true;
        } else {
          _error = e.description ?? e.code;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleTorch() async {
    final c = _controller;
    if (c == null) return;
    final next = !_torch;
    try {
      await c.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() => _torch = next);
    } on CameraException catch (e) {
      if (mounted) _snack('Flaş açılamadı: ${e.description ?? e.code}');
    }
  }

  Future<void> _turnTorchOff() async {
    final c = _controller;
    if (c == null || !_torch) return;
    try {
      await c.setFlashMode(FlashMode.off);
    } on CameraException {
      // yok say
    }
    if (mounted) setState(() => _torch = false);
  }

  /// Dosyayı oturum klasörüne kopyalar, oturuma ekler, sayfa indeksini döner.
  Future<int> _copyToSession(String srcPath) async {
    final dir = await Services.files.sessionDir();
    var ext = p.extension(srcPath);
    if (ext.isEmpty) ext = '.jpg';
    final dest = p.join(
      dir.path,
      'raw_${DateTime.now().microsecondsSinceEpoch}$ext',
    );
    await File(srcPath).copy(dest);
    return _session.addPage(dest);
  }

  void _openTemp(int index) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CropScreen(pageIndex: index)),
    );
  }

  void _openPages() {
    if (_session.pages.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const PagesScreen()),
    );
  }

  Future<void> _capture() async {
    final c = _controller;
    if (c == null || _busy || c.value.isTakingPicture) return;
    setState(() => _busy = true);
    int? index;
    try {
      await _stopStream();
      final shot = await c.takePicture();
      await _turnTorchOff();
      index = await _copyToSession(shot.path);
    } on CameraException catch (e) {
      if (mounted) _snack('Çekim başarısız: ${e.description ?? e.code}');
    } catch (e) {
      if (mounted) _snack('Çekim başarısız: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (index != null && mounted) {
      _openTemp(index);
    } else {
      _startStream();
    }
  }

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    setState(() => _busy = true);
    int? index;
    var imported = false;
    try {
      // Kimlik kartında yüzler sırayla, tek tek alınır.
      final single =
          _session.mode == ScanMode.idCard && _session.idStep != IdStep.done;
      final List<XFile> picked;
      if (single) {
        final one = await ImagePicker().pickImage(source: ImageSource.gallery);
        picked = [?one];
      } else {
        picked = await ImagePicker().pickMultiImage();
      }
      if (picked.length == 1) {
        index = await _copyToSession(picked.first.path);
      } else if (picked.length > 1 && mounted) {
        imported = await _importAll([for (final f in picked) f.path]);
      }
    } catch (e) {
      if (mounted) _snack('Galeriden alınamadı: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (index != null) {
      _openTemp(index);
    } else if (imported) {
      _openPages();
    }
  }

  /// Birden çok görüntüyü sırayla ekler; her biri kırpma ekranı açılmadan
  /// otomatik kırpılır (kenar bulunamazsa tam sayfa). Eklenen varsa true döner.
  Future<bool> _importAll(List<String> paths) async {
    final done = ValueNotifier<int>(0);
    final navigator = Navigator.of(context, rootNavigator: true);
    final dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: ValueListenableBuilder<int>(
            valueListenable: done,
            builder: (_, n, _) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(value: n / paths.length),
                const SizedBox(height: 16),
                Text('Sayfalar hazırlanıyor ($n/${paths.length})'),
              ],
            ),
          ),
        ),
      ),
    );
    navigator.push(dialog);
    var failed = 0;
    try {
      final detect =
          await Services.settings.get('auto_detect', 'true') != 'false';
      final dir = await Services.files.sessionDir();
      for (final path in paths) {
        PageDraft? page;
        try {
          page = _session.pages[await _copyToSession(path)];
          final quad =
              detect ? await CvService.detectQuad(page.rawPath) : null;
          final corners = quad ?? CvService.fullPage;
          final out = p.join(dir.path, 'cropped_${page.id}.jpg');
          await CvService.warp(page.rawPath, corners, out);
          page.corners = List.of(corners);
          page.croppedPath = out;
        } catch (_) {
          failed++;
          if (page != null) _session.removeAt(_session.pages.indexOf(page));
        }
        done.value++;
      }
    } finally {
      if (dialog.isActive) navigator.removeRoute(dialog);
    }
    if (failed > 0 && mounted) _snack('$failed görüntü açılamadı');
    return failed < paths.length;
  }

  Future<void> _confirmExit() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Taramayı iptal et?'),
        content: Text('${_session.pages.length} sayfa silinecek.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hayır'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Evet, iptal et'),
          ),
        ],
      ),
    );
    if (ok == true) {
      final append = _session.appendToScanId != null;
      await _session.clear();
      if (!mounted) return;
      if (append) {
        Navigator.of(context).pop();
      } else {
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    }
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: _session,
      builder: (context, _) {
        return PopScope(
          canPop: _session.pages.isEmpty,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) _confirmExit();
          },
          child: Scaffold(
            appBar: _buildAppBar(cs, tt),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
              children: [
                _buildViewport(cs, tt),
                const SizedBox(height: 24),
                _buildModes(cs, tt),
                const SizedBox(height: 16),
                _buildScanModes(cs),
              ],
            ),
            bottomNavigationBar: _buildBottomBar(cs, tt),
          ),
        );
      },
    );
  }

  PreferredSizeWidget _buildAppBar(ColorScheme cs, TextTheme tt) {
    return AppBar(
      backgroundColor: cs.surface.withValues(alpha: 0.85),
      surfaceTintColor: const Color(0x00000000),
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 64,
      centerTitle: true,
      leadingWidth: 104,
      leading: Row(
        children: [
          const SizedBox(width: 4),
          IconButton(
            tooltip: 'Geri',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
          ),
          const AppLogo(),
        ],
      ),
      title: Text(
        'Tara',
        style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _buildViewport(ColorScheme cs, TextTheme tt) {
    final height = MediaQuery.sizeOf(context).height * 0.56;
    return Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [cs.inverseSurface, cs.tertiary],
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(child: _buildPreview()),
          if (_quad != null)
            Positioned(
              top: 16,
              left: 16,
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: const Color(0x26FFFFFF),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.check_circle,
                      size: 16,
                      color: Color(0xFFFFFFFF),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Belge algılandı',
                      style: tt.labelSmall?.copyWith(
                        color: const Color(0xFFFFFFFF),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_session.mode == ScanMode.idCard &&
              _session.idStep != IdStep.done)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xCC000000),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  _session.idStep == IdStep.front
                      ? 'Kimlik kartının ÖN yüzünü çek'
                      : 'Şimdi ARKA yüzünü çek',
                  textAlign: TextAlign.center,
                  style: tt.titleSmall?.copyWith(
                    color: const Color(0xFFFFFFFF),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          if (_controller != null)
            Positioned(
              top: 8,
              right: 8,
              child: Material(
                color: const Color(0x26FFFFFF),
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _toggleTorch,
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Icon(
                      _torch ? Icons.flash_on : Icons.flash_off,
                      size: 22,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPreview() {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFFFFFFFF)),
      );
    }
    if (_denied || _error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.no_photography, color: Colors.white70, size: 56),
              const SizedBox(height: 16),
              Text(
                _denied
                    ? 'Kamera izni verilmedi. Belge taramak için kameraya erişim gerekir; izni uygulama ayarlarından açabilir veya galeriden görüntü seçebilirsin.'
                    : 'Kamera açılamadı: $_error',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _pickFromGallery,
                icon: const Icon(Icons.photo_library),
                label: const Text('Galeriden seç'),
              ),
            ],
          ),
        ),
      );
    }
    final c = _controller!;
    // Önizleme yatay (sensör) boyutta gelir; portre için en/boy yer değiştirir.
    final size = c.value.previewSize ?? const Size(1280, 720);
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: size.height,
        height: size.width,
        child: Stack(
          children: [
            CameraPreview(c),
            Positioned.fill(
              child: IgnorePointer(
                child: _quad == null
                    ? const SizedBox.expand()
                    : TweenAnimationBuilder<List<Offset>>(
                        tween: _QuadTween(_quad!),
                        duration: const Duration(milliseconds: 120),
                        builder: (context, q, _) =>
                            CustomPaint(painter: _QuadPainter(q)),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(
    ColorScheme cs,
    TextTheme tt,
    String label,
    bool selected,
    VoidCallback? onTap,
  ) {
    return Material(
      color: selected ? cs.primaryContainer : cs.surfaceContainerLow,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          height: 56,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          alignment: Alignment.center,
          child: Text(
            label,
            style: tt.labelLarge?.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModes(ColorScheme cs, TextTheme tt) {
    return Row(
      children: [
        Expanded(
          child: _pill(
            cs,
            tt,
            'Otomatik algıla',
            _autoActive,
            _autoDetectOn ? () => _setAuto(true) : null,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _pill(cs, tt, 'Manuel', !_autoActive, () => _setAuto(false)),
        ),
      ],
    );
  }

  /// Belge modu seçici (ScanMode). Sayfa varken değiştirilemez.
  Widget _buildScanModes(ColorScheme cs) {
    final locked = _session.pages.isNotEmpty;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final m in ScanMode.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(m.label),
                selected: _session.mode == m,
                onSelected: locked ? null : (_) => _session.mode = m,
              ),
            ),
        ],
      ),
    );
  }

  Widget _squareButton(
    ColorScheme cs,
    IconData icon,
    String tooltip,
    VoidCallback? onTap, {
    int badge = 0,
  }) {
    return Tooltip(
      message: tooltip,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: cs.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onTap,
              child: SizedBox(
                width: 56,
                height: 56,
                child: Icon(icon, size: 26, color: cs.onSurface),
              ),
            ),
          ),
          if (badge > 0)
            Positioned(
              top: -4,
              right: -4,
              child: Container(
                constraints: const BoxConstraints(minWidth: 20),
                height: 20,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$badge',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: cs.onPrimaryContainer,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(ColorScheme cs, TextTheme tt) {
    return Container(
      color: cs.surface.withValues(alpha: 0.9),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 96,
          child: Row(
            children: [
              Expanded(
                child: Center(
                  child: _squareButton(
                    cs,
                    Icons.photo_library,
                    'Galeriden al',
                    _pickFromGallery,
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: _controller == null
                      ? const SizedBox(width: 80, height: 80)
                      : GestureDetector(
                          onTap: _capture,
                          child: Opacity(
                            opacity: _busy ? 0.5 : 1,
                            child: Container(
                              width: 80,
                              height: 80,
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: cs.primaryContainer,
                                  width: 4,
                                ),
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: cs.primaryContainer,
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              Expanded(
                child: Center(
                  child: _squareButton(
                    cs,
                    Icons.layers,
                    'Sayfalar',
                    _session.pages.isEmpty ? null : _openPages,
                    badge: _session.pages.length,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuadTween extends Tween<List<Offset>> {
  _QuadTween(List<Offset> end) : super(end: end);

  @override
  List<Offset> lerp(double t) {
    final e = end!;
    final b = begin ?? e;
    return [for (var i = 0; i < 4; i++) Offset.lerp(b[i], e[i], t)!];
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter(this.quad);

  final List<Offset>? quad;

  @override
  void paint(Canvas canvas, Size size) {
    final q = quad;
    if (q == null || q.length != 4) return;
    final path = Path()
      ..moveTo(q[0].dx * size.width, q[0].dy * size.height);
    for (var i = 1; i < 4; i++) {
      path.lineTo(q[i].dx * size.width, q[i].dy * size.height);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = const Color(0x38A8C8FF));
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFFA8C8FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.quad != quad;
}
