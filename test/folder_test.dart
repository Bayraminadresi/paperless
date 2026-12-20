import 'package:flutter_test/flutter_test.dart';
import 'package:paperless/data/db.dart';
import 'package:paperless/data/models.dart';
import 'package:paperless/data/scan_repo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('klasör: yeniden adlandır, taşı, sil (belgeler kalır)', () async {
    await databaseFactory.deleteDatabase(
      '${await getDatabasesPath()}/paperless.db',
    );
    await AppDb.instance.database;
    final repo = ScanRepo();
    Future<void> scan(String id) => repo.createScan(
      id: id,
      title: id,
      format: 'PDF',
      mode: ScanMode.document,
      pagePaths: const [],
    );
    await scan('a');
    await scan('b');
    await scan('c');

    final f = await repo.createFolder('Faturalar');
    await repo.renameFolder(f, 'Ev faturaları');
    expect((await repo.listFolders()).single.name, 'Ev faturaları');

    await repo.moveScans(['a', 'b'], f);
    expect((await repo.listScans(folderId: f)).map((s) => s.id).toSet(), {
      'a',
      'b',
    });
    expect(await repo.countInFolder(f), 2);

    await repo.moveScans(['b'], null);
    expect(await repo.countInFolder(f), 1);
    expect((await repo.getScan('b'))!.folderId, isNull);

    final before = (await repo.getScan('a'))!.updatedAt;
    await repo.deleteFolder(f);
    expect(await repo.listFolders(), isEmpty);
    expect((await repo.listScans()).length, 3);
    final a = (await repo.getScan('a'))!;
    expect(a.folderId, isNull);
    expect(a.updatedAt, before);
  });

  test('silinen belge listeden kalkar, Geri al ile döner', () async {
    final repo = ScanRepo();
    await repo.createScan(
      id: 'u',
      title: 'u',
      format: 'PDF',
      mode: ScanMode.document,
      pagePaths: const [],
    );
    await repo.softDeleteScan('u');
    expect((await repo.listScans()).any((s) => s.id == 'u'), isFalse);
    await repo.restoreScan('u');
    expect((await repo.listScans()).any((s) => s.id == 'u'), isTrue);
  });
}
