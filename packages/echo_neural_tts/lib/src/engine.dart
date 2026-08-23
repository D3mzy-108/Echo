import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'platform.dart';
import 'voice.dart';

/// On-device neural speech via sherpa-onnx.
///
/// This is the half that pulls the neural runtime — ~25MB of native library
/// per ABI, loaded eagerly by Android. Depending on this file is what makes
/// an app pay for it.
///
/// Synthesis and playback are deliberately separate calls: [synthesize] is a
/// blocking FFI call, while [play] returns a future that completes when the
/// audio finishes on a native thread. That lets the caller generate the next
/// sentence while the current one is still being spoken.
class NeuralTts {
  NeuralTts({
    this.audioUsage = AudioUsage.assistanceAccessibility,
    this.numThreads = 2,
  });

  /// Android `AudioAttributes.USAGE_*` for playback. The default ducks other
  /// audio rather than talking over it.
  final int audioUsage;

  /// Two is a reasonable floor-to-ceiling compromise: more barely helps on
  /// the little cores these phones schedule us on.
  final int numThreads;

  sherpa.OfflineTts? _tts;
  String? _loadedModel;
  int _sampleRate = 22050;
  static bool _bindingsReady = false;

  bool get isLoaded => _tts != null;
  int get sampleRate => _sampleRate;

  /// True if the native runtime is present and loadable. False on a build
  /// that excluded the libraries — callers can fall back to a system voice
  /// rather than going silent.
  static bool get isAvailable {
    if (_bindingsReady) return true;
    try {
      sherpa.initBindings();
      _bindingsReady = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Loads a voice from disk. Cheap to call repeatedly — reloading only
  /// happens when the model path actually changes, since constructing the
  /// model takes a moment.
  ///
  /// Takes [NeuralVoicePaths] rather than a [NeuralVoice] on purpose: the
  /// engine then knows nothing about catalogues or stores.
  Future<bool> load(NeuralVoicePaths paths) async {
    if (_loadedModel == paths.model && _tts != null) return true;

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
          numThreads: numThreads,
          debug: false,
        ),
      );
      final tts = sherpa.OfflineTts(config);
      _tts = tts;
      _sampleRate = tts.sampleRate > 0 ? tts.sampleRate : 22050;
      _loadedModel = paths.model;
      return true;
    } catch (e) {
      // A corrupt or half-extracted model lands here, as does a build with
      // the native libraries stripped; the caller falls back to a system
      // voice rather than going silent.
      _tts = null;
      _loadedModel = null;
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
      return NeuralTtsPlatform.floatsToPcm16(audio.samples);
    } catch (_) {
      return null;
    }
  }

  /// Completes when the audio has finished; false if [stop] cut it short.
  ///
  /// Pass `manageAudioSession: false` when the host app already holds a
  /// playback session and its own audio focus — otherwise two focus
  /// registrations churn against each other on every sentence.
  Future<bool> play(Uint8List pcm, {bool manageAudioSession = true}) =>
      NeuralTtsPlatform.pcmPlay(
        pcm,
        _sampleRate,
        usage: audioUsage,
        manageAudioSession: manageAudioSession,
      );

  Future<void> stop() => NeuralTtsPlatform.pcmStop();

  void dispose() {
    _tts?.free();
    _tts = null;
    _loadedModel = null;
  }
}
