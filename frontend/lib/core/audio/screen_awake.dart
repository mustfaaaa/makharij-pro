import 'package:flutter/services.dart';

/// Keeps the screen on while someone recites from it. It used to go dark in the
/// middle of a long ayah, and Android then gives the microphone silence.
class ScreenAwake {
  ScreenAwake._();

  static const _channel = MethodChannel('makharijpro/screen');

  static Future<void> keep(bool on) async {
    try {
      await _channel.invokeMethod<void>('keepOn', on);
    } catch (_) {
      // Only the phones have it; elsewhere the screen does as it is set to.
    }
  }
}
