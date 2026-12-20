import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/scan/cv_service.dart';
import 'package:paperless/scan/image_ops.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/scan/preview_screen.dart';
import 'package:paperless/ui/widgets/quick_logo.dart';
import 'package:uuid/uuid.dart';

class CropScreen extends StatefulWidget {
  const CropScreen({
    super.key,
    required this.pageIndex,
    this.fromPages = false,
  });

  final int pageIndex;

  /// Sayfalar listesinden açıldı: kırpınca o sayfanın düzenlemesine dönülür.
  final bool fromPages;

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  static const List<Offset> _fullPage = [
    Offset(0, 0),
    Offset(1, 0),
    Offset(1, 1),
    Offset(0, 1),
  ];

  /// Dokunma alanı; görünen daire (24px) bunun ortasında çizilir.
  static const double _handleHitSize = 44;

  /// Görüntünün kart kenarından iç boşluğu; köşe tutamaçları taşmasın diye.
  static const double _imagePad = 16;

  late final PageDraft _page = ScanSession.instance.pages[widget.pageIndex];
  Size? _imageSize;
  List<Offset>? _corners;
  List<Offset> _initial = _fullPage; // Sıfırla için açılıştaki köşeler
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final existing = _page.corners; // daha önce ayarlanmış köşeler varsa koru
    List<Offset>? quad;
    var runAuto = false; // auto_detect açıksa ve köşe yoksa true
    try {
      final bytes = await File(_page.rawPath).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      _imageSize = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      codec.dispose();
      if (existing == null) {
        final auto = await Services.settings.get('auto_detect', 'true');
        runAuto = auto != 'false';
        if (runAuto) quad = await CvService.detectQuad(_page.rawPath);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Kenar algılama başarısız: $e')));
      }
    }
    if (!mounted) return;
    setState(() {
      _initial = List<Offset>.from(existing ?? quad ?? _fullPage);
      _setCorners(_initial);
      _loading = false;
    });
    if (runAuto && quad == null) _showNotFound();
  }

  void _setCorners(List<Offset> corners) {
    _corners = List<Offset>.from(corners);
    _page.corners = _corners;
  }

  void _showNotFound() {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Kenar bulunamadı')));
  }

  Future<void> _autoDetect() async {
    setState(() => _loading = true);
    List<Offset>? quad;
    try {
      quad = await CvService.detectQuad(_page.rawPath);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Kenar algılama başarısız: $e')));
      }
    }
    if (!mounted) return;
    setState(() {
      _setCorners(quad ?? _fullPage);
      _loading = false;
    });
    if (quad == null) _showNotFound();
  }

  void _useFullPage() => setState(() => _setCorners(_fullPage));

  void _reset() => setState(() => _setCorners(_initial));

  Future<void> _apply() async {
    final corners = _corners;
    if (corners == null) return;
    setState(() => _loading = true);
    try {
      final dir = await Services.files.sessionDir();
      await dir.create(recursive: true);
      final outPath =
          '${dir.path}${Platform.pathSeparator}cropped_${_page.id}.jpg';
      await CvService.warp(_page.rawPath, corners, outPath, turns: _page.turns);
      _page.croppedPath = outPath;
      _page.editedPath = null;
      _page.edit = EditState();
      // Aynı dosya yolu yeniden yazıldığı için eski görüntü önbelleğini temizle.
      PaintingBinding.instance.imageCache.clear();
      if (!mounted) return;
      final session = ScanSession.instance;
      if (session.mode == ScanMode.idCard && session.idStep != IdStep.done) {
        await _applyIdCard(session, dir.path);
        return;
      }
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PreviewScreen(
            pageIndex: widget.pageIndex,
            fromPages: widget.fromPages,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Kırpma uygulanamadı: $e')));
    }
  }

  /// Kimlik modu: ön yüzden sonra tarama ekranına dön; arka yüzden sonra
  /// iki yüzü tek A4 sayfada birleştirip Önizleme'ye geç.
  Future<void> _applyIdCard(ScanSession session, String dirPath) async {
    if (session.idStep == IdStep.front) {
      session.idStep = IdStep.back;
      Navigator.of(context).pop();
      return;
    }
    try {
      if (session.pages.length != 2) {
        throw Exception('beklenmeyen sayfa sayısı (${session.pages.length})');
      }
      final front = session.pages[0];
      final back = session.pages[1];
      final out = await ImageOps.composeIdCard(
        front.croppedPath ?? front.rawPath,
        back.croppedPath ?? back.rawPath,
        '$dirPath${Platform.pathSeparator}id_card_${const Uuid().v4()}.jpg',
      );
      session.replaceAllWith(
        PageDraft(id: const Uuid().v4(), rawPath: out)..croppedPath = out,
      );
      session.idStep = IdStep.done;
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const PreviewScreen(pageIndex: 0)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Kimlik sayfası oluşturulamadı: $e')),
      );
    }
  }

  void _dragCorner(int i, Offset delta, Rect rect) {
    final current = _corners;
    if (current == null) return;
    final moved = Offset(
      (current[i].dx + delta.dx / rect.width).clamp(0.0, 1.0),
      (current[i].dy + delta.dy / rect.height).clamp(0.0, 1.0),
    );
    setState(() {
      final next = List<Offset>.from(current);
      next[i] = moved;
      _setCorners(next);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surface,
      body: Column(
        children: [
          _header(cs),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 12),
            child: Text(
              'Belgene uydurmak için köşeleri sürükle',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                height: 16 / 12,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: ColoredBox(
                  color: cs.tertiaryFixedDim,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Padding(
                          padding: const EdgeInsets.all(_imagePad),
                          child: _cropArea(cs),
                        ),
                      ),
                      if (_loading)
                        const Center(child: CircularProgressIndicator()),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 24, bottom: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _ToolTile(
                  icon: Icons.auto_fix_high,
                  label: 'Otomatik algıla',
                  onTap: _loading ? null : _autoDetect,
                ),
                const SizedBox(width: 32),
                _ToolTile(
                  icon: Icons.crop_free,
                  label: 'Tam sayfa',
                  onTap: _loading ? null : _useFullPage,
                ),
                const SizedBox(width: 32),
                _ToolTile(
                  icon: Icons.restart_alt,
                  label: 'Sıfırla',
                  onTap: _loading ? null : _reset,
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: Container(
        color: cs.surface.withValues(alpha: 0.9),
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 8),
          child: Opacity(
            opacity: _loading ? 0.5 : 1,
            child: Container(
              height: 56,
              decoration: ShapeDecoration(
                color: cs.primaryContainer,
                shape: const StadiumBorder(),
                shadows: [
                  BoxShadow(
                    color: cs.primaryContainer.withValues(alpha: 0.38),
                    blurRadius: 28,
                    spreadRadius: -6,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: _loading ? null : _apply,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.check, size: 22, color: cs.onPrimaryContainer),
                      const SizedBox(width: 8),
                      Text(
                        'Kırpmayı uygula',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: cs.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(ColorScheme cs) {
    return Material(
      color: cs.surface,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 64,
          child: Stack(
            children: [
              Center(
                child: Text(
                  'Kırpma',
                  style: TextStyle(
                    fontSize: 18,
                    height: 24 / 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: cs.onSurface,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back),
                        tooltip: 'Geri',
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 4),
                      const QuickLogo(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cropArea(ColorScheme cs) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = _imageSize;
        if (size == null) return const SizedBox.shrink();
        final scale =
            (box.maxWidth / size.width) < (box.maxHeight / size.height)
            ? box.maxWidth / size.width
            : box.maxHeight / size.height;
        final fitted = Size(size.width * scale, size.height * scale);
        final rect = Rect.fromLTWH(
          (box.maxWidth - fitted.width) / 2,
          (box.maxHeight - fitted.height) / 2,
          fitted.width,
          fitted.height,
        );
        final corners = _corners;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fromRect(
              rect: rect,
              child: Image.file(File(_page.rawPath), fit: BoxFit.contain),
            ),
            if (corners != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _QuadPainter(
                      rect: rect,
                      corners: corners,
                      color: cs.primaryContainer,
                    ),
                  ),
                ),
              ),
            if (corners != null)
              for (int i = 0; i < corners.length; i++)
                Positioned(
                  left:
                      rect.left +
                      corners[i].dx * rect.width -
                      _handleHitSize / 2,
                  top:
                      rect.top +
                      corners[i].dy * rect.height -
                      _handleHitSize / 2,
                  width: _handleHitSize,
                  height: _handleHitSize,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) => _dragCorner(i, d.delta, rect),
                    child: Center(
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: cs.primaryContainer,
                          border: Border.all(color: Colors.white, width: 3),
                        ),
                      ),
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }
}

/// 56x56 yuvarlak kare ikon düğmesi + altında etiket.
class _ToolTile extends StatelessWidget {
  const _ToolTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, size: 26, color: cs.onSurface),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                height: 18 / 13,
                fontWeight: FontWeight.w600,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter({
    required this.rect,
    required this.corners,
    required this.color,
  });

  final Rect rect;
  final List<Offset> corners;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = [
      for (final c in corners)
        Offset(rect.left + c.dx * rect.width, rect.top + c.dy * rect.height),
    ];
    final path = Path()..addPolygon(pts, true);
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: 0.12));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_QuadPainter old) =>
      old.rect != rect || old.corners != corners || old.color != color;
}
