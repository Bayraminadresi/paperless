import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  Database? _db;

  Future<Database> get database async {
    _db ??= await _open();
    return _db!;
  }

  Future<Database> _open() async {
    final path = join(await getDatabasesPath(), 'paperless.db');
    return openDatabase(
      path,
      version: 2,
      onUpgrade: (db, oldV, newV) async {
        if (oldV < 2) {
          await _createSignatures(db);
        }
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE folders(
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            createdAt INTEGER,
            updatedAt INTEGER,
            deletedAt INTEGER
          )
        ''');
        await db.execute('''
          CREATE TABLE scans(
            id TEXT PRIMARY KEY,
            title TEXT,
            format TEXT,
            mode TEXT,
            folderId TEXT,
            pageCount INTEGER,
            coverPath TEXT,
            ocrText TEXT,
            createdAt INTEGER,
            updatedAt INTEGER,
            deletedAt INTEGER
          )
        ''');
        await db.execute('''
          CREATE TABLE pages(
            id TEXT PRIMARY KEY,
            scanId TEXT,
            pageIndex INTEGER,
            imagePath TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE settings(
            key TEXT PRIMARY KEY,
            value TEXT
          )
        ''');
        await _createSignatures(db);
      },
    );
  }

  static Future<void> _createSignatures(Database db) async {
    await db.execute('''
      CREATE TABLE signatures(
        id TEXT PRIMARY KEY,
        imagePath TEXT NOT NULL,
        createdAt INTEGER
      )
    ''');
  }
}
