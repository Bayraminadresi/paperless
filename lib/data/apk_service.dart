import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Copies the installed APK into the app cache so it can be shared.
class ApkService {
  static const MethodChannel _channel =
      MethodChannel('com.paperless.paperless/apk');

  /// Path of the installed APK (read-only, inside /data/app).
  static Future<String> getApkPath() async {
    final path = await _channel.invokeMethod<String>('getApkPath');
    if (path == null || path.isEmpty) {
      throw Exception('APK yolu alınamadı');
    }
    return path;
  }

  static Future<String> getVersionName() async {
    final v = await _channel.invokeMethod<String>('getVersionName');
    return (v == null || v.isEmpty) ? '0' : v;
  }

  /// Copies the APK to `<cache>/Paperless_<version>.apk` and returns that path.
  static Future<String> copyToCache() async {
    final source = File(await getApkPath());
    final version = await getVersionName();
    final dir = await getTemporaryDirectory();
    final target = File(p.join(dir.path, 'Paperless_$version.apk'));
    if (await target.exists()) {
      await target.delete();
    }
    await source.copy(target.path);
    return target.path;
  }
}
