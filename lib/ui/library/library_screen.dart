import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/search_hits.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/scan/scan_screen.dart';
import 'package:paperless/ui/viewer/viewer_screen.dart';
import 'package:paperless/ui/widgets/confirm_dialog.dart';
import 'package:paperless/ui/widgets/folder_picker.dart';
import 'package:paperless/ui/widgets/new_folder_dialog.dart';
import 'package:paperless/ui/widgets/rename_dialog.dart';

/// Tasarımdaki logo: mavi yuvarlak kare, içinde beyaz belge.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key});

  @override
  Widget build(BuildContext context) {
    Widget line(double left, double top, double width) => Positioned(
      left: left,
      top: top,
      child: Container(
        width: width,
        height: 2,
        decoration: BoxDecoration(
          color: const Color(0xFF1976D2),
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
    return SizedBox(
      width: 36,
      height: 36,
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1976D2),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          Positioned(
            left: 10,
            top: 8,
            child: Container(
              width: 16,
              height: 20,
              decoration: BoxDecoration(
                color: const Color(0xFFFFFFFF),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
          line(13, 13, 10),
          line(13, 17.5, 10),
          line(13, 22, 6),
        ],
      ),
    );
  }
}

class LibraryScreen extends StatefulWidget {
  /// Çalışma alanı satırındaki ayarlar butonuna basılınca çağrılır.
  final VoidCallback? onOpenSettings;

  const LibraryScreen({super.key, this.onOpenSettings});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  String query = '';
  final _searchText = TextEditingController();
  String? folderId;
  bool _searching = false;
  bool _selecting = false;
  final Set<String> _selected = {};

  // ---------------------------------------------------------------- actions

  Future<void> _rename(ScanRec scan) async {
    final title = await showRenameDialog(context, scan.title);
    if (title == null || title == scan.title) return;
    await Services.repo.renameScan(scan.id, title);
  }

  Future<void> _deleteNow(ScanRec scan) async {
    await Services.repo.softDeleteScan(scan.id);
    await Services.repo.purgeScan(scan.id);
  }

  Future<void> _delete(ScanRec scan) async {
    final ok = await showConfirmDialog(context, '"${scan.title}" silinsin mi?');
    if (!ok) return;
    await _deleteNow(scan);
  }

  Future<void> _deleteSelected(List<ScanRec> all) async {
    final targets = all.where((s) => _selected.contains(s.id)).toList();
    if (targets.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      '${targets.length} belge silinsin mi?',
    );
    if (!ok) return;
    for (final s in targets) {
      await _deleteNow(s);
    }
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _selecting = false;
    });
  }

  /// Belgeleri seçilen klasöre taşır; birden çoksa seçim modu kapanır.
  Future<void> _move(List<ScanRec> scans) async {
    if (scans.isEmpty) return;
    final folders = {for (final s in scans) s.folderId};
    final picked = await showFolderPicker(
      context,
      // Farklı klasörlerdeki belgelerde hiçbiri işaretli gelmez.
      current: folders.length == 1 ? folders.first : '__mixed__',
      count: scans.length,
    );
    if (picked == null) return;
    await Services.repo.moveScans([
      for (final s in scans) s.id,
    ], picked.folderId);
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _selecting = false;
    });
    final name = picked.folderId == null
        ? 'Klasörsüz'
        : (await Services.repo.listFolders())
              .where((f) => f.id == picked.folderId)
              .firstOrNull
              ?.name;
    if (!mounted || name == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            picked.folderId == null
                ? '${scans.length} belge klasörden çıkarıldı'
                : '${scans.length} belge "$name" klasörüne taşındı',
          ),
        ),
      );
  }

  /// Klasörün menüsü: yeniden adlandır ya da sil.
  Future<void> _folderActions(FolderRec folder) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                folder.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(c).textTheme.titleMedium,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.drive_file_rename_outline),
              title: const Text('Yeniden adlandır'),
              onTap: () => Navigator.pop(c, 'rename'),
            ),
            ListTile(
              leading: Icon(
                Icons.delete_outline,
                color: Theme.of(c).colorScheme.error,
              ),
              title: const Text('Klasörü sil'),
              subtitle: const Text('İçindeki belgeler silinmez'),
              onTap: () => Navigator.pop(c, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'rename') {
      final name = await showRenameDialog(
        context,
        folder.name,
        label: 'Klasör adı',
      );
      if (name == null || name == folder.name) return;
      await Services.repo.renameFolder(folder.id, name);
    } else if (action == 'delete') {
      final n = await Services.repo.countInFolder(folder.id);
      if (!mounted) return;
      final ok = await showConfirmDialog(
        context,
        n == 0
            ? '"${folder.name}" klasörü silinsin mi?'
            : '"${folder.name}" klasörü silinsin mi? İçindeki $n belge '
                  'silinmez, Tümü\'nde kalır.',
      );
      if (!ok) return;
      await Services.repo.deleteFolder(folder.id);
      if (mounted && folderId == folder.id) setState(() => folderId = null);
    }
  }

  Future<void> _newFolder() async {
    final name = await showNewFolderDialog(context);
    if (name == null) return;
    await Services.repo.createFolder(name);
  }

  void _openScan() {
    Navigator.of(context).push(
      MaterialPageRoute(
        settings: const RouteSettings(name: 'scan'),
        builder: (_) => const ScanScreen(),
      ),
    );
  }

  void _openViewer(ScanRec scan, [SearchHit? hit]) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ViewerScreen(
          scanId: scan.id,
          initialPage: hit == null ? 0 : hit.page - 1,
          highlight: hit == null ? null : query,
        ),
      ),
    );
  }

  /// Aranan kelimenin belgede geçtiği ilk yer: sayfa numarası ve çevresi,
  /// kelime sarıyla. Birden çok yerde geçiyorsa kaç yerde olduğu da yazar.
  Widget _hitPreview(ColorScheme cs, TextTheme tt, List<SearchHit> hits) {
    final hit = hits.first;
    final pages = {for (final h in hits) h.page}.length;
    final base = tt.bodySmall?.copyWith(color: cs.onSurface, height: 1.35);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: cs.primaryFixed,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Sayfa ${hit.page}',
                  style: tt.labelSmall?.copyWith(
                    color: cs.onPrimaryFixedVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (hits.length > 1) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    pages > 1
                        ? '${hits.length} yerde, $pages sayfada geçiyor'
                        : '${hits.length} yerde geçiyor',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              style: base,
              children: [
                TextSpan(text: hit.before),
                TextSpan(
                  text: hit.match,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1A1C1E),
                    backgroundColor: Color(0xFFFFE082),
                  ),
                ),
                TextSpan(text: hit.after),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  Future<(List<ScanRec>, List<FolderRec>)> _loadLists() async {
    final repo = Services.repo;
    final folders = await repo.listFolders();
    // Seçili klasör silindiyse bütün belgeler gösterilir.
    final id = folders.any((f) => f.id == folderId) ? folderId : null;
    return (await repo.listScans(query: query, folderId: id), folders);
  }

  void _toggleSelect(ScanRec scan) {
    setState(() {
      if (!_selected.remove(scan.id)) _selected.add(scan.id);
    });
  }

  void _toggleSelecting() {
    setState(() {
      _selecting = !_selecting;
      _selected.clear();
    });
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) {
        query = '';
        _searchText.clear();
      }
    });
  }

  @override
  void dispose() {
    _searchText.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- helpers

  String _two(int n) => n.toString().padLeft(2, '0');

  String _formatDate(int millis) {
    final d = DateTime.fromMillisecondsSinceEpoch(millis);
    return '${_two(d.day)}.${_two(d.month)}.${d.year} '
        '${_two(d.hour)}:${_two(d.minute)}';
  }

  static const _cardShadow = [
    BoxShadow(
      color: Color(0x0D1A1C1E),
      blurRadius: 24,
      spreadRadius: -4,
      offset: Offset(0, 8),
    ),
    BoxShadow(color: Color(0x051A1C1E), blurRadius: 6, offset: Offset(0, 2)),
  ];

  // ---------------------------------------------------------------- widgets

  Widget _header(ColorScheme cs, TextTheme tt) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 16, 8),
      child: Row(
        children: [
          const AppLogo(),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Paperless',
              style: tt.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: _searching ? 'Aramayı kapat' : 'Ara',
            onPressed: _toggleSearch,
            icon: Icon(_searching ? Icons.close : Icons.search),
          ),
        ],
      ),
    );
  }

  Widget _searchField(ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: TextField(
        controller: _searchText,
        autofocus: true,
        decoration: InputDecoration(
          hintText: 'Belge ara',
          prefixIcon: const Icon(Icons.search),
          // Yazılanı tek dokunuşla siler; arama kutusu açık kalır.
          suffixIcon: _searchText.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Temizle',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    _searchText.clear();
                    query = '';
                  }),
                ),
          filled: true,
          fillColor: cs.surfaceContainerLow,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(28),
            borderSide: BorderSide.none,
          ),
          isDense: true,
        ),
        onChanged: (value) => setState(() => query = value.trim()),
      ),
    );
  }

  Widget _workspaceRow(ColorScheme cs, TextTheme tt) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'ÇALIŞMA ALANI',
              style: tt.labelMedium?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
              ),
            ),
          ),
          if (widget.onOpenSettings != null)
            IconButton(
              tooltip: 'Ayarlar',
              onPressed: widget.onOpenSettings,
              icon: Icon(Icons.settings, color: cs.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Widget _folderChips(List<FolderRec> folders) {
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: FilterChip(
              label: const Text('Tümü'),
              shape: const StadiumBorder(),
              selected: folderId == null,
              onSelected: (_) => setState(() => folderId = null),
            ),
          ),
          for (final f in folders)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              // Basılı tutunca klasörün menüsü açılır.
              child: GestureDetector(
                onLongPress: () => _folderActions(f),
                child: FilterChip(
                  label: Text(f.name),
                  shape: const StadiumBorder(),
                  selected: folderId == f.id,
                  onSelected: (_) => setState(() => folderId = f.id),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: ActionChip(
              avatar: const Icon(Icons.create_new_folder, size: 18),
              label: const Text('Yeni klasör'),
              shape: const StadiumBorder(),
              onPressed: _newFolder,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(
    ColorScheme cs,
    TextTheme tt,
    int count,
    FolderRec? folder,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 16, 12),
      child: Row(
        children: [
          Flexible(
            child: Text(
              folder?.name ?? 'Son Taramalar',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (folder != null)
            IconButton(
              tooltip: 'Klasör seçenekleri',
              visualDensity: VisualDensity.compact,
              onPressed: () => _folderActions(folder),
              icon: Icon(Icons.more_horiz, color: cs.onSurfaceVariant),
            )
          else
            const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            decoration: BoxDecoration(
              color: cs.primaryFixed,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count dosya',
              style: tt.labelSmall?.copyWith(
                color: cs.onPrimaryFixedVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const Spacer(),
          const SizedBox(width: 8),
          TextButton.icon(
            onPressed: count == 0 && !_selecting ? null : _toggleSelecting,
            icon: Icon(_selecting ? Icons.close : Icons.checklist, size: 18),
            label: Text(_selecting ? 'İptal' : 'Seç'),
          ),
        ],
      ),
    );
  }

  Widget _badge(ColorScheme cs, TextTheme tt, ScanRec scan) {
    final isPdf = scan.format.toUpperCase() == 'PDF';
    final bg = isPdf ? cs.errorContainer : cs.secondaryFixed;
    final fg = isPdf ? cs.onErrorContainer : cs.onSecondaryFixedVariant;
    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(isPdf ? Icons.picture_as_pdf : Icons.image, size: 22, color: fg),
          const SizedBox(height: 2),
          Text(
            scan.format.toUpperCase(),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: fg,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _scanCard(ColorScheme cs, TextTheme tt, ScanRec scan) {
    final selected = _selected.contains(scan.id);
    final hits = query.isEmpty
        ? const <SearchHit>[]
        : findHits(scan.ocrText ?? '', query);
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        boxShadow: _cardShadow,
        border: Border.all(
          color: selected ? cs.primary : const Color(0x00000000),
          width: 2,
        ),
      ),
      child: Material(
        color: const Color(0x00000000),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _selecting
              ? _toggleSelect(scan)
              : _openViewer(scan, hits.firstOrNull),
          onLongPress: () {
            if (!_selecting) {
              setState(() {
                _selecting = true;
                _selected.add(scan.id);
              });
            }
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                _badge(cs, tt, scan),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        scan.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_formatDate(scan.createdAt)} • '
                        '${scan.pageCount} sayfa',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      if (hits.isNotEmpty) _hitPreview(cs, tt, hits),
                    ],
                  ),
                ),
                if (_selecting)
                  Icon(
                    selected ? Icons.check_circle : Icons.circle_outlined,
                    color: selected ? cs.primary : cs.outline,
                  )
                else
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert, size: 20, color: cs.outline),
                    onSelected: (value) {
                      if (value == 'rename') _rename(scan);
                      if (value == 'move') _move([scan]);
                      if (value == 'delete') _delete(scan);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'rename',
                        child: Text('Yeniden adlandır'),
                      ),
                      PopupMenuItem(value: 'move', child: Text('Klasöre taşı')),
                      PopupMenuItem(value: 'delete', child: Text('Sil')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _syncPill(ColorScheme cs, TextTheme tt) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(30),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock, size: 18, color: cs.primary),
            const SizedBox(width: 8),
            Text(
              'Tüm belgeler cihazında güvenle saklanıyor',
              style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _primaryButton(ColorScheme cs, TextTheme tt, List<ScanRec> scans) {
    final deleting = _selecting;
    final count = _selected.length;
    final bg = deleting ? cs.error : cs.primaryContainer;
    final fg = deleting ? cs.onError : cs.onPrimaryContainer;
    final selectedScans = [
      for (final s in scans)
        if (_selected.contains(s.id)) s,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Row(
        children: [
          if (deleting) ...[
            SizedBox(
              height: 56,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  shape: const StadiumBorder(),
                  textStyle: tt.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onPressed: selectedScans.isEmpty
                    ? null
                    : () => _move(selectedScans),
                icon: const Icon(Icons.drive_file_move_outline, size: 22),
                label: const Text('Taşı'),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(child: _mainButton(cs, tt, scans, bg, fg, deleting, count)),
        ],
      ),
    );
  }

  Widget _mainButton(
    ColorScheme cs,
    TextTheme tt,
    List<ScanRec> scans,
    Color bg,
    Color fg,
    bool deleting,
    int count,
  ) {
    return SizedBox(
      height: 56,
      width: double.infinity,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          shape: const StadiumBorder(),
          textStyle: tt.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        onPressed: deleting
            ? (count == 0 ? null : () => _deleteSelected(scans))
            : _openScan,
        icon: Icon(deleting ? Icons.delete : Icons.photo_camera, size: 24),
        label: Text(deleting ? 'Sil ($count)' : 'Yeni belge tara'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = Services.repo;
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _header(cs, tt),
            if (_searching) _searchField(cs),
            Expanded(
              child: ValueListenableBuilder<int>(
                valueListenable: repo.changes,
                builder: (context, _, _) {
                  return FutureBuilder<(List<ScanRec>, List<FolderRec>)>(
                    future: _loadLists(),
                    builder: (context, snapshot) {
                      final scans = snapshot.data?.$1 ?? const <ScanRec>[];
                      final folders = snapshot.data?.$2 ?? const <FolderRec>[];
                      final folder = folders
                          .where((f) => f.id == folderId)
                          .firstOrNull;
                      return ListView(
                        padding: const EdgeInsets.only(bottom: 24),
                        children: [
                          _workspaceRow(cs, tt),
                          _folderChips(folders),
                          _sectionHeader(cs, tt, scans.length, folder),
                          if (!snapshot.hasData)
                            const Padding(
                              padding: EdgeInsets.all(32),
                              child: Center(child: CircularProgressIndicator()),
                            )
                          else if (scans.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(32),
                              child: Center(child: Text('Henüz belge yok')),
                            )
                          else
                            for (final scan in scans)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  24,
                                  0,
                                  24,
                                  16,
                                ),
                                child: _scanCard(cs, tt, scan),
                              ),
                          _syncPill(cs, tt),
                          _primaryButton(cs, tt, scans),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
