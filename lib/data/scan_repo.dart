import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'db.dart';
import 'file_store.dart';
import 'models.dart';
import 'search_hits.dart';

class ScanRepo {
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  /// Yalnız imza yazmalarında artar.
  final ValueNotifier<int> signatureChanges = ValueNotifier<int>(0);

  final FileStore _files = FileStore();

  static const _uuid = Uuid();

  int _now() => DateTime.now().millisecondsSinceEpoch;

  Future<Database> get _db => AppDb.instance.database;

  Future<List<ScanRec>> listScans({String query = '', String? folderId}) async {
    final db = await _db;
    final where = StringBuffer('deletedAt IS NULL');
    final args = <Object?>[];
    if (folderId != null) {
      where.write(' AND folderId = ?');
      args.add(folderId);
    }
    final rows = await db.query(
      'scans',
      where: where.toString(),
      whereArgs: args,
      orderBy: 'createdAt DESC',
    );
    final scans = rows.map(ScanRec.fromMap).toList();
    final q = searchKey(query);
    if (q.isEmpty) return scans;
    // SQLite'ın LIKE'ı yalnız ASCII harflerde büyük/küçük ayırmaz; Türkçe
    // harfler (İ/i, I/ı, Ş, Ç, Ö, Ü, Ğ) ve satır sonları burada eşlenir.
    return [
      for (final s in scans)
        if (searchKey(s.title).contains(q) ||
            searchKey(s.ocrText ?? '').contains(q))
          s,
    ];
  }

  /// Aramada karşılaştırılan biçim: Türkçe küçük harf, boşluklar tek.
  static String searchKey(String text) => foldWithMap(text).$1.trim();

  Future<ScanRec?> getScan(String id) async {
    final db = await _db;
    final rows = await db.query(
      'scans',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ScanRec.fromMap(rows.first);
  }

  Future<List<PageRec>> getPages(String scanId) async {
    final db = await _db;
    final rows = await db.query(
      'pages',
      where: 'scanId = ?',
      whereArgs: [scanId],
      orderBy: 'pageIndex ASC',
    );
    return rows.map(PageRec.fromMap).toList();
  }

  Future<List<FolderRec>> listFolders() async {
    final db = await _db;
    final rows = await db.query(
      'folders',
      where: 'deletedAt IS NULL',
      orderBy: 'name',
    );
    return rows.map(FolderRec.fromMap).toList();
  }

  Future<void> createScan({
    required String id,
    required String title,
    required String format,
    required ScanMode mode,
    String? folderId,
    required List<String> pagePaths,
    String? ocrText,
  }) async {
    final db = await _db;
    final now = _now();
    final scan = ScanRec(
      id: id,
      title: title,
      format: format,
      mode: mode,
      folderId: folderId,
      pageCount: pagePaths.length,
      coverPath: pagePaths.isEmpty ? null : pagePaths.first,
      ocrText: ocrText,
      createdAt: now,
      updatedAt: now,
    );
    await db.transaction((txn) async {
      await txn.insert('scans', scan.toMap());
      for (var i = 0; i < pagePaths.length; i++) {
        final page = PageRec(
          id: _uuid.v4(),
          scanId: id,
          pageIndex: i,
          imagePath: pagePaths[i],
        );
        await txn.insert('pages', page.toMap());
      }
    });
    changes.value++;
  }

  /// Replaces all pages of a scan (after delete/reorder) and refreshes
  /// pageCount, coverPath; OCR text becomes [ocrText] (null clears it).
  Future<void> replacePages(
    String scanId,
    List<String> pagePaths, {
    String? ocrText,
  }) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete('pages', where: 'scanId = ?', whereArgs: [scanId]);
      for (var i = 0; i < pagePaths.length; i++) {
        final page = PageRec(
          id: _uuid.v4(),
          scanId: scanId,
          pageIndex: i,
          imagePath: pagePaths[i],
        );
        await txn.insert('pages', page.toMap());
      }
      await txn.update(
        'scans',
        {
          'pageCount': pagePaths.length,
          'coverPath': pagePaths.isEmpty ? null : pagePaths.first,
          'ocrText': ocrText,
          'updatedAt': _now(),
        },
        where: 'id = ?',
        whereArgs: [scanId],
      );
    });
    changes.value++;
  }

  /// [ifUpdatedAt] verilirse belge o andan beri değişmediyse yazar ve
  /// değişiklik tarihine dokunmaz (arka planda sonradan tanınan metin).
  Future<void> setOcrText(
    String scanId,
    String text, {
    int? ifUpdatedAt,
  }) async {
    final db = await _db;
    final n = await db.update(
      'scans',
      {'ocrText': text, if (ifUpdatedAt == null) 'updatedAt': _now()},
      where: ifUpdatedAt == null ? 'id = ?' : 'id = ? AND updatedAt = ?',
      whereArgs: [scanId, ?ifUpdatedAt],
    );
    if (n == 0) return;
    changes.value++;
  }

  Future<String> createFolder(String name) async {
    final db = await _db;
    final now = _now();
    final folder = FolderRec(
      id: _uuid.v4(),
      name: name,
      createdAt: now,
      updatedAt: now,
    );
    await db.insert('folders', folder.toMap());
    changes.value++;
    return folder.id;
  }

  Future<void> renameFolder(String id, String name) async {
    final db = await _db;
    await db.update(
      'folders',
      {'name': name, 'updatedAt': _now()},
      where: 'id = ?',
      whereArgs: [id],
    );
    changes.value++;
  }

  /// Klasörü siler; içindeki belgeler silinmez, klasörsüz kalır.
  Future<void> deleteFolder(String id) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.update(
        'scans',
        {'folderId': null},
        where: 'folderId = ?',
        whereArgs: [id],
      );
      await txn.delete('folders', where: 'id = ?', whereArgs: [id]);
    });
    changes.value++;
  }

  /// Klasördeki (silinmemiş) belge sayısı.
  Future<int> countInFolder(String id) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS n FROM scans WHERE folderId = ? AND deletedAt IS NULL',
      [id],
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  /// Belgeleri [folderId] klasörüne taşır (null: klasörsüz). Değişiklik
  /// tarihine dokunmaz: arka planda metin tanıma belgeyi değişmiş saymasın.
  Future<void> moveScans(List<String> ids, String? folderId) async {
    if (ids.isEmpty) return;
    final db = await _db;
    await db.update(
      'scans',
      {'folderId': folderId},
      where: 'id IN (${List.filled(ids.length, '?').join(',')})',
      whereArgs: ids,
    );
    changes.value++;
  }

  Future<void> renameScan(String id, String title) async {
    final db = await _db;
    await db.update(
      'scans',
      {'title': title, 'updatedAt': _now()},
      where: 'id = ?',
      whereArgs: [id],
    );
    changes.value++;
  }

  Future<void> softDeleteScan(String id) async {
    final db = await _db;
    final now = _now();
    await db.update(
      'scans',
      {'deletedAt': now, 'updatedAt': now},
      where: 'id = ?',
      whereArgs: [id],
    );
    changes.value++;
  }

  /// Silinmiş sayılan (geri alınabilir) belgeyi geri getirir.
  Future<void> restoreScan(String id) async {
    final db = await _db;
    await db.update(
      'scans',
      {'deletedAt': null},
      where: 'id = ?',
      whereArgs: [id],
    );
    changes.value++;
  }

  /// Geri alma süresi bitmeden uygulama kapandıysa kalan silinmişleri
  /// tamamen siler (açılışta).
  Future<void> purgeDeleted() async {
    final db = await _db;
    final rows = await db.query(
      'scans',
      columns: ['id'],
      where: 'deletedAt IS NOT NULL',
    );
    for (final r in rows) {
      await purgeScan(r['id'] as String);
    }
  }

  /// Physically removes the scan: pages + scan row + local files.
  Future<void> purgeScan(String id) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete('pages', where: 'scanId = ?', whereArgs: [id]);
      await txn.delete('scans', where: 'id = ?', whereArgs: [id]);
    });
    await _files.deleteScanDir(id);
    changes.value++;
  }

  Future<List<SignatureRec>> listSignatures() async {
    final db = await _db;
    final rows = await db.query('signatures', orderBy: 'createdAt DESC');
    return rows.map(SignatureRec.fromMap).toList();
  }

  Future<void> createSignature(String id, String imagePath) async {
    final db = await _db;
    final sig = SignatureRec(id: id, imagePath: imagePath, createdAt: _now());
    await db.insert('signatures', sig.toMap());
    signatureChanges.value++;
  }

  /// Kaydı ve PNG dosyasını siler (dosya yoksa hata yutulur).
  Future<void> deleteSignature(String id) async {
    final db = await _db;
    final rows = await db.query(
      'signatures',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    await db.delete('signatures', where: 'id = ?', whereArgs: [id]);
    if (rows.isNotEmpty) {
      try {
        await File(rows.first['imagePath'] as String).delete();
      } catch (_) {}
    }
    signatureChanges.value++;
  }
}
