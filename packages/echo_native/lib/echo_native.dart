import 'package:flutter/services.dart';

/// Dart face of the Echo native shim. Works in every engine in the process,
/// unlike `Clipboard.*`, which is serviced by the Activity embedding and is
/// permanently dead inside the overlay's service-hosted engine.
class EchoNative {
  EchoNative._();

  static const _channel = MethodChannel('echo/native');

  /// Reads the primary clip via ClipboardManager using the application
  /// context. Returns null when the clipboard is empty or when Android
  /// denies access because no window of this app currently holds focus
  /// (the overlay must flip to a focusable flag first).
  static Future<String?> readClipboard() =>
      _channel.invokeMethod<String>('readClipboard');

  /// manufacturer / brand / model, lowercase nothing — caller normalises.
  static Future<Map<String, String>> deviceInfo() async {
    final raw = await _channel.invokeMapMethod<String, String>('deviceInfo');
    return raw ?? const {};
  }

  /// Fires ACTION_INSTALL_TTS_DATA. False if no engine handles it.
  static Future<bool> installTtsData() async =>
      await _channel.invokeMethod<bool>('installTtsData') ?? false;

  /// Opens the battery-optimisation exemption list. False if unavailable.
  static Future<bool> openBatterySettings() async =>
      await _channel.invokeMethod<bool>('openBatterySettings') ?? false;
}
