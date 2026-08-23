import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Android `AudioAttributes.USAGE_*` values, for [NeuralTtsPlatform.pcmPlay].
///
/// Mirrored as plain ints so callers need no Android imports.
abstract final class AudioUsage {
  /// Ducks other audio rather than pausing it. The right default for a
  /// reader: music keeps playing, quieter, underneath.
  static const assistanceAccessibility = 11;

  static const media = 1;
  static const assistant = 16;
}

/// The package's method channel. Registered by `EchoNeuralTtsPlugin`, which
/// attaches to every Flutter engine in the process — including service-hosted
/// ones, where a host app's own `MainActivity` registrations never reach.
///
/// Deliberately free of any `sherpa_onnx` import so the voice store can use
/// it without pulling the neural runtime in.
abstract final class NeuralTtsPlatform {
  static const _channel = MethodChannel('echo_neural_tts');

  /// Unpacks [archive] into [destDir] natively, streaming rather than
  /// buffering. Throws a [PlatformException] on failure.
  static Future<void> extractTarBz2({
    required String archive,
    required String destDir,
  }) async {
    await _channel.invokeMethod<bool>('extractTarBz2', {
      'archive': archive,
      'destDir': destDir,
    });
  }

  /// Plays 16-bit mono PCM, completing only when the audio has actually
  /// finished rather than merely been queued. That is what lets a caller
  /// synthesise the next sentence while the current one is still audible.
  ///
  /// Returns false if [pcmStop] cut it short.
  ///
  /// [manageAudioSession] should be false when the host app already holds a
  /// playback session and its own audio focus; otherwise two focus
  /// registrations fight over the same playback.
  static Future<bool> pcmPlay(
    Uint8List pcm,
    int sampleRate, {
    int usage = AudioUsage.assistanceAccessibility,
    bool manageAudioSession = true,
  }) async =>
      await _channel.invokeMethod<bool>('pcmPlay', {
        'pcm': pcm,
        'sampleRate': sampleRate,
        'usage': usage,
        'manageAudioSession': manageAudioSession,
      }) ??
      false;

  static Future<void> pcmStop() => _channel.invokeMethod<void>('pcmStop');

  /// Converts float samples to the 16-bit PCM AudioTrack wants. Done in Dart
  /// so only half as many bytes cross the channel.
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
