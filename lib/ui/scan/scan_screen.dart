import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:paperless/data/models.dart';
import 'package:paperless/data/screen_service.dart';
import 'package:paperless/scan/book_detector.dart';
import 'package:paperless/scan/book_scanner.dart';
import 'package:paperless/scan/continuous_scanner.dart';
import 'package:paperless/scan/corner_smoother.dart';
import 'package:paperless/scan/cv_service.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/scan/sharpness.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/library/library_screen.dart' show AppLogo;
import 'package:paperless/ui/scan/crop_screen.dart';
import 'package:paperless/ui/scan/pages_screen.dart';
import 'package:uuid/uuid.dart';

enum CaptureMode {
  /// Sayfa sabit durunca çeker, kırpma ekranını açar.
  auto('Otomatik'),

  /// Sayfalar çevrildikçe art arda çeker.
  continuous('Sürekli'),
  manual('Manuel');

  const CaptureMode(this.label);

  final String label;
}

/// Sürekli taramada çekilip kırpılmış, henüz oturuma eklenmemiş sayfa.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final ScanSession _session = ScanSession.instance;
  CameraController? _controller;
  bool _loading = true;
  bool _denied = false;
  String? _error;
  bool _torch = false;
  bool _busy = false;

  /// Üstte başka ekran (kırpma, sayfalar) açıkken akış başlamaz.
  bool _covered = false;

  /// Arka plana geçerken kamera bırakıldı; dönünce yeniden açılır.
  bool _released = false;

  // Canlı algılama
  List<Offset>? _quad; // ekran (portre) normalize koordinatları
  bool _streaming = false;
  bool _detecting = false;
  final CornerSmoother _smoother = CornerSmoother();
  int _lastFrameMs = 0;
  Animation<double>? _secAnim;

  // Otomatik çekim
  CaptureMode _mode = CaptureMode.auto; // capture_mode ayarı
  List<Offset>? _stableRef;
  int _stableSinceMs = 0;
  int _cooldownUntilMs = 0;

  // Sürekli tarama
  final ScrollController _strip = ScrollController();
  ScanHint _hint = ScanHint.searching;

  // Açık kitap: iki sayfa ayrı ayrı bulunur, önce sol sonra sağ eklenir.
  final BookScanner _book = BookScanner();
  final List<CornerSmoother> _bookSmoothers = [
    CornerSmoother(alpha: 0.45, maxMisses: 1),
    CornerSmoother(alpha: 0.45, maxMisses: 1),
  ];
  List<List<Offset>> _bookQuads = const [];
  int _bookMisses = 0;
  int _bookNext = -1; // beklenen yeni sayfa sayısı

  // Çekilen sayfa önce ortada büyük görünür, sonra alttaki şeride iner.
  // Kitapta önce sol, sonra sağ sayfa sırayla gösterilir.
  late final AnimationController _fly = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..addStatusListener(_onFlyStatus);
  final List<PageDraft> _flyQueue = [];
  PageDraft? _flying;

  /// Şeritte henüz gösterilmeyen (havada ya da sırada bekleyen) sayfalar.
  final Set<String> _hidden = {};

  bool get _autoActive => _mode != CaptureMode.manual;

  /// Sürekli tarama açık kitap içindir: yalnız Belge modunda. Tek kâğıt için
  /// Otomatik mod var.
  bool get _continuousActive =>
      _mode == CaptureMode.continuous && _session.mode == ScanMode.document;

  bool get _bookActive => _continuousActive;

  bool get _paused => _book.paused;

  set _paused(bool value) => _book.paused = value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadMode();
    _initCamera();
  }

  /// Uygulama arka plana geçince kamera bırakılır (meşale, ekran açık
  /// kalmasın; başka uygulama kamerayı kullanabilsin), dönünce yeniden açılır.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _releaseCamera();
    } else if (state == AppLifecycleState.resumed && _released) {
      _released = false;
      _initCamera();
    }
  }

  Future<void> _releaseCamera() async {
    final c = _controller;
    if (c == null || _busy) return;
    await _stopStream();
    if (!mounted || _controller != c) return;
    setState(() {
      _controller = null;
      _torch = false;
      _loading = true; // önizleme dönünce yeniden kurulur
      _released = true;
    });
    try {
      await c.setFlashMode(FlashMode.off);
    } catch (_) {}
    await c.dispose();
  }

  Future<void> _loadMode() async {
    final v = await Services.settings.get('capture_mode', 'auto');
    if (!mounted) return;
    setState(() {
      // Sürekli mod açık kitap içindir; tarama hep Otomatik'te açılır.
      final saved = CaptureMode.values.asNameMap()[v] ?? CaptureMode.auto;
      _mode = saved == CaptureMode.continuous ? CaptureMode.auto : saved;
    });
    _syncScreenOn();
  }

  Future<void> _setMode(CaptureMode value) async {
    setState(() {
      _mode = value;
      _paused = false;
      _resetLive();
    });
    _syncScreenOn();
    await Services.settings.set('capture_mode', value.name);
  }

  void _resetLive() {
    _hint = ScanHint.searching;
    _quad = null;
    _smoother.reset();
    _clearBookQuads();
    _stableRef = null;
    _book.resetStillness();
  }

  void _clearBookQuads() {
    _bookQuads = const [];
    _bookMisses = 0;
    for (final s in _bookSmoothers) {
      s.reset();
    }
  }

  void _togglePause() {
    setState(() {
      _paused = !_paused;
      _hint = _paused ? ScanHint.paused : ScanHint.searching;
    });
    _syncScreenOn();
  }

  void _syncScreenOn() {
    ScreenService.keepOn(_continuousActive && _streaming && !_paused)
        .catchError((_) {});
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
    WidgetsBinding.instance.removeObserver(this);
    _secAnim?.removeStatusListener(_onCoveredStatus);
    _streaming = false;
    _syncScreenOn();
    _strip.dispose();
    _fly.dispose();
    final c = _controller;
    if (c != null) {
      // Meşale açık kalmasın: önce kapat, sonra denetleyiciyi bırak.
      c.setFlashMode(FlashMode.off).catchError((_) {}).whenComplete(c.dispose);
    }
    super.dispose();
  }

  void _onCoveredStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward) {
      _covered = true;
      _stopStream();
      _turnTorchOff(); // sürekli taramada çekim flaşı kapatmaz
    } else if (status == AnimationStatus.dismissed) {
      _covered = false;
      _dropUncropped();
      _trimIdPages();
      _startStream();
    }
  }

  /// Çekilip kırpma ekranından kırpılmadan geri dönülen sayfa belgeye
  /// girmez. Eskiden kalıyordu: sayfa sayacı artıyor, belge modu seçimi de
  /// (sayfa varken değişmez) kilitleniyordu.
  void _dropUncropped() {
    for (var i = _session.pages.length - 1; i >= 0; i--) {
      if (_session.pages[i].croppedPath == null) _session.removeAt(i);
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
    if (c == null ||
        _streaming ||
        _covered ||
        !mounted ||
        !c.value.isInitialized) {
      return;
    }
    // Kenar algılama hep açık: Ayarlar'daki anahtar kaldırıldı (kapatılınca
    // Otomatik ve Sürekli mod hiç çalışmıyordu). Eski ayar yok sayılır.
    if (!mounted || _streaming) return;
    _streaming = true;
    _stableRef = null;
    final ids = [for (final page in _session.pages) page.id];
    _book.keepOnly(ids);
    _book.resetStillness();
    _cooldownUntilMs = DateTime.now().millisecondsSinceEpoch + 2000;
    _syncScreenOn();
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
    _syncScreenOn();
    try {
      if (c.value.isStreamingImages) await c.stopImageStream();
    } on CameraException {
      // yok say
    }
    if (mounted) {
      setState(() {
        _quad = null;
        _clearBookQuads();
      });
    }
  }

  Future<void> _onFrame(CameraImage image) async {
    if (_detecting || (_continuousActive && _busy)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastFrameMs < 100) return; // ~10 kare/sn
    _lastFrameMs = now;
    _detecting = true;
    if (_bookActive) return _onBookFrame(image, now);
    var shoot = false;
    try {
      final plane = image.planes[0];
      final quad = await CvService.detectQuadFromY(
        plane.bytes,
        image.width,
        image.height,
        plane.bytesPerRow,
      );
      // Bu sırada sürekli moda geçildiyse tek kâğıt çerçevesi çizilmez:
      // kitabın iki çerçevesinin yanında üçüncü olarak kalırdı.
      if (!mounted || !_streaming || _bookActive) return;
      final screenQuad = quad == null ? null : _toScreen(quad);
      final shown = _smoother.update(screenQuad);
      // Çekim yalnız gerçek algılamaya bakar (tutulan çerçeveye değil).
      final real = screenQuad == null ? null : shown;
      setState(() => _quad = shown);
      shoot = _checkStable(real, now);
    } catch (_) {
      // tek kare hatası önemsiz
    } finally {
      _detecting = false;
    }
    if (shoot && mounted) _capture();
  }

  Future<void> _onBookFrame(CameraImage image, int now) async {
    var shoot = false;
    try {
      final plane = image.planes[0];
      final frame = await bookFrameInBackground(
        plane.bytes,
        image.width,
        image.height,
        plane.bytesPerRow,
        (_controller?.description.sensorOrientation ?? 90) ~/ 90,
        _book.last,
        _book.previous,
        _book.previousPages,
      );
      if (!mounted || !_streaming || _busy || !_bookActive) return;
      final hint = _book.onFrame(now, frame);
      shoot = hint == ScanHint.capture && now >= _cooldownUntilMs;
      setState(() {
        _hint = hint;
        _quad = null;
        _showBookPages(frame.pages);
      });
    } catch (_) {
      // tek kare hatası önemsiz
    } finally {
      _detecting = false;
    }
    if (shoot && mounted) _captureBook();
  }

  /// Çerçeveler kararlı kalır: sayfa sayısı ancak art arda 3 kare aynı yeni
  /// sayıyı gösterince değişir; arada eski çerçeveler yerinde durur.
  void _showBookPages(List<BookPage> pages) {
    if (pages.length != _bookQuads.length && _bookQuads.isNotEmpty) {
      if (pages.length != _bookNext) {
        _bookNext = pages.length;
        _bookMisses = 0;
      }
      if (++_bookMisses < 3) return;
    }
    if (pages.length != _bookQuads.length) _clearBookQuads();
    _bookMisses = 0;
    _bookNext = -1;
    _bookQuads = [
      for (var i = 0; i < pages.length; i++)
        _bookSmoothers[i].update(pages[i].page)!,
    ];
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
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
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
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => CropScreen(pageIndex: index)));
  }

  void _openPages() {
    if (_session.pages.isEmpty) return;
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const PagesScreen()));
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

  /// Açık kitabı bir kez çeker; önce sol, sonra sağ sayfayı ayrı sayfa olarak
  /// ekler. [manual]: düğmeye basıldı, hiçbir denetim çekimi engellemez.
  Future<void> _captureBook({bool manual = false}) async {
    final c = _controller;
    if (c == null || _busy || c.value.isTakingPicture) return;
    final live = _book.previous;
    final livePages = _book.previousPages;
    setState(() => _busy = true);
    final temp = <String>[];
    final made = <PageDraft>[];
    var kept = false;
    try {
      final shot = await c.takePicture();
      temp.add(shot.path);
      final photo = await bookPhotoInBackground(
        await CvService.luma(shot.path, 1600),
        live,
        _book.known,
      );
      if (!mounted) return;
      final incomplete =
          photo.pages.length < _book.expected || !photo.matchesLive;
      if (!manual && incomplete && _book.reject()) return;
      // Fotoğrafta sayfalar eksik bulunduysa canlı görüntüde bulunanlar
      // kullanılır; bütün kare sayfa diye eklenmez.
      final fromPhoto =
          photo.pages.isNotEmpty && photo.pages.length >= livePages.length;
      final pages = fromPhoto ? photo.pages : livePages;
      if (!manual && pages.isEmpty) {
        _book.skip(live);
        _snack('Sayfalar seçilemedi. Eklemek için çekim düğmesine bas.');
        return;
      }
      if (!manual && photo.repeatOf >= 0) {
        final id = _book.idOf(photo.repeatOf);
        _book.skip(live.isEmpty ? photo.signatures : live);
        _hint = ScanHint.turnPage;
        final at = _session.pages.indexWhere((page) => page.id == id) + 1;
        _snack(
          'Bu sayfalar zaten var${at > 0 ? ' (sayfa $at)' : ''}. '
          'Yine de eklemek için çekim düğmesine bas.',
        );
        return;
      }

      final dir = await Services.files.sessionDir();
      var blurred = false;
      for (final corners
          in pages.isEmpty
              ? [CvService.fullPage]
              : [for (final page in pages) page.page]) {
        final id = const Uuid().v4();
        final draft =
            PageDraft(id: id, rawPath: p.join(dir.path, 'raw_$id.jpg'))
              ..corners = List.of(corners)
              ..croppedPath = p.join(dir.path, '${id}_cropped.jpg');
        made.add(draft);
        await File(shot.path).copy(draft.rawPath);
        await CvService.warp(draft.rawPath, corners, draft.croppedPath!);
        final (:bytes, :width, :height) = await CvService.luma(
          draft.croppedPath!,
          1600,
        );
        if (await sharpnessInBackground(bytes, width, height) < minSharpness) {
          blurred = true;
        }
        if (!mounted) return;
        if (blurred && !manual && _book.reject()) return;
      }
      for (final draft in made) {
        _session.addCropped(draft);
      }
      kept = true;
      _showLanding(made);
      _book.captured(
        [for (final d in made) d.id],
        fromPhoto ? photo.signatures : live,
        live,
      );
      _hint = ScanHint.turnPage;
      HapticFeedback.mediumImpact();
      _scrollStripToEnd();
      if (blurred) _snack('Son çekim bulanık olabilir');
    } on CameraException catch (e) {
      if (mounted) _snack('Çekim başarısız: ${e.description ?? e.code}');
    } catch (e) {
      if (mounted) _snack('Çekim başarısız: $e');
    } finally {
      if (!kept) {
        for (final d in made) {
          temp.addAll([d.rawPath, d.croppedPath!]);
        }
      }
      for (final path in temp) {
        File(path).delete().ignore();
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showLanding(List<PageDraft> pages) {
    if (pages.isEmpty) return;
    _hidden.addAll([for (final page in pages) page.id]);
    _flyQueue.addAll(pages);
    if (_flying == null) _flyNext();
  }

  void _flyNext() {
    if (_flyQueue.isEmpty) {
      _flying = null;
      return;
    }
    setState(() => _flying = _flyQueue.removeAt(0));
    _fly.forward(from: 0);
  }

  void _onFlyStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    final landed = _flying;
    setState(() {
      if (landed != null) _hidden.remove(landed.id);
    });
    _flyNext();
  }

  /// Uçan sayfa: kitapta bulunduğu yerden (sol ya da sağ sayfa) ortaya
  /// büyüyerek gelir, bekler, şeritteki yerine küçülerek iner. Böylece hangi
  /// sayfanın alındığı görülür.
  Widget _buildFlying(BoxConstraints box, TextTheme tt) {
    final page = _flying;
    if (page == null) return const SizedBox.shrink();
    final index = _session.pages.indexOf(page);
    if (index < 0) return const SizedBox.shrink();
    final w = box.maxWidth, h = box.maxHeight;
    final bigH = h * 0.72, bigW = bigH / 1.414;
    final big = Rect.fromLTWH((w - bigW) / 2, (h - bigH) / 2 - 20, bigW, bigH);
    // Fotoğraftaki köşeler dik görüntüye göre 0–1; önizleme de dik.
    final c = page.corners;
    final from = c == null || c.length != 4
        ? null
        : Rect.fromLTRB(
            c.map((o) => o.dx).reduce(math.min) * w,
            c.map((o) => o.dy).reduce(math.min) * h,
            c.map((o) => o.dx).reduce(math.max) * w,
            c.map((o) => o.dy).reduce(math.max) * h,
          );
    final side = from == null || (from.width > w * 0.7)
        ? ''
        : (from.center.dx < w / 2 ? ' · sol' : ' · sağ');
    final offset = _strip.hasClients ? _strip.offset : 0.0;
    final slotX = (8 + index * 56 - offset).clamp(8.0, w - 56);
    final slot = Rect.fromLTWH(slotX, h - 72, 48, 64);
    return AnimatedBuilder(
      animation: _fly,
      builder: (context, _) {
        final t = _fly.value;
        final appear = Curves.easeOutCubic.transform((t / 0.3).clamp(0, 1));
        final move = Curves.easeInCubic.transform(
          ((t - 0.6) / 0.4).clamp(0, 1),
        );
        final start = from == null
            ? Rect.lerp(
                Rect.fromCenter(
                  center: big.center,
                  width: big.width * 0.8,
                  height: big.height * 0.8,
                ),
                big,
                appear,
              )!
            : Rect.lerp(from, big, appear)!;
        final rect = Rect.lerp(start, slot, move)!;
        return Positioned.fromRect(
          rect: rect,
          child: Opacity(
            opacity: (t / 0.12).clamp(0, 1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xFFFFFFFF),
                borderRadius: BorderRadius.circular(6 + 6 * (1 - move)),
                boxShadow: const [
                  BoxShadow(color: Color(0x66000000), blurRadius: 16),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6 + 6 * (1 - move)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.file(
                      File(page.finalPath),
                      fit: BoxFit.contain,
                      cacheWidth: 720,
                      gaplessPlayback: true,
                    ),
                    if (move < 0.3)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Opacity(
                          opacity: 1 - move / 0.3,
                          child: Container(
                            color: const Color(0x99000000),
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Text(
                              'Sayfa ${index + 1}$side',
                              textAlign: TextAlign.center,
                              style: tt.titleSmall?.copyWith(
                                color: const Color(0xFFFFFFFF),
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _scrollStripToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_strip.hasClients) return;
      _strip.animateTo(
        _strip.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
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
      final dir = await Services.files.sessionDir();
      for (final path in paths) {
        PageDraft? page;
        try {
          page = _session.pages[await _copyToSession(path)];
          final quad = await CvService.detectQuad(page.rawPath);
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
          if (_continuousActive && _controller != null)
            Positioned(
              top: 12,
              left: 12,
              right: 64,
              child: Align(
                alignment: Alignment.topLeft,
                child: _statusChip(tt, _hintIcon, _hintText),
              ),
            )
          else if (_quad != null)
            Positioned(
              top: 12,
              left: 12,
              child: _statusChip(tt, Icons.check_circle, 'Belge algılandı'),
            ),
          if (_continuousActive && _session.pages.isNotEmpty)
            Positioned(left: 0, right: 0, bottom: 0, child: _buildStrip(tt)),
          if (_flying != null)
            Positioned.fill(
              child: IgnorePointer(
                child: LayoutBuilder(
                  builder: (context, box) =>
                      Stack(children: [_buildFlying(box, tt)]),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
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

  Widget _statusChip(TextTheme tt, IconData icon, String text) {
    return Container(
      constraints: const BoxConstraints(minHeight: 36),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0x99000000),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: const Color(0xFFFFFFFF)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              style: tt.labelMedium?.copyWith(
                color: const Color(0xFFFFFFFF),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String get _hintText {
    if (_busy) return 'Çekiliyor';
    if (_bookActive) {
      switch (_hint) {
        case ScanHint.searching:
          return 'Açık kitabı kadraja al';
        case ScanHint.holdStill || ScanHint.capture:
          if (_book.retrying) return 'Bulanık çıktı, tekrar çekiyorum';
          return _bookQuads.length == 2
              ? 'İki sayfa bulundu, kıpırdatma'
              : 'Bir sayfa bulundu, kıpırdatma';
        case ScanHint.turnPage:
          return '${_session.pages.length} sayfa tamam, sayfayı çevir';
        case ScanHint.paused || ScanHint.alreadyScanned:
          break;
      }
    }
    return switch (_hint) {
      ScanHint.paused => 'Duraklatıldı',
      ScanHint.searching => 'Sayfayı kadraja al',
      ScanHint.holdStill || ScanHint.capture => 'Belge bulundu, kıpırdatma',
      ScanHint.turnPage =>
        'Sayfa ${_session.pages.length} tamam, sıradakine geç',
      ScanHint.alreadyScanned => 'Bu sayfa zaten eklendi',
    };
  }

  IconData get _hintIcon {
    if (_busy) return Icons.camera;
    return switch (_hint) {
      ScanHint.paused => Icons.pause_circle,
      ScanHint.searching => Icons.center_focus_weak,
      ScanHint.holdStill || ScanHint.capture => Icons.back_hand,
      ScanHint.turnPage => Icons.check_circle,
      ScanHint.alreadyScanned => Icons.content_copy,
    };
  }

  /// Taranan sayfaların küçük resimleri; dokununca Sayfalar açılır.
  Widget _buildStrip(TextTheme tt) {
    return Container(
      height: 80,
      color: const Color(0x99000000),
      child: ListView.separated(
        controller: _strip,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(8),
        itemCount: _session.pages.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final page = _session.pages[i];
          return GestureDetector(
            key: ValueKey(page.id),
            onTap: _openPages,
            child: Opacity(
              // Uçan sayfa yerine inene kadar boş yer tutar.
              opacity: _hidden.contains(page.id) ? 0 : 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    Image.file(
                      File(page.finalPath),
                      width: 48,
                      height: 64,
                      fit: BoxFit.cover,
                      cacheWidth: 144,
                    ),
                    Container(
                      width: 48,
                      color: const Color(0x99000000),
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.center,
                        style: tt.labelSmall?.copyWith(
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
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
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final (i, quad)
                        in (_bookActive ? _bookQuads : [?_quad]).indexed)
                      TweenAnimationBuilder<List<Offset>>(
                        key: ValueKey(i),
                        tween: _QuadTween(quad),
                        duration: Duration(
                          milliseconds: _bookActive ? 250 : 120,
                        ),
                        builder: (context, q, _) =>
                            CustomPaint(painter: _QuadPainter(q, _quadColor)),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Sürekli taramada zaten alınmış sayfa yeşil çerçevelenir.
  Color get _quadColor =>
      _continuousActive &&
          (_hint == ScanHint.turnPage || _hint == ScanHint.alreadyScanned)
      ? const Color(0xFF7BE495)
      : const Color(0xFFA8C8FF);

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
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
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
      ),
    );
  }

  Widget _buildModes(ColorScheme cs, TextTheme tt) {
    final document = _session.mode == ScanMode.document;
    final selected = !_autoActive
        ? CaptureMode.manual
        : _continuousActive
        ? CaptureMode.continuous
        : CaptureMode.auto;
    return Row(
      spacing: 8,
      children: [
        for (final m in CaptureMode.values)
          Expanded(
            child: _pill(
              cs,
              tt,
              m.label,
              m == selected,
              m == CaptureMode.continuous && !document
                  ? null
                  : () => _setMode(m),
            ),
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
          // Kartvizit, Beyaz Tahta ve Fiş belgeden farklı bir şey yapmıyordu
          // (yalnız adın başı değişiyordu); eski belgeler adlarını korur.
          for (final m in const [ScanMode.document, ScanMode.idCard])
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
                          onTap: () => _bookActive
                              ? _captureBook(manual: true)
                              : _capture(),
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
              if (_continuousActive)
                Expanded(
                  child: Center(
                    child: _squareButton(
                      cs,
                      _paused ? Icons.play_arrow : Icons.pause,
                      _paused ? 'Devam et' : 'Duraklat',
                      _togglePause,
                    ),
                  ),
                ),
              Expanded(
                child: Center(
                  // Sürekli taramanın sonu: çekilenler gözden geçirilip
                  // kaydedilir.
                  child: _squareButton(
                    cs,
                    _continuousActive ? Icons.done_all : Icons.layers,
                    _continuousActive ? 'Bitir' : 'Sayfalar',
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
  _QuadPainter(this.quad, this.color);

  final List<Offset>? quad;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final q = quad;
    if (q == null || q.length != 4) return;
    final path = Path()..moveTo(q[0].dx * size.width, q[0].dy * size.height);
    for (var i = 1; i < 4; i++) {
      path.lineTo(q[i].dx * size.width, q[i].dy * size.height);
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.22));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_QuadPainter old) =>
      old.quad != quad || old.color != color;
}
