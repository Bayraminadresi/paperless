import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/document_files.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/data/search_hits.dart';
import 'package:paperless/scan/cv_service.dart';
import 'package:paperless/scan/session.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/scan/scan_screen.dart';
import 'package:paperless/ui/viewer/highlighted_page.dart';
import 'package:paperless/ui/viewer/sign_page_screen.dart';
import 'package:paperless/ui/widgets/quick_logo.dart';
import 'package:share_plus/share_plus.dart';

class ViewerScreen extends StatefulWidget {
  final String scanId;

  /// Açılınca gösterilecek sayfa (0'dan).
  final int initialPage;

  /// Ana ekranda aranan kelime: sayfalarda sarıyla işaretlenir.
  final String? highlight;

  const ViewerScreen({
    super.key,
    required this.scanId,
    this.initialPage = 0,
    this.highlight,
  });

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  ScanRec? _scan;
  List<PageRec> _pages = [];
  bool _loading = true;
  int _index = 0;
  int _bytes = 0;
  bool _rotating = false;
  late PageController _pageCtl = PageController(
    initialPage: widget.initialPage,
  );

  /// Aranan kelimenin belgedeki yerleri; doluysa arama görünümü açıktır:
  /// bütün sayfalar alt alta, altta ‹ 2 / 8 › çubuğu.
  List<SearchHit> _hits = const [];
  int _hit = 0;
  bool _searchView = false;
  final _pageKeys = <int, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _index = widget.initialPage;
    _load();
  }

  @override
  void dispose() {
    _pageCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final scan = await Services.repo.getScan(widget.scanId);
    final pages = await Services.repo.getPages(widget.scanId);
    final bytes = await _computeBytes(scan, pages);
    if (!mounted) return;
    final first = _scan == null;
    setState(() {
      _scan = scan;
      _pages = pages;
      _bytes = bytes;
      _loading = false;
      final q = widget.highlight;
      if (first && q != null) {
        _hits = findHits(scan?.ocrText ?? '', q, max: 999);
        _searchView = _hits.isNotEmpty;
        final at = _hits.indexWhere((h) => h.page - 1 >= widget.initialPage);
        _hit = at < 0 ? 0 : at;
      }
    });
    if (first && _searchView) _goToHit(_hit);
  }

  /// [k]. eşleşmenin sayfasına kaydırır; sayfa içinde kelimenin yerine
  /// [HighlightedPage] kendisi kaydırır.
  void _goToHit(int k) {
    if (_hits.isEmpty) return;
    setState(() {
      _hit = k % _hits.length;
      _index = _hits[_hit].page - 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _pageKeys[_index]?.currentContext;
      if (ctx == null || !mounted) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.05,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// Arama görünümünden normal görünüme, seçili eşleşmenin sayfasında.
  void _closeSearch() {
    final old = _pageCtl;
    setState(() {
      _searchView = false;
      _pageCtl = PageController(initialPage: _index);
    });
    old.dispose();
  }

  /// Seçili eşleşme bu sayfada kaçıncı (0'dan); başka sayfadaysa null.
  int? _focusOn(int page) {
    if (!_searchView || _hits.isEmpty) return null;
    final h = _hits[_hit];
    if (h.page - 1 != page) return null;
    var n = 0;
    for (var i = 0; i < _hit; i++) {
      if (_hits[i].page == h.page) n++;
    }
    return n;
  }

  Widget _searchList(ColorScheme cs) {
    final counts = <int, int>{};
    for (final h in _hits) {
      counts[h.page - 1] = (counts[h.page - 1] ?? 0) + 1;
    }
    // Bütün sayfalar kurulu kalsın (kaydırma hedefleri): tembel liste değil.
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        children: [
          for (var i = 0; i < _pages.length; i++)
            Padding(
              key: _pageKeys.putIfAbsent(i, GlobalKey.new),
              padding: const EdgeInsets.only(bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
                    child: Row(
                      children: [
                        Text(
                          'Sayfa ${i + 1}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                        if (counts[i] != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFE082),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${counts[i]} kez',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF5D4037),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: i == _index ? cs.primary : cs.outlineVariant,
                        width: i == _index ? 2 : 1,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: HighlightedPage(
                        path: _pages[i].imagePath,
                        query: counts[i] == null ? null : widget.highlight,
                        focus: _focusOn(i),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _searchBar(ColorScheme cs) {
    final q = widget.highlight ?? '';
    return Container(
      color: cs.surfaceContainer,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Aramayı kapat',
              onPressed: _closeSearch,
              icon: const Icon(Icons.close),
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '"$q"',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Sayfa ${_index + 1} / ${_pages.length}',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            IconButton.filledTonal(
              tooltip: 'Önceki',
              onPressed: _hits.length > 1 ? () => _goToHit(_hit - 1) : null,
              icon: const Icon(Icons.keyboard_arrow_up),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                '${_hit + 1} / ${_hits.length}',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            IconButton.filledTonal(
              tooltip: 'Sonraki',
              onPressed: _hits.length > 1 ? () => _goToHit(_hit + 1) : null,
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
          ],
        ),
      ),
    );
  }

  /// PDF ise document.pdf, değilse sayfa görsellerinin toplam boyutu.
  Future<int> _computeBytes(ScanRec? scan, List<PageRec> pages) async {
    try {
      if (scan != null && scan.format == 'PDF') {
        final dir = await Services.files.scanDir(scan.id);
        final f = File('${dir.path}${Platform.pathSeparator}document.pdf');
        if (await f.exists()) return await f.length();
      }
      var total = 0;
      for (final pg in pages) {
        final f = File(pg.imagePath);
        if (await f.exists()) total += await f.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _editPages() async {
    final scan = _scan;
    if (scan == null || _pages.isEmpty) return;
    final original = _pages.map((pg) => pg.imagePath).toList();
    final result = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PageEditSheet(paths: original),
    );
    if (result == null) return;
    await _savePages(scan, result);
  }

  /// Mevcut sayfaya imza ekler; imza sayfaya kalıcı işlenir.
  Future<void> _signPage() async {
    final scan = _scan;
    if (scan == null || _pages.isEmpty) return;
    final index = _index;
    final signed = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => SignPageScreen(pagePath: _pages[index].imagePath),
      ),
    );
    if (signed == null || !mounted) return;
    final ordered = _pages.map((pg) => pg.imagePath).toList();
    ordered[index] = signed;
    await _savePages(scan, ordered, keepIndex: index);
    // reindexPages dosyayı taşır; yine de kalan geçici dosyayı sil.
    try {
      final f = File(signed);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Görüntülenen sayfayı saat yönünde 90° döndürüp kaydeder.
  Future<void> _rotatePage() async {
    final scan = _scan;
    if (scan == null || _pages.isEmpty || _rotating || _loading) return;
    _rotating = true;
    final index = _index;
    try {
      final dir = await Services.files.sessionDir();
      final out =
          '${dir.path}${Platform.pathSeparator}'
          'rotated_${DateTime.now().microsecondsSinceEpoch}.jpg';
      await CvService.warp(
        _pages[index].imagePath,
        CvService.fullPage,
        out,
        turns: 1,
      );
      if (!mounted) return;
      final ordered = _pages.map((pg) => pg.imagePath).toList();
      ordered[index] = out;
      await _savePages(scan, ordered, keepIndex: index);
    } catch (e) {
      _snack('Döndürülemedi: $e');
    } finally {
      _rotating = false;
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _savePages(
    ScanRec scan,
    List<String> ordered, {
    int keepIndex = 0,
  }) async {
    setState(() => _loading = true);
    try {
      final paths = await Services.files.reindexPages(scan.id, ordered);
      final ocr = await DocumentFiles.write(
        scanId: scan.id,
        format: scan.format,
        pagePaths: paths,
        recognize: true,
      );
      await Services.repo.replacePages(scan.id, paths, ocrText: ocr.text);
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Kaydedilemedi: $e')));
      }
    } finally {
      _index = keepIndex;
      final old = _pageCtl;
      _pageCtl = PageController(initialPage: keepIndex);
      old.dispose();
      await _load();
    }
  }

  Future<void> _addPages() async {
    final scan = _scan;
    if (scan == null) return;
    final session = ScanSession.instance;
    session.appendToScanId = scan.id;
    await Navigator.of(context).push(
      MaterialPageRoute(
        settings: const RouteSettings(name: 'scan'),
        builder: (_) => const ScanScreen(),
      ),
    );
    session.appendToScanId = null;
    if (!mounted) return;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    setState(() {
      _loading = true;
      _index = 0;
    });
    await _load();
  }

  Future<void> _showText() async {
    final scan = _scan;
    if (scan == null || _pages.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _OcrSheet(
        scanId: scan.id,
        format: scan.format,
        initialText: scan.ocrText,
        paths: _pages.map((p) => p.imagePath).toList(),
      ),
    );
    if (!mounted) return;
    await _load();
  }

  Future<void> _share() async {
    final scan = _scan;
    if (scan == null || _pages.isEmpty) return;
    final List<XFile> files;
    if (scan.format == 'PDF') {
      // Eski sürümde kaydedilmiş PDF'lere metin katmanını ilk paylaşımda ekle.
      try {
        if (await DocumentFiles.needsTextLayer(scan)) {
          _snack('PDF aranabilir hale getiriliyor…');
          await DocumentFiles.addTextLayer(
            scan.id,
            _pages.map((p) => p.imagePath).toList(),
          );
        }
      } catch (_) {
        // Metin katmanı eklenemezse mevcut PDF paylaşılır.
      }
      files = [XFile((await DocumentFiles.pdfOf(scan.id)).path)];
    } else {
      files = _pages.map((p) => XFile(p.imagePath)).toList();
    }
    try {
      await SharePlus.instance.share(ShareParams(files: files));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Paylaşılamadı: $e')));
      }
    }
  }

  Future<void> _rename() async {
    final scan = _scan;
    if (scan == null) return;
    final title = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      shape: _sheetShape,
      builder: (_) => _RenameSheet(current: scan.title),
    );
    if (title == null || title == scan.title) return;
    await Services.repo.renameScan(scan.id, title);
    await _load();
  }

  Future<void> _delete() async {
    final scan = _scan;
    if (scan == null) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      shape: _sheetShape,
      builder: (_) => _DeleteSheet(isPdf: scan.format == 'PDF'),
    );
    if (ok != true) return;
    await Services.repo.softDeleteScan(scan.id);
    await Services.repo.purgeScan(scan.id);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hasPages = !_loading && _pages.isNotEmpty;
    final isPdf = _scan?.format == 'PDF';

    return Scaffold(
      backgroundColor: cs.surface,
      body: Column(
        children: [
          _header(cs),
          Expanded(
            child: _searchView && hasPages ? _searchList(cs) : _body(cs),
          ),
        ],
      ),
      bottomNavigationBar: _scan == null
          ? null
          : _searchView
          ? _searchBar(cs)
          : _bottomBar(cs, enabled: hasPages, isPdf: isPdf),
    );
  }

  Widget _header(ColorScheme cs) {
    return Material(
      color: cs.surface,
      elevation: 0,
      shadowColor: Colors.black,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: 64,
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 104),
                  child: Center(
                    child: Text(
                      _scan?.title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        height: 24 / 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: cs.onSurface,
                      ),
                    ),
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
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: PopupMenuButton<String>(
                    tooltip: 'Daha fazla',
                    icon: const Icon(Icons.more_vert),
                    onSelected: (v) {
                      switch (v) {
                        case 'edit':
                          _editPages();
                        case 'rotate':
                          _rotatePage();
                        case 'add':
                          _addPages();
                        case 'text':
                          _showText();
                        case 'sign':
                          _signPage();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'edit',
                        child: _MenuRow(Icons.reorder, 'Sayfaları düzenle'),
                      ),
                      PopupMenuItem(
                        value: 'rotate',
                        child: _MenuRow(
                          Icons.rotate_90_degrees_cw_outlined,
                          'Sayfayı döndür',
                        ),
                      ),
                      PopupMenuItem(
                        value: 'add',
                        child: _MenuRow(
                          Icons.add_a_photo_outlined,
                          'Sayfa ekle',
                        ),
                      ),
                      PopupMenuItem(
                        value: 'text',
                        child: _MenuRow(Icons.text_snippet_outlined, 'Metin'),
                      ),
                      PopupMenuItem(
                        value: 'sign',
                        child: _MenuRow(Icons.draw, 'İmzala'),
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

  Widget _bottomBar(
    ColorScheme cs, {
    required bool enabled,
    required bool isPdf,
  }) {
    return Container(
      color: cs.surface.withValues(alpha: 0.9),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: _PillButton(
                    icon: Icons.edit_outlined,
                    label: 'Yeniden adlandır',
                    onTap: _rename,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _PillButton(
                    icon: Icons.delete_outline,
                    label: 'Sil',
                    onTap: _delete,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Opacity(
              opacity: enabled ? 1 : 0.5,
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
                    onTap: enabled ? _share : null,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.share,
                          size: 22,
                          color: cs.onPrimaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          isPdf ? "PDF'i paylaş" : 'Görselleri paylaş',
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
          ],
        ),
      ),
    );
  }

  Widget _body(ColorScheme cs) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_pages.isEmpty) {
      return const Center(child: Text('Sayfa bulunamadı'));
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        AspectRatio(
          aspectRatio: 3 / 4,
          child: Container(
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
              child: PageView.builder(
                controller: _pageCtl,
                itemCount: _pages.length,
                onPageChanged: (i) => setState(() => _index = i),
                itemBuilder: (context, i) => InteractiveViewer(
                  minScale: 1,
                  maxScale: 5,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Center(
                      child: HighlightedPage(
                        path: _pages[i].imagePath,
                        query: widget.highlight,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Sayfa ${_index + 1} / ${_pages.length} • ${_formatBytes(_bytes)} • Bu cihazda',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            height: 16 / 12,
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

const _sheetShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
);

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

/// Alt çubuktaki önemsiz işlem düğmesi (Yeniden adlandır / Sil).
class _PillButton extends StatelessWidget {
  const _PillButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 48,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: cs.onSurface),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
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

/// Alt sayfa (bottom sheet) çerçevesi: başlık, içerik ve iki hap düğme.
class _SheetFrame extends StatelessWidget {
  const _SheetFrame({
    required this.title,
    required this.body,
    required this.confirmLabel,
    required this.confirmColor,
    required this.confirmTextColor,
    required this.onConfirm,
  });

  final String title;
  final Widget body;
  final String confirmLabel;
  final Color confirmColor;
  final Color confirmTextColor;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        minimum: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 18,
                  height: 24 / 18,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              const SizedBox(height: 16),
              body,
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _SheetButton(
                      label: 'İptal',
                      color: cs.surfaceContainerHigh,
                      textColor: cs.onSurface,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SheetButton(
                      label: confirmLabel,
                      color: confirmColor,
                      textColor: confirmTextColor,
                      onTap: onConfirm,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({
    required this.label,
    required this.color,
    required this.textColor,
    required this.onTap,
  });

  final String label;
  final Color color;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: color,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 56,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RenameSheet extends StatefulWidget {
  const _RenameSheet({required this.current});

  final String current;

  @override
  State<_RenameSheet> createState() => _RenameSheetState();
}

class _RenameSheetState extends State<_RenameSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.current,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final title = _controller.text.trim();
    if (title.isEmpty) return;
    Navigator.of(context).pop(title);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _SheetFrame(
      title: 'Belgeyi yeniden adlandır',
      confirmLabel: 'Kaydet',
      confirmColor: cs.primaryContainer,
      confirmTextColor: cs.onPrimaryContainer,
      onConfirm: _controller.text.trim().isEmpty ? null : _submit,
      body: TextField(
        controller: _controller,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submit(),
        style: TextStyle(fontSize: 14, color: cs.onSurface),
        decoration: InputDecoration(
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
    );
  }
}

class _DeleteSheet extends StatelessWidget {
  const _DeleteSheet({required this.isPdf});

  final bool isPdf;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _SheetFrame(
      title: 'Bu belge silinsin mi?',
      confirmLabel: 'Sil',
      confirmColor: cs.error,
      confirmTextColor: cs.onError,
      onConfirm: () => Navigator.of(context).pop(true),
      body: Text(
        isPdf
            ? "PDF cihazından kaldırılır. Bu işlem geri alınamaz."
            : 'Görseller cihazından kaldırılır. Bu işlem geri alınamaz.',
        style: TextStyle(
          fontSize: 14,
          height: 20 / 14,
          color: cs.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _OcrSheet extends StatefulWidget {
  final String scanId;
  final String format;
  final String? initialText;
  final List<String> paths;

  const _OcrSheet({
    required this.scanId,
    required this.format,
    required this.initialText,
    required this.paths,
  });

  @override
  State<_OcrSheet> createState() => _OcrSheetState();
}

class _OcrSheetState extends State<_OcrSheet> {
  late String? _text = widget.initialText;
  bool _running = false;
  bool _notFound = false;
  String? _error;

  bool get _hasText => _text != null && _text!.trim().isNotEmpty;

  Future<void> _run() async {
    setState(() {
      _running = true;
      _notFound = false;
      _error = null;
    });
    try {
      final ocr = await DocumentFiles.write(
        scanId: widget.scanId,
        format: widget.format,
        pagePaths: widget.paths,
        recognize: true,
      );
      if (ocr.failed) throw Exception('OCR');
      final text = ocr.text ?? '';
      if (text.isEmpty) {
        if (!mounted) return;
        setState(() {
          _running = false;
          _notFound = true;
        });
        return;
      }
      await Services.repo.setOcrText(widget.scanId, text);
      if (!mounted) return;
      setState(() {
        _text = text;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = 'OCR başarısız oldu';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.7;
    return SafeArea(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Padding(padding: const EdgeInsets.all(16), child: _content()),
      ),
    );
  }

  Widget _content() {
    if (_running) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Metin okunuyor...'),
          ],
        ),
      );
    }
    if (_hasText) {
      return SingleChildScrollView(child: SelectableText(_text!));
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_notFound) const Text('Metin bulunamadı'),
          if (_error != null) Text(_error!),
          if (_notFound || _error != null) const SizedBox(height: 16),
          ElevatedButton(onPressed: _run, child: const Text('OCR çalıştır')),
        ],
      ),
    );
  }
}

class _PageEditSheet extends StatefulWidget {
  final List<String> paths;

  const _PageEditSheet({required this.paths});

  @override
  State<_PageEditSheet> createState() => _PageEditSheetState();
}

class _PageEditSheetState extends State<_PageEditSheet> {
  late final List<String> _paths = List.of(widget.paths);

  bool get _changed {
    if (_paths.length != widget.paths.length) return true;
    for (var i = 0; i < _paths.length; i++) {
      if (_paths[i] != widget.paths[i]) return true;
    }
    return false;
  }

  void _move(int from, int to) {
    setState(() {
      final item = _paths.removeAt(from);
      _paths.insert(to, item);
    });
  }

  void _remove(int i) {
    if (_paths.length <= 1) return;
    setState(() => _paths.removeAt(i));
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.7;
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Sayfaları düzenle'),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: _paths.length,
                itemBuilder: (context, i) => ListTile(
                  key: ValueKey(_paths[i]),
                  leading: Image.file(
                    File(_paths[i]),
                    width: 48,
                    height: 64,
                    fit: BoxFit.cover,
                    cacheWidth: 96,
                  ),
                  title: Text('Sayfa ${i + 1}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_upward),
                        onPressed: i == 0 ? null : () => _move(i, i - 1),
                      ),
                      IconButton(
                        icon: const Icon(Icons.arrow_downward),
                        onPressed: i == _paths.length - 1
                            ? null
                            : () => _move(i, i + 1),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete),
                        onPressed: _paths.length <= 1 ? null : () => _remove(i),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('İptal'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _changed
                        ? () => Navigator.of(context).pop(_paths)
                        : null,
                    child: const Text('Kaydet'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
