import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/services.dart';
import 'package:paperless/ui/widgets/new_folder_dialog.dart';

/// Belgelerin taşınacağı klasörü sordurur. Seçilen klasörü döner
/// (`folderId == null`: klasörsüz); vazgeçilirse null.
Future<({String? folderId})?> showFolderPicker(
  BuildContext context, {
  String? current,
  required int count,
}) async {
  final folders = await Services.repo.listFolders();
  if (!context.mounted) return null;
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) =>
        _FolderSheet(folders: folders, current: current, count: count),
  );
  if (picked == null) return null;
  if (picked == _FolderSheet.newFolder) {
    if (!context.mounted) return null;
    final name = await showNewFolderDialog(context);
    if (name == null) return null;
    return (folderId: await Services.repo.createFolder(name));
  }
  return (folderId: picked == _FolderSheet.none ? null : picked);
}

class _FolderSheet extends StatelessWidget {
  const _FolderSheet({
    required this.folders,
    required this.current,
    required this.count,
  });

  static const none = '__none__';
  static const newFolder = '__new__';

  final List<FolderRec> folders;
  final String? current;
  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget tile(String value, IconData icon, String title, bool selected) =>
        ListTile(
          leading: Icon(icon, color: selected ? cs.primary : null),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: selected ? Icon(Icons.check, color: cs.primary) : null,
          onTap: () => Navigator.pop(context, value),
        );
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                count == 1 ? 'Klasöre taşı' : '$count belgeyi klasöre taşı',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            tile(none, Icons.folder_off_outlined, 'Klasörsüz', current == null),
            for (final f in folders)
              tile(f.id, Icons.folder_outlined, f.name, current == f.id),
            tile(
              newFolder,
              Icons.create_new_folder_outlined,
              'Yeni klasör',
              false,
            ),
          ],
        ),
      ),
    );
  }
}
