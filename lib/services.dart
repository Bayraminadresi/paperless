import 'data/db.dart';
import 'data/file_store.dart';
import 'data/scan_repo.dart';
import 'data/settings_repo.dart';
import 'ocr/ocr_service.dart';

class Services {
  static late SettingsRepo settings;
  static late ScanRepo repo;
  static final FileStore files = FileStore();
  static final OcrService ocr = OcrService();

  static Future<void> init() async {
    await AppDb.instance.database;
    try {
      final d = await files.sessionDir();
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
    settings = SettingsRepo();
    repo = ScanRepo();
    try {
      await repo.purgeDeleted();
    } catch (_) {}
  }
}
