import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Dart face of the Echo native shim. Works in every engine in the process,
/// unlike `Clipboard.*`, which is serviced by the Activity embedding and is
/// permanently dead inside the overlay's service-hosted engine.
class EchoNative {
  EchoNative._();

  static const _channel = MethodChannel('echo/native');

  static void Function(String command)? _onCommand;
  static bool _handlerAttached = false;

  /// Receives playback commands raised outside the app's own UI — the
  /// notification buttons, the lock screen, and headset/Bluetooth buttons.
  /// Values: `play`, `pause`, `stop`, `next`, `previous`.
  static void setPlaybackCommandHandler(void Function(String command)? h) {
    _onCommand = h;
    if (_handlerAttached) return;
    _handlerAttached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'playbackCommand') {
        _onCommand?.call(call.arguments as String? ?? '');
      }
      return null;
    });
  }

  /// Begins a playback session: takes a wake lock so the CPU survives the
  /// screen going off, claims audio focus, and puts a MediaSession plus a
  /// media notification in place.
  static Future<void> playbackStart({
    required String title,
    required int total,
  }) =>
      _channel.invokeMethod<void>('playbackStart', {
        'title': title,
        'total': total,
      });

  /// Reports progress. Also drives the wake lock — it is held while
  /// [playing] and released when not, so a paused read does not pin the CPU.
  static Future<void> playbackUpdate({
    required int index,
    required int total,
    required bool playing,
    String line = '',
  }) =>
      _channel.invokeMethod<void>('playbackUpdate', {
        'index': index,
        'total': total,
        'playing': playing,
        'line': line,
      });

  /// Ends the session and releases everything.
  static Future<void> playbackStop() =>
      _channel.invokeMethod<void>('playbackStop');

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

  /// The app's private files directory. Works in the overlay engine, where
  /// path_provider does not.
  static Future<String?> filesDir() =>
      _channel.invokeMethod<String>('filesDir');

  /// Fires ACTION_INSTALL_TTS_DATA. False if no engine handles it.
  static Future<bool> installTtsData() async =>
      await _channel.invokeMethod<bool>('installTtsData') ?? false;

  /// Opens the battery-optimisation exemption list. False if unavailable.
  static Future<bool> openBatterySettings() async =>
      await _channel.invokeMethod<bool>('openBatterySettings') ?? false;

  /// Plays 16-bit mono PCM through AudioTrack, completing only when the
  /// audio has actually finished (not merely been queued). Returns false if
  /// [pcmStop] interrupted it. Used by the neural voice path, which gets raw
  /// samples rather than an engine that plays them for us.
  static Future<bool> pcmPlay(Uint8List pcm, int sampleRate) async =>
      await _channel.invokeMethod<bool>('pcmPlay', {
        'pcm': pcm,
        'sampleRate': sampleRate,
      }) ??
      false;

  static Future<void> pcmStop() => _channel.invokeMethod<void>('pcmStop');

  /// Converts sherpa's float samples to the 16-bit PCM AudioTrack wants.
  /// Done in Dart so only half as many bytes cross the channel.
  static Uint8List floatsToPcm16(Float32List samples) {
    final out = Int16List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      final v = samples[i];
      final clamped = v < -1.0
          ? -1.0
          : v > 1.0
              ? 1.0
              : v;
      out[i] = (clamped * 32767).round();
    }
    return out.buffer.asUint8List();
  }
}
