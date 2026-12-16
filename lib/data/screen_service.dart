import 'package:flutter/services.dart';

/// Sürekli taramada ekrana dokunulmaz; ekranın kendiliğinden kapanmasını önler.
class ScreenService {
  static const MethodChannel _channel =
      MethodChannel('com.paperless.paperless/screen');

  static Future<void> keepOn(bool on) =>
      _channel.invokeMethod<void>('keepOn', on);
}
