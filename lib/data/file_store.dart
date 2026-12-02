import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class FileStore {
  /// Tarama oturumunun geçici dosyaları (ham/kırpılmış/düzenlenmiş görüntüler).
  Future<Directory> sessionDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'session'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Kayıtlı imzaların PNG klasörü: `signatures`. Oturum klasörü değildir;
  /// açılışta ve "Önbelleği temizle"de silinmez.
  Future<Directory> signaturesDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'signatures'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Kaydedilmiş bir taramanın klasörü: `scans/{scanId}`.
  Future<Directory> scanDir(String scanId) async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'scans', scanId));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Kaynak dosyaları `scans/{scanId}/page_{i}.jpg` olarak kopyalar,
  /// yeni yolları döner.
  Future<List<String>> savePages(
    String scanId,
    List<String> sourcePaths,
  ) async {
    final dir = await scanDir(scanId);
    final result = <String>[];
    for (var i = 0; i < sourcePaths.length; i++) {
      final dest = p.join(dir.path, 'page_$i.jpg');
      await File(sourcePaths[i]).copy(dest);
      result.add(dest);
    }
    return result;
  }

  /// Sayfaları verilen sırayla `page_{i}.jpg` olarak yeniden adlandırır.
  /// Listede olmayan `page_*.jpg` dosyaları silinir. Yeni yolları döner.
  Future<List<String>> reindexPages(
    String scanId,
    List<String> orderedPaths,
  ) async {
    final dir = await scanDir(scanId);
    final keep = orderedPaths.map(p.normalize).toSet();
    await for (final e in dir.list()) {
      if (e is! File) continue;
      final name = p.basename(e.path);
      if (name.startsWith('page_') &&
          name.endsWith('.jpg') &&
          !keep.contains(p.normalize(e.path))) {
        await e.delete();
      }
    }
    // Önce geçici ada taşı (çakışmayı önler), sonra son adlara.
    final temps = <String>[];
    for (var i = 0; i < orderedPaths.length; i++) {
      final tmp = p.join(dir.path, 'tmp_$i.jpg');
      await File(orderedPaths[i]).rename(tmp);
      temps.add(tmp);
    }
    final result = <String>[];
    for (var i = 0; i < temps.length; i++) {
      final dest = p.join(dir.path, 'page_$i.jpg');
      await File(temps[i]).rename(dest);
      result.add(dest);
    }
    return result;
  }

  Future<void> deleteScanDir(String scanId) async {
    final dir = await scanDir(scanId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }
}
