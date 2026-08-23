import 'dart:async';
import 'dart:typed_data';

import 'package:echo_native/echo_native.dart';
import 'package:echo_neural_tts/echo_neural_tts.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../core/text_pipeline.dart';
import '../core/voice_settings.dart';
import '../core/voice_store.dart';

enum PlayState { idle, playing, paused, noVoice }

/// Speaks a chunk list start to finish, tracks position, and survives
/// pause/resume/stop without trusting OEM TTS engines.
///
/// Pause is stop-and-remember: the engine's own pause() is inconsistent
/// across OEM implementations, our cursor is not. Cost: resume re-reads the
/// current sentence from its start, which sounds natural anyway.
class TtsController {
  TtsController({this.onUpdate, this.onComplete, this.onCursor});

  /// Poked on every observable change; the overlay notifier re-reads state.
  final void Function()? onUpdate;
  final void Function()? onComplete;

  /// Fired as the cursor advances — persistence hook (M8).
  final void Function(int chunkIndex)? onCursor;

  final FlutterTts _tts = FlutterTts();
  final NeuralTts _neural = NeuralTts();
  final NeuralVoiceStore _voices = createVoiceStore();

  /// True once a neural voice is selected *and* loaded. Falls back to false
  /// on any load failure so a broken model degrades to the system voice
  /// rather than to silence.
  bool _useNeural = false;
  double _neuralSpeed = 1.0;

  PlayState _state = PlayState.idle;
  List<String> _chunks = const [];
  int _index = 0;
  bool _initialized = false;

  /// Increments on stop/pause/replay so a stale _run loop notices it has
  /// been superseded and exits without touching shared state.
  int _runToken = 0;

  PlayState get state => _state;
  int get chunkIndex => _index;
  int get chunkCount => _chunks.length;

  /// The sentences being read, for the caption and the lyrics view.
  List<String> get chunks => List.unmodifiable(_chunks);
  String get currentLine =>
      _index >= 0 && _index < _chunks.length ? _chunks[_index] : '';

  /// Mirrors progress out to the notification, lock screen and wake lock.
  void _pushSession() {
    unawaited(EchoNative.playbackUpdate(
      index: _index,
      total: _chunks.length,
      playing: _state == PlayState.playing,
      line: currentLine,
    ));
  }

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _checkVoices();
    await _tts.setLanguage('en-US');
    await applySettings();
    await _tts.awaitSpeakCompletion(true);
    try {
      // Ducks music instead of talking over it.
      await _tts.setAudioAttributesForNavigation();
    } catch (_) {
      // Non-Android or old engine: ducking is a nicety, not a dependency.
    }
    _tts.setErrorHandler((msg) {
      _state = PlayState.idle;
      _notify();
    });
    // Keeps a pending speak() future from dangling when stop() interrupts.
    _tts.setCancelHandler(() {});
  }

  /// Missing voice data is common on fresh budget devices — speak() silently
  /// no-ops. Detect it so the UI can offer ACTION_INSTALL_TTS_DATA instead.
  Future<void> _checkVoices() async {
    try {
      final langs = await _tts.getLanguages;
      final hasEnglish = langs is List &&
          langs.any((l) => l.toString().toLowerCase().startsWith('en'));
      if (!hasEnglish) {
        _state = PlayState.noVoice;
        _notify();
      }
    } catch (_) {
      // Engine didn't answer; let speak() be the judge.
    }
  }

  /// Pulls the user's pick from disk and applies it. Called before every
  /// read, not just at startup: the voice is chosen in the launcher's
  /// engine, so the overlay only ever learns about a change by re-reading
  /// (and `fresh` is what defeats this engine's own prefs cache).
  Future<void> applySettings() async {
    final settings = await VoiceSettings.load(fresh: true);

    // Neural first: if it loads, the system engine is not used at all.
    _useNeural = false;
    if (settings.kind == VoiceKind.neural) {
      final voice = _voices.byId(settings.neuralModelId);
      if (voice != null) {
        final paths = await _voices.pathsFor(voice);
        _useNeural = paths != null && await _neural.load(paths);
        // Our rate scale has 0.5 as normal; sherpa's has 1.0.
        _neuralSpeed = (settings.rate / 0.5).clamp(0.4, 2.0);
        // ignore: avoid_print
        print('ECHO voice=neural:${voice.id} loaded=$_useNeural '
            'speed=$_neuralSpeed');
        if (_useNeural) {
          if (_state == PlayState.noVoice) _state = PlayState.idle;
          return;
        }
      }
    }

    try {
      final name = settings.systemVoiceName;
      final locale = settings.systemVoiceLocale;
      if (settings.kind == VoiceKind.system && name != null && locale != null) {
        await _tts.setVoice({'name': name, 'locale': locale});
      }
      await _tts.setSpeechRate(settings.rate);
      await _tts.setPitch(settings.pitch);
      // ignore: avoid_print
      print('ECHO voice=${name ?? 'engine default'} rate=${settings.rate}');
    } catch (_) {
      // A voice can vanish (uninstalled, or a network voice while offline).
      // Falling back to the engine default is better than not speaking.
    }
  }

  Future<bool> installVoiceData() => EchoNative.installTtsData();

  Future<void> recheckVoices() async {
    if (_state != PlayState.noVoice) return;
    _state = PlayState.idle;
    await _checkVoices();
    _notify();
  }

  Future<void> play(List<String> chunks, {int startAt = 0}) async {
    await init();
    await applySettings();
    if (_state == PlayState.noVoice || chunks.isEmpty) {
      _notify();
      return;
    }
    _runToken++;
    await _stopAudio();
    _chunks = chunks;
    _index = startAt.clamp(0, chunks.length - 1);
    _state = PlayState.playing;
    // Claim the wake lock and controls before the first utterance, so a
    // screen-off read never has a window with nothing holding the CPU.
    await EchoNative.playbackStart(
      title: 'Echo',
      total: _chunks.length,
    );
    _pushSession();
    _notify();
    await _run();
  }

  /// Jumps to a sentence — the lyrics view's tap-to-backtrack. Safe to call
  /// while playing or paused; playback continues from [index].
  Future<void> seekTo(int index) async {
    if (_chunks.isEmpty) return;
    final target = index.clamp(0, _chunks.length - 1);
    final wasPlaying = _state == PlayState.playing;
    _runToken++; // retire the loop that is mid-utterance
    await _stopAudio();
    _index = target;
    onCursor?.call(_index);
    _pushSession();
    _notify();
    if (wasPlaying) {
      _state = PlayState.playing;
      await _run();
    }
  }

  Future<void> _run() async {
    final token = ++_runToken;
    // Neural synthesis is pipelined, so it needs its own loop; the cursor
    // and state handling are identical.
    if (_useNeural) {
      await _runNeural(token);
      return;
    }
    while (_index < _chunks.length &&
        _state == PlayState.playing &&
        token == _runToken) {
      final chunk = _chunks[_index];
      try {
        // Known sharp edge: on some flutter_tts versions, stop() while a
        // speak() future is pending leaves that future unresolved forever.
        await _tts.speak(chunk).timeout(
              estimateSpokenDuration(chunk) * 2 + const Duration(seconds: 5),
              onTimeout: () => 0,
            );
      } catch (_) {
        // A bad chunk shouldn't kill the whole read.
      }
      if (_state != PlayState.playing || token != _runToken) return;
      _index++;
      onCursor?.call(_index);
      _pushSession();
      _notify();
    }
    _finishIfDone(token);
  }

  /// Neural playback. `synthesize` blocks the isolate but `play` runs on a
  /// native audio thread, so generating sentence N+1 while N is still being
  /// spoken hides most of the synthesis cost — without it there would be an
  /// audible gap before every sentence.
  Future<void> _runNeural(int token) async {
    Uint8List? pending = _synthesizeAt(_index);

    while (_index < _chunks.length &&
        _state == PlayState.playing &&
        token == _runToken) {
      final current = pending;
      if (current == null) {
        // Nothing usable for this chunk; skip rather than stall.
        _index++;
        pending = _synthesizeAt(_index);
        continue;
      }

      // EchoPlayback already holds audio focus for the whole session, so
      // the engine must not take it per sentence as well.
      final playing = _neural.play(current, manageAudioSession: false);
      // Generate the next one while this is audible.
      pending = _synthesizeAt(_index + 1);
      final completed = await playing;

      if (_state != PlayState.playing || token != _runToken) return;
      if (!completed) return; // stopped mid-utterance
      _index++;
      onCursor?.call(_index);
      _pushSession();
      _notify();
    }
    _finishIfDone(token);
  }

  Uint8List? _synthesizeAt(int index) {
    if (index < 0 || index >= _chunks.length) return null;
    return _neural.synthesize(_chunks[index], speed: _neuralSpeed);
  }

  void _finishIfDone(int token) {
    if (token == _runToken && _index >= _chunks.length) {
      _state = PlayState.idle;
      _index = 0;
      unawaited(EchoNative.playbackStop());
      _notify();
      onComplete?.call();
    }
  }

  Future<void> pause() async {
    if (_state != PlayState.playing) return;
    _state = PlayState.paused;
    _runToken++; // retire the running loop
    await _stopAudio();
    _pushSession(); // also drops the wake lock while paused
    _notify();
  }

  /// Both engines pause the same way — stop and remember the cursor.
  Future<void> _stopAudio() async {
    if (_useNeural) {
      await _neural.stop();
    } else {
      await _tts.stop();
    }
  }

  Future<void> resume() async {
    if (_state != PlayState.paused) return;
    _state = PlayState.playing;
    _pushSession(); // re-acquires the wake lock
    _notify();
    await _run();
  }

  Future<void> stop() async {
    _state = PlayState.idle;
    _index = 0;
    _runToken++;
    await _stopAudio();
    await EchoNative.playbackStop();
    _notify();
  }

  void _notify() => onUpdate?.call();
}
