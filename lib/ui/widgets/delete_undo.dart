import 'package:material_ui/material_ui.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/services.dart';

/// Belgeleri hemen listeden kaldırır, birkaç saniye "Geri al" sunar; süre
/// dolunca (ya da başka bildirim gelince) dosyalarıyla birlikte siler.
/// Uygulama bu arada kapanırsa açılışta silinir.
Future<void> deleteWithUndo(
  ScaffoldMessengerState messenger,
  List<ScanRec> scans,
) async {
  if (scans.isEmpty) return;
  for (final s in scans) {
    await Services.repo.softDeleteScan(s.id);
  }
  final text = scans.length == 1
      ? '"${scans.first.title}" silindi'
      : '${scans.length} belge silindi';
  messenger.hideCurrentSnackBar();
  final reason = await messenger
      .showSnackBar(
        SnackBar(
          content: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(label: 'Geri al', onPressed: () {}),
        ),
      )
      .closed;
  for (final s in scans) {
    if (reason == SnackBarClosedReason.action) {
      await Services.repo.restoreScan(s.id);
    } else {
      await Services.repo.purgeScan(s.id);
    }
  }
}
