import 'dart:typed_data';

import 'package:echo_native/echo_native.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../core/build_flags.dart';
import '../core/neural_voice.dart';

/// On-device neural speech via sherpa-onnx.
///
/// Only ever reachable when [kNeuralVoicesAvailable] — the standard flavour
/// ships without the native libraries, and touching them there would abort
/// the process on load.
///
/// Synthesis and playback are deliberately separate calls: [synthesize] is a
/// blocking FFI call, while [play] returns a future that completes when the
/// audio finishes on a native thread. That lets the caller generate the next
/// sentence while the current one is still being spoken.
class NeuralTts {
  sherpa.OfflineTts? _tts;
  String? _loadedVoiceId;
  int _sampleRate = 22050;
  static bool _bindingsReady = false;

  bool get isLoaded => _tts != null;
  int get sampleRate => _sampleRate;

  /// Loads [voice] from disk. Cheap to call repeatedly — reloading only
  /// happens when the selected voice actually changes, since constructing
  /// the model takes a moment.
  Future<bool> load(NeuralVoice voice) async {
    if (!kNeuralVoicesAvailable) return false;
    if (_loadedVoiceId == voice.id && _tts != null) return true;

    final paths = await NeuralVoiceStore.pathsFor(voice);
    if (paths == null) return false;

    dispose();
    try {
      if (!_bindingsReady) {
        sherpa.initBindings();
        _bindingsReady = true;
      }
      final config = sherpa.OfflineTtsConfig(
        model: sherpa.OfflineTtsModelConfig(
          vits: sherpa.OfflineTtsVitsModelConfig(
            model: paths.model,
            tokens: paths.tokens,
            dataDir: paths.dataDir,
          ),
          // Two threads is a reasonable floor-to-ceiling compromise: more
          // barely helps on the little cores these phones schedule us on.
          numThreads: 2,
          debug: false,
        ),
      );
      final tts = sherpa.OfflineTts(config);
      _tts = tts;
      _sampleRate = tts.sampleRate > 0 ? tts.sampleRate : 22050;
      _loadedVoiceId = voice.id;
      return true;
    } catch (e) {
      // A corrupt or half-extracted model lands here; the caller falls back
      // to the system voice rather than going silent.
      _tts = null;
      _loadedVoiceId = null;
      return false;
    }
  }

  /// Blocking. Returns 16-bit PCM ready for [play], or null on failure.
  Uint8List? synthesize(String text, {double speed = 1.0}) {
    final tts = _tts;
    if (tts == null) return null;
    try {
      final audio = tts.generate(text: text, sid: 0, speed: speed);
      if (audio.samples.isEmpty) return null;
      if (audio.sampleRate > 0) _sampleRate = audio.sampleRate;
      return EchoNative.floatsToPcm16(audio.samples);
    } catch (_) {
      return null;
    }
  }

  /// Completes when the audio has finished; false if [stop] cut it short.
  Future<bool> play(Uint8List pcm) => EchoNative.pcmPlay(pcm, _sampleRate);

  Future<void> stop() => EchoNative.pcmStop();

  void dispose() {
    _tts?.free();
    _tts = null;
    _loadedVoiceId = null;
  }
}
