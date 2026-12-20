import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paperless/ocr/ocr_service.dart';
import 'package:paperless/scan/cv_service.dart';
import 'package:paperless/scan/image_ops.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/scan/crop_screen.dart';
import 'package:paperless/ui/scan/pages_screen.dart';
import 'package:paperless/ui/scan/save_options_screen.dart';
import 'package:paperless/ui/widgets/quick_logo.dart';
import 'package:paperless/ui/widgets/signature_placer.dart';
import 'package:share_plus/share_plus.dart';

enum _Tool { color, watermark, draw, signature }

class PreviewScreen extends StatefulWidget {
  const PreviewScreen({
    super.key,
    required this.pageIndex,
    this.fromPages = false,
  });

  final int pageIndex;

  /// Sayfalar listesinden tek sayfayı düzenlemek için açıldı: belge buradan
  /// kaydedilmez, "Tamam" listeye döner; sayfalar arasında gezinilebilir.
  final bool fromPages;

  @override
  State<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends State<PreviewScreen> {
  static const String _defaultWatermark = 'GİZLİ';
  static const List<int> _penColors = [0xFF0B6BCB, 0xFFBA1A1A, 0xFF191C1D];

  late final PageDraft _page = ScanSession.instance.pages[widget.pageIndex];
  late String _src = _page.croppedPath ?? _page.rawPath;

  // Düzenleme durumu
  late EditFilter _filter = _page.edit.filter;
  late double _contrast = _page.edit.contrast;
  late bool _shadow = _page.edit.removeShadow;
  late bool _wmOn = _page.edit.watermark.trim().isNotEmpty;
  late final TextEditingController _wmCtl = TextEditingController(
    text: _wmOn ? _page.edit.watermark : _defaultWatermark,
  );
  late double _wmOpacity = _page.edit.watermarkOpacity;
  late List<Stroke> _strokes = List.of(_page.edit.strokes);
  late List<SignaturePlacement> _signatures = _page.edit.signatures
      .map((s) => s.copy())
      .toList();
  int _penColor = _penColors.first;
  double _strokeWidth = 0.006;

  // Arayüz durumu
  bool _toolsOpen = false;
  _Tool _tool = _Tool.color;

  // Önizleme OCR (DB'ye yazılmaz)
  bool _ocrOn = false;
  bool _ocrBusy = false;
  List<OcrBlock> _ocrBlocks = [];
  final Set<int> _ocrSelected = {};

  // Önizleme
  Uint8List? _bytes; // filtrelenmiş görüntü; null ise orijinal dosya gösterilir
  Size? _imageSize;
  bool _processing = false;
  bool _rotating = false;
  Future<void> _rotation = Future.value();
  bool _baseBusy = false;
  bool _baseDirty = false;

  // Kalıcılaştırma (editedPath üretimi)
  bool _dirty = false;
  Future<void> _pending = Future.value();

  bool get _filterActive =>
      _filter != EditFilter.original ||
      (_contrast - 1.0).abs() > 0.001 ||
      _shadow;

  @override
  void initState() {
    super.initState();
    _loadImageSize();
    if (_filterActive) _refreshBase();
  }

  @override
  void dispose() {
    _wmCtl.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _loadImageSize() async {
    try {
      final bytes = await File(_src).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final size = Size(
        frame.image.width.toDouble(),
        frame.image.height.toDouble(),
      );
      frame.image.dispose();
      codec.dispose();
      if (mounted) setState(() => _imageSize = size);
    } catch (e) {
      _snack('Görüntü açılamadı: $e');
    }
  }

  // ------------------------------------------------------------ işleme

  /// Filtre/kontrast önizlemesini hesaplar. Hesap sürerken yeni değişiklik
  /// gelirse bitince son değerle tekrar çalışır.
  Future<void> _refreshBase() async {
    if (_baseBusy) {
      _baseDirty = true;
      return;
    }
    _baseBusy = true;
    if (mounted) setState(() => _processing = true);
    try {
      do {
        _baseDirty = false;
        if (!_filterActive) {
          if (mounted) setState(() => _bytes = null);
        } else {
          final bytes = await CvService.applyFilter(
            _src,
            _filter,
            _contrast,
            removeShadow: _shadow,
          );
          if (!mounted) return;
          setState(() => _bytes = bytes);
        }
      } while (_baseDirty);
    } catch (e) {
      _snack('İşlenemedi: $e');
    } finally {
      _baseBusy = false;
      if (mounted) setState(() => _processing = false);
    }
  }

  void _markDirty() => _dirty = true;

  /// Filtre + filigran + çizimleri tam çözünürlükte işleyip sayfaya yazar.
  Future<void> _commit() {
    _dirty = false;
    return _pending = _pending.then((_) => _doCommit());
  }

  Future<void> _flush() async {
    await _rotation;
    await _flushEdits();
  }

  Future<void> _flushEdits() async {
    if (_dirty) {
      await _commit();
    } else {
      await _pending;
    }
  }

  Future<void> _doCommit() async {
    final wm = _wmOn ? _wmCtl.text.trim() : '';
    final strokes = List<Stroke>.of(_strokes);
    final signatures = _signatures.map((s) => s.copy()).toList();
    final hasEdits =
        _filterActive ||
        wm.isNotEmpty ||
        strokes.isNotEmpty ||
        signatures.isNotEmpty;

    _page.edit.filter = _filter;
    _page.edit.contrast = _contrast;
    _page.edit.removeShadow = _shadow;
    _page.edit.watermark = wm;
    _page.edit.watermarkOpacity = _wmOpacity;
    _page.edit.strokes = strokes;
    _page.edit.signatures = signatures;

    if (!hasEdits) {
      _page.editedPath = null;
      ScanSession.instance.pageChanged();
      return;
    }
    try {
      final base = await CvService.applyFilter(
        _src,
        _filter,
        _contrast,
        removeShadow: _shadow,
      );
      final out = await ImageOps.overlay(
        base,
        watermark: wm,
        watermarkOpacity: _wmOpacity,
        strokes: strokes,
        signatures: signatures,
      );
      final dir = await Services.files.sessionDir();
      // Her kayıtta yeni ad: aynı yolda küçük resimler eski görüntüyü tutar.
      final path =
          '${dir.path}${Platform.pathSeparator}'
          'edited_${_page.id}_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await File(path).writeAsBytes(out, flush: true);
      _page.editedPath = path;
      ScanSession.instance.pageChanged();
    } catch (e) {
      _snack('Uygulanamadı: $e');
    }
  }

  // ------------------------------------------------------------ döndürme

  void _startRotate() {
    if (_rotating) return;
    _rotation = _rotate();
  }

  /// Sayfayı saat yönünde 90° döndürür. Görüntü her seferinde ham fotoğraftan
  /// üretilir, art arda döndürmek kaliteyi düşürmez.
  Future<void> _rotate() async {
    final oldSize = _imageSize;
    if (oldSize == null) return;
    setState(() {
      _rotating = true;
      _processing = true;
      _closeOcrState();
    });
    try {
      await _flushEdits();
      final turns = (_page.turns + 1) % 4;
      final dir = await Services.files.sessionDir();
      final path =
          '${dir.path}${Platform.pathSeparator}'
          'cropped_${_page.id}_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await CvService.warp(
        _page.rawPath,
        _page.corners ?? CvService.fullPage,
        path,
        turns: turns,
      );
      _page.turns = turns;
      _page.croppedPath = path;
      _page.editedPath = null;
      _src = path;
      _strokes = PageRotation.strokes(_strokes, oldSize);
      _signatures = PageRotation.signatures(_signatures, oldSize);
      _bytes = null;
      await _loadImageSize();
      if (_filterActive) await _refreshBase();
      await _commit();
    } catch (e) {
      _snack('Döndürülemedi: $e');
    } finally {
      _rotating = false;
      if (mounted) setState(() => _processing = false);
    }
  }

  // ------------------------------------------------------------ araçlar

  void _openTools() {
    if (_rotating) return;
    setState(() {
      _toolsOpen = true;
      _closeOcrState();
    });
  }

  // ------------------------------------------------------------ OCR

  void _closeOcrState() {
    _ocrOn = false;
    _ocrBlocks = [];
    _ocrSelected.clear();
  }

  void _closeOcr() => setState(_closeOcrState);

  Future<void> _runOcr() async {
    if (_ocrBusy || _rotating) return;
    setState(() => _ocrBusy = true);
    try {
      final res = await Services.ocr.recognizeBlocks(_src);
      if (!mounted) return;
      if (res.blocks.isEmpty) {
        _snack('Metin bulunamadı');
      } else {
        setState(() {
          _ocrBlocks = res.blocks;
          _ocrSelected.clear();
          _ocrOn = true;
        });
      }
    } catch (e) {
      _snack('OCR çalıştırılamadı: $e');
    } finally {
      if (mounted) setState(() => _ocrBusy = false);
    }
  }

  void _ocrTap(Offset p, Size box) {
    final n = Offset(p.dx / box.width, p.dy / box.height);
    int? best;
    var bestArea = double.infinity;
    for (var i = 0; i < _ocrBlocks.length; i++) {
      final r = _ocrBlocks[i].rect;
      if (!r.contains(n)) continue;
      final area = r.width * r.height;
      if (area < bestArea) {
        bestArea = area;
        best = i;
      }
    }
    if (best == null) return;
    final i = best;
    setState(() {
      if (!_ocrSelected.remove(i)) _ocrSelected.add(i);
    });
  }

  void _ocrToggleAll() {
    setState(() {
      if (_ocrSelected.length == _ocrBlocks.length) {
        _ocrSelected.clear();
      } else {
        _ocrSelected
          ..clear()
          ..addAll(List.generate(_ocrBlocks.length, (i) => i));
      }
    });
  }

  Future<void> _ocrCopy() async {
    if (_ocrSelected.isEmpty) return;
    final picked = _ocrSelected.map((i) => _ocrBlocks[i]).toList()
      ..sort((a, b) => a.rect.top.compareTo(b.rect.top));
    await Clipboard.setData(
      ClipboardData(text: picked.map((b) => b.text).join('\n\n')),
    );
    _snack('${picked.length} metin kopyalandı');
  }

  void _closeTools() {
    setState(() => _toolsOpen = false);
    if (_dirty) _commit();
  }

  void _selectTool(_Tool t) => setState(() => _tool = t);

  void _setFilter(EditFilter f) {
    setState(() => _filter = f);
    _markDirty();
    _refreshBase();
  }

  void _setContrast(double v) {
    setState(() => _contrast = v);
    _markDirty();
    _refreshBase();
  }

  void _setShadow(bool v) {
    setState(() => _shadow = v);
    _markDirty();
    _refreshBase();
  }

  void _setWatermarkText(String _) {
    setState(() {});
    _markDirty();
  }

  void _setWatermarkOpacity(double v) {
    setState(() => _wmOpacity = v);
    _markDirty();
  }

  void _resetAll() {
    setState(() {
      _filter = EditFilter.original;
      _contrast = 1.0;
      _shadow = false;
      _wmOn = false;
      _wmCtl.text = _defaultWatermark;
      _wmOpacity = 0.4;
      _strokes = [];
      _signatures = [];
      _bytes = null;
    });
    _markDirty();
  }

  /// Bu sayfanın filtresini (Renk) ya da filigranını öbür bütün sayfalara
  /// uygular. Sayfaların kendi çizim ve imzaları korunur.
  Future<void> _applyToAll() async {
    final watermark = _tool == _Tool.watermark;
    if (watermark) _wmOn = _wmCtl.text.trim().isNotEmpty;
    final session = ScanSession.instance;
    final others = [
      for (final page in session.pages)
        if (!identical(page, _page)) page,
    ];
    if (others.isEmpty) return;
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
                LinearProgressIndicator(value: n / others.length),
                const SizedBox(height: 16),
                Text('Uygulanıyor: $n / ${others.length}'),
              ],
            ),
          ),
        ),
      ),
    );
    navigator.push(dialog);
    var failed = 0;
    try {
      _markDirty();
      await _flush();
      final e = _page.edit;
      for (final page in others) {
        if (watermark) {
          page.edit
            ..watermark = e.watermark
            ..watermarkOpacity = e.watermarkOpacity;
        } else {
          page.edit
            ..filter = e.filter
            ..contrast = e.contrast
            ..removeShadow = e.removeShadow;
        }
        if (!await renderPageEdits(page)) failed++;
        done.value++;
        session.pageChanged();
      }
    } finally {
      navigator.removeRoute(dialog);
      done.dispose();
    }
    if (!mounted) return;
    _closeTools();
    _snack(
      failed == 0
          ? '${watermark ? 'Filigran' : 'Filtre'} ${others.length + 1} sayfaya uygulandı'
          : '$failed sayfaya uygulanamadı',
    );
  }

  void _primaryAction() {
    switch (_tool) {
      case _Tool.color:
        break;
      case _Tool.watermark:
        setState(() => _wmOn = _wmCtl.text.trim().isNotEmpty);
        _markDirty();
      case _Tool.draw:
      case _Tool.signature:
        break;
    }
    _closeTools();
  }

  Offset _norm(Offset p, Size box) => Offset(
    (p.dx / box.width).clamp(0.0, 1.0),
    (p.dy / box.height).clamp(0.0, 1.0),
  );

  void _startStroke(Offset p, Size box) {
    setState(() {
      _strokes.add(
        Stroke(color: _penColor, width: _strokeWidth, points: [_norm(p, box)]),
      );
    });
    _markDirty();
  }

  void _extendStroke(Offset p, Size box) {
    if (_strokes.isEmpty) return;
    setState(() => _strokes.last.points.add(_norm(p, box)));
  }

  void _addSignature(String path) {
    setState(() => _signatures.add(SignaturePlacement(imagePath: path)));
    _markDirty();
  }

  void _undo() {
    if (_strokes.isEmpty) return;
    setState(() => _strokes.removeLast());
    _markDirty();
  }

  // ------------------------------------------------------------ gezinme

  Future<void> _share() async {
    await _flush();
    try {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(_page.finalPath)]),
      );
    } catch (e) {
      _snack('Paylaşılamadı: $e');
    }
  }

  Future<void> _recrop() async {
    await _flush();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          pageIndex: widget.pageIndex,
          fromPages: widget.fromPages,
        ),
      ),
    );
  }

  Future<void> _addPage() async {
    await _flush();
    if (!mounted) return;
    Navigator.of(context).popUntil(ModalRoute.withName('scan'));
  }

  Future<void> _openPages() async {
    if (widget.fromPages) return _back();
    await _flush();
    if (!mounted) return;
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const PagesScreen()));
  }

  Future<void> _openSave() async {
    await _flush();
    if (!mounted) return;
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const SaveOptionsScreen()));
  }

  /// Düzenlemeler kaydedilmeden çıkılmaz (telefonun geri tuşu dahil).
  Future<void> _back() async {
    if (_leaving) return;
    _leaving = true;
    await _flush();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  bool _leaving = false;

  /// Önceki ya da sonraki sayfanın düzenlemesine geçer.
  Future<void> _goTo(int index) async {
    if (_leaving) return;
    _leaving = true;
    await _flush();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (_, _, _) =>
            PreviewScreen(pageIndex: index, fromPages: true),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
  }

  // ------------------------------------------------------------------ UI

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pageCount = ScanSession.instance.pages.length;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_toolsOpen) {
          _closeTools();
        } else {
          _back();
        }
      },
      child: Scaffold(
        backgroundColor: cs.surface,
        body: Column(
          children: [
            _header(cs, pageCount),
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(24, 16, 24, _toolsOpen ? 12 : 24),
                child: Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.84,
                    heightFactor: 1,
                    child: _pageCard(cs),
                  ),
                ),
              ),
            ),
            _toolsOpen
                ? _toolsSheet(cs)
                : (_ocrOn ? _ocrBar(cs) : _bottomBar(cs)),
          ],
        ),
      ),
    );
  }

  Widget _pageCard(ColorScheme cs) {
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F1A1C1E),
            blurRadius: 24,
            spreadRadius: -4,
            offset: Offset(0, 8),
          ),
          BoxShadow(
            color: Color(0x051A1C1E),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          children: [
            Positioned.fill(child: _pageContent()),
            if (!_toolsOpen && !_ocrOn)
              Positioned(
                right: 12,
                bottom: 12,
                child: Material(
                  color: cs.primaryContainer,
                  shape: const CircleBorder(),
                  elevation: 2,
                  child: IconButton(
                    tooltip: 'Sayfayı döndür',
                    color: cs.onPrimaryContainer,
                    icon: const Icon(Icons.rotate_90_degrees_cw_outlined),
                    onPressed: _rotating || _ocrBusy ? null : _startRotate,
                  ),
                ),
              ),
            if (_processing)
              const Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: LinearProgressIndicator(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pageContent() {
    final size = _imageSize;
    if (size == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final drawing = _toolsOpen && _tool == _Tool.draw;
    final signing = _toolsOpen && _tool == _Tool.signature;
    final showWatermark =
        _wmCtl.text.trim().isNotEmpty &&
        (_wmOn || (_toolsOpen && _tool == _Tool.watermark));

    final content = Padding(
      padding: const EdgeInsets.all(8),
      child: Center(
        child: AspectRatio(
          aspectRatio: size.width / size.height,
          child: LayoutBuilder(
            builder: (context, c) {
              final box = Size(c.maxWidth, c.maxHeight);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: drawing
                    ? (d) => _startStroke(d.localPosition, box)
                    : null,
                onPanUpdate: drawing
                    ? (d) => _extendStroke(d.localPosition, box)
                    : null,
                child: ClipRect(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _bytes != null
                          ? Image.memory(
                              _bytes!,
                              fit: BoxFit.fill,
                              gaplessPlayback: true,
                            )
                          : Image.file(File(_src), fit: BoxFit.fill),
                      if (showWatermark)
                        IgnorePointer(
                          child: Center(
                            child: Transform.rotate(
                              angle: -30 * math.pi / 180,
                              child: Text(
                                _wmCtl.text.trim(),
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: box.width * 0.08,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF0B6BCB)
                                      .withValues(alpha: _wmOpacity),
                                ),
                              ),
                            ),
                          ),
                        ),
                      IgnorePointer(
                        child: CustomPaint(painter: _StrokePainter(_strokes)),
                      ),
                      if (_signatures.isNotEmpty || signing)
                        SignaturePlacer(
                          items: _signatures,
                          pageSize: box,
                          editable: signing,
                          onChanged: () {
                            setState(() {});
                            _markDirty();
                          },
                        ),
                      if (_ocrOn)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) => _ocrTap(d.localPosition, box),
                          child: CustomPaint(
                            painter: _OcrPainter(_ocrBlocks, _ocrSelected),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    if (drawing || signing) return content;
    return InteractiveViewer(minScale: 1, maxScale: 5, child: content);
  }

  Widget _header(ColorScheme cs, int pageCount) {
    return Material(
      color: cs.surface,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 64,
          child: Stack(
            children: [
              Center(
                child: widget.fromPages
                    ? _pageNav(cs, pageCount)
                    : Text(
                        'Önizleme',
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
                        onPressed: _back,
                      ),
                      const SizedBox(width: 4),
                      const QuickLogo(),
                    ],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.crop),
                        tooltip: 'Tekrar kırp',
                        onPressed: _recrop,
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Daha fazla',
                        icon: const Icon(Icons.more_vert),
                        onSelected: (v) {
                          switch (v) {
                            case 'add':
                              _addPage();
                            case 'pages':
                              _openPages();
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'add',
                            child: _MenuRow(
                              Icons.add_a_photo_outlined,
                              'Sayfa ekle',
                            ),
                          ),
                          PopupMenuItem(
                            value: 'pages',
                            child: _MenuRow(
                              Icons.layers_outlined,
                              'Sayfalar ($pageCount)',
                            ),
                          ),
                        ],
                      ),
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

  Widget _bottomBar(ColorScheme cs) {
    return Container(
      color: cs.surface.withValues(alpha: 0.9),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: _BarButton(label: 'Araçlar', onTap: _openTools),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _BarButton(label: 'OCR', onTap: _runOcr, busy: _ocrBusy),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _BarButton(label: 'Paylaş', onTap: _share),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _BarButton(
                label: widget.fromPages ? 'Tamam' : 'Kaydet',
                primary: true,
                onTap: widget.fromPages ? _back : _openSave,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "‹ Sayfa 3 / 20 ›": listeye dönmeden sıradaki sayfayı düzenlemek için.
  Widget _pageNav(ColorScheme cs, int pageCount) {
    final i = widget.pageIndex;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Önceki sayfa',
          onPressed: i > 0 ? () => _goTo(i - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        Text(
          'Sayfa ${i + 1} / $pageCount',
          style: TextStyle(
            fontSize: 18,
            height: 24 / 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: cs.onSurface,
          ),
        ),
        IconButton(
          tooltip: 'Sonraki sayfa',
          onPressed: i < pageCount - 1 ? () => _goTo(i + 1) : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }

  Widget _ocrBar(ColorScheme cs) {
    final all = _ocrSelected.length == _ocrBlocks.length;
    final n = _ocrSelected.length;
    return Container(
      color: cs.surface.withValues(alpha: 0.9),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            Expanded(
              child: _BarButton(
                label: all ? 'Seçimi temizle' : 'Tümünü seç',
                onTap: _ocrToggleAll,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Opacity(
                opacity: n == 0 ? 0.5 : 1,
                child: _BarButton(
                  label: 'Kopyala ($n)',
                  primary: true,
                  onTap: _ocrCopy,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _BarButton(label: 'Kapat', onTap: _closeOcr),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------- Araçlar paneli

  Widget _toolsSheet(ColorScheme cs) {
    final (actionLabel, actionIcon) = switch (_tool) {
      _Tool.color => ('Filtreyi uygula', Icons.palette),
      _Tool.watermark => ('Filigran ekle', Icons.branding_watermark),
      _Tool.draw => ('Bitti', Icons.check),
      _Tool.signature => ('Bitti', Icons.check),
    };

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.62,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(
            top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F1A1C1E),
              blurRadius: 40,
              spreadRadius: -8,
              offset: Offset(0, -16),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: cs.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Araçlar',
                        style: TextStyle(
                          fontSize: 18,
                          height: 24 / 18,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 22),
                      tooltip: 'Kapat',
                      onPressed: _closeTools,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _ToolTile(
                      icon: Icons.palette,
                      label: 'Renk',
                      selected: _tool == _Tool.color,
                      onTap: () => _selectTool(_Tool.color),
                    ),
                    _ToolTile(
                      icon: Icons.branding_watermark,
                      label: 'Filigran',
                      selected: _tool == _Tool.watermark,
                      onTap: () => _selectTool(_Tool.watermark),
                    ),
                    _ToolTile(
                      icon: Icons.draw,
                      label: 'Çiz',
                      selected: _tool == _Tool.draw,
                      onTap: () => _selectTool(_Tool.draw),
                    ),
                    _ToolTile(
                      icon: Icons.history_edu,
                      label: 'İmza',
                      selected: _tool == _Tool.signature,
                      onTap: () => _selectTool(_Tool.signature),
                    ),
                    _ToolTile(
                      icon: Icons.restart_alt,
                      label: 'Sıfırla',
                      selected: false,
                      onTap: _resetAll,
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 88),
                  child: _panel(cs),
                ),
                const SizedBox(height: 16),
                Container(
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
                      onTap: _primaryAction,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            actionIcon,
                            size: 22,
                            color: cs.onPrimaryContainer,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            actionLabel,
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
                if (ScanSession.instance.pages.length > 1 &&
                    (_tool == _Tool.color || _tool == _Tool.watermark))
                  TextButton.icon(
                    onPressed: _applyToAll,
                    icon: const Icon(Icons.done_all, size: 20),
                    label: Text(
                      'Tüm sayfalara uygula (${ScanSession.instance.pages.length})',
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel(ColorScheme cs) {
    switch (_tool) {
      case _Tool.color:
        return _colorPanel(cs);
      case _Tool.watermark:
        return _watermarkPanel(cs);
      case _Tool.draw:
        return _drawPanel(cs);
      case _Tool.signature:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SignatureStrip(onPick: _addSignature),
            const SizedBox(height: 8),
            _hint(cs, 'İmzayı sürükle, iki parmakla büyüt; seçip ✕ ile sil'),
          ],
        );
    }
  }

  Widget _hint(ColorScheme cs, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 16 / 12,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _colorPanel(ColorScheme cs) {
    const labels = {
      EditFilter.original: 'Orijinal',
      EditFilter.enhance: 'Renk artırma',
      EditFilter.gray: 'Gri tonlama',
      EditFilter.bw: 'Siyah-beyaz',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final e in labels.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _Chip(
                    label: e.value,
                    selected: _filter == e.key,
                    onTap: () => _setFilter(e.key),
                  ),
                ),
                if (e.key == EditFilter.original)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _Chip(
                      label: 'Gölgeyi kaldır',
                      selected: _shadow,
                      onTap: () => _setShadow(!_shadow),
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.contrast, size: 24, color: cs.onSurfaceVariant),
            ),
            Expanded(
              child: Slider(
                min: 0.5,
                max: 2.0,
                value: _contrast,
                activeColor: cs.primaryContainer,
                onChanged: _setContrast,
              ),
            ),
            SizedBox(
              width: 40,
              child: Text(
                _contrast.toStringAsFixed(2),
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _watermarkPanel(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _wmCtl,
          onChanged: _setWatermarkText,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: cs.onSurface,
          ),
          decoration: InputDecoration(
            hintText: 'Filigran yazısı',
            filled: true,
            fillColor: cs.surfaceContainerLow,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 24,
              vertical: 18,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(999),
              borderSide: BorderSide(color: cs.primaryContainer, width: 2),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.opacity, size: 24, color: cs.onSurfaceVariant),
            ),
            Expanded(
              child: Slider(
                min: 10,
                max: 100,
                value: (_wmOpacity * 100).clamp(10.0, 100.0).toDouble(),
                activeColor: cs.primaryContainer,
                onChanged: (v) => _setWatermarkOpacity(v / 100),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _drawPanel(ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final c in _penColors)
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 12),
                child: GestureDetector(
                  onTap: () => setState(() => _penColor = c),
                  child: Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _penColor == c ? cs.outline : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
            const Spacer(),
            _Chip(
              label: 'Geri al',
              selected: false,
              onTap: _strokes.isEmpty ? null : _undo,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(
                Icons.line_weight,
                size: 24,
                color: cs.onSurfaceVariant,
              ),
            ),
            Expanded(
              child: Slider(
                min: 0.002,
                max: 0.02,
                value: _strokeWidth.clamp(0.002, 0.02).toDouble(),
                activeColor: cs.primaryContainer,
                onChanged: (v) => setState(() => _strokeWidth = v),
              ),
            ),
          ],
        ),
        _hint(cs, 'Belge üzerinde parmağınla veya kalemle çiz'),
      ],
    );
  }
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.strokes);

  final List<Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      final paint = Paint()
        ..color = Color(s.color)
        ..strokeWidth = s.width * size.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (s.points.length == 1) {
        final p = s.points.first;
        canvas.drawPoints(ui.PointMode.points, [
          Offset(p.dx * size.width, p.dy * size.height),
        ], paint);
        continue;
      }
      final path = Path()
        ..moveTo(
          s.points.first.dx * size.width,
          s.points.first.dy * size.height,
        );
      for (final p in s.points.skip(1)) {
        path.lineTo(p.dx * size.width, p.dy * size.height);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePainter oldDelegate) => true;
}

/// OCR blok kutuları: normal = mavi 2 px çerçeve; seçili = dolgu + 3 px.
class _OcrPainter extends CustomPainter {
  _OcrPainter(this.blocks, this.selected);

  final List<OcrBlock> blocks;
  final Set<int> selected;

  @override
  void paint(Canvas canvas, Size size) {
    const blue = Color(0xFF0B6BCB);
    final fill = Paint()..color = const Color(0x330B6BCB);
    for (var i = 0; i < blocks.length; i++) {
      final r = blocks[i].rect;
      final rect = Rect.fromLTRB(
        r.left * size.width,
        r.top * size.height,
        r.right * size.width,
        r.bottom * size.height,
      );
      final sel = selected.contains(i);
      if (sel) canvas.drawRect(rect, fill);
      canvas.drawRect(
        rect,
        Paint()
          ..color = blue
          ..style = PaintingStyle.stroke
          ..strokeWidth = sel ? 3 : 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OcrPainter oldDelegate) => true;
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [Icon(icon, size: 20), const SizedBox(width: 12), Text(label)],
    );
  }
}

/// Araçlar panelindeki 56x56 ikon kutusu + etiket.
class _ToolTile extends StatelessWidget {
  const _ToolTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: selected ? cs.primaryContainer : cs.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              icon,
              size: 26,
              color: selected ? cs.onPrimaryContainer : cs.onSurface,
            ),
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
    );
  }
}

/// Filtre seçimi ve "Geri al" için 40px hap düğme.
class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: selected ? cs.primaryContainer : cs.surfaceContainerLow,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Alt çubuktaki 56px hap düğme. [primary] ise mavi ve gölgeli.
/// Sayfanın kayıtlı düzenlemelerini (filtre, filigran, çizim, imza) tam
/// çözünürlükte işleyip sayfaya yazar. Başarısızsa false döner.
Future<bool> renderPageEdits(PageDraft page) async {
  final e = page.edit;
  final src = page.croppedPath ?? page.rawPath;
  final hasEdits =
      e.filter != EditFilter.original ||
      (e.contrast - 1.0).abs() > 0.001 ||
      e.removeShadow ||
      e.watermark.isNotEmpty ||
      e.strokes.isNotEmpty ||
      e.signatures.isNotEmpty;
  if (!hasEdits) {
    page.editedPath = null;
    return true;
  }
  try {
    final base = await CvService.applyFilter(
      src,
      e.filter,
      e.contrast,
      removeShadow: e.removeShadow,
    );
    final out = await ImageOps.overlay(
      base,
      watermark: e.watermark,
      watermarkOpacity: e.watermarkOpacity,
      strokes: e.strokes,
      signatures: e.signatures,
    );
    final dir = await Services.files.sessionDir();
    final path =
        '${dir.path}${Platform.pathSeparator}'
        'edited_${page.id}_${DateTime.now().microsecondsSinceEpoch}.jpg';
    await File(path).writeAsBytes(out, flush: true);
    page.editedPath = path;
    return true;
  } catch (_) {
    return false;
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.label,
    required this.onTap,
    this.primary = false,
    this.busy = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = primary ? cs.primaryContainer : cs.surfaceContainerHigh;
    final fg = primary ? cs.onPrimaryContainer : cs.onSurface;

    return Container(
      height: 56,
      decoration: ShapeDecoration(
        color: bg,
        shape: const StadiumBorder(),
        shadows: primary
            ? [
                BoxShadow(
                  color: cs.primaryContainer.withValues(alpha: 0.38),
                  blurRadius: 28,
                  spreadRadius: -6,
                  offset: const Offset(0, 12),
                ),
              ]
            : null,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: busy ? null : onTap,
          child: Center(
            child: busy
                ? SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  )
                : Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
