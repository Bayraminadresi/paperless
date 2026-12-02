import 'package:sqflite/sqflite.dart';

import 'db.dart';

class SettingsRepo {
  Future<String> get(String key, String def) async {
    final db = await AppDb.instance.database;
    final rows = await db.query(
      'settings',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return def;
    return (rows.first['value'] as String?) ?? def;
  }

  Future<void> set(String key, String value) async {
    final db = await AppDb.instance.database;
    await db.insert(
      'settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
