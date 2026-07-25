import 'dart:async';

import 'package:echo_native/echo_native.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/text_pipeline.dart';
import 'tts_controller.dart';

enum PanelState { ghost, intercept, dashboard }

/// Window sizes in dp (the plugin converts natively). Keep the window tight
/// to the content: a large transparent window swallows taps in its empty
/// regions and WhatsApp stops responding around the invisible bubble.
class OverlayWindows {
  OverlayWindows._();

  static const ghost = (w: 96, h: 96);
  static const intercept = (w: 340, h: 480);
  static const dashboard = (w: 320, h: 96);
}

class OverlayUiState {
  const OverlayUiState({
    this.panel = PanelState.ghost,
    this.play = PlayState.idle,
    this.chunkIndex = 0,
    this.chunkCount = 0,
    this.grabbedText = '',
    this.grabFailed = false,
    this.grabSession = 0,
  });

  final PanelState panel;
  final PlayState play;
  final int chunkIndex;
  final int chunkCount;

  /// Prefill for the intercept field; [grabSession] bumps every new grab so
  /// the field widget knows to re-seed its controller.
  final String grabbedText;
  final bool grabFailed;
  final int grabSession;

  OverlayUiState copyWith({
    PanelState? panel,
    PlayState? play,
    int? chunkIndex,
    int? chunkCount,
    String? grabbedText,
    bool? grabFailed,
    int? grabSession,
  }) {
    return OverlayUiState(
      panel: panel ?? this.panel,
      play: play ?? this.play,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      chunkCount: chunkCount ?? this.chunkCount,
      grabbedText: grabbedText ?? this.grabbedText,
      grabFailed: grabFailed ?? this.grabFailed,
      grabSession: grabSession ?? this.grabSession,
    );
  }
}

final overlayControllerProvider =
    NotifierProvider<OverlayController, OverlayUiState>(OverlayController.new);

class OverlayController extends Notifier<OverlayUiState> {
  late final TtsController tts;
  Timer? _idle;

  // Crash-resume cursor (M8). Written as the cursor advances, cleared on
  // completion or explicit stop.
  static const _kCursorHash = 'echo.cursor.hash';
  static const _kCursorIndex = 'echo.cursor.index';
  static const _kRate = 'echo.rate';
  String? _playingHash;

  @override
  OverlayUiState build() {
    tts = TtsController(
      onUpdate: _syncFromTts,
      onComplete: _onPlaybackComplete,
      onCursor: _persistCursor,
    );
    unawaited(_initTts());
    return const OverlayUiState();
  }

  Future<void> _initTts() async {
    final prefs = await SharedPreferences.getInstance();
    await tts.init(rate: prefs.getDouble(_kRate) ?? 0.5);
  }

  void _log(String m) {
    // ignore: avoid_print
    print('ECHO $m');
  }

  // ── Transitions ─────────────────────────────────────────────────────────
  // Expanding: resize the window first, then swap content in (the switcher
  // animates it) — otherwise the growing widget is clipped by the still-
  // small window. Collapsing: swap content out first, shrink after.

  Future<void> tapGhost() async {
    if (state.panel != PanelState.ghost) return;
    // Dock back to the right-center anchor so the expanded panel is fully
    // on-screen even if the bubble was dragged somewhere wild.
    await FlutterOverlayWindow.moveOverlay(const OverlayPosition(0, 0));
    await FlutterOverlayWindow.resizeOverlay(
      OverlayWindows.intercept.w,
      OverlayWindows.intercept.h,
      false,
    );
    await FlutterOverlayWindow.updateFlag(OverlayFlag.focusPointer);
    final text = await _grabClipboard();
    _log('grab → ${text == null ? '<empty>' : '${text.length} chars'}');
    state = state.copyWith(
      panel: PanelState.intercept,
      grabbedText: text ?? '',
      grabFailed: text == null,
      grabSession: state.grabSession + 1,
    );
    touch();
  }

  /// updateFlag returns before the window manager has actually granted
  /// focus; poll with a deadline instead of trusting one delay. Null from
  /// the shim = empty clipboard OR not-focused-yet; both retry.
  Future<String?> _grabClipboard({
    Duration deadline = const Duration(milliseconds: 800),
  }) async {
    final end = DateTime.now().add(deadline);
    while (DateTime.now().isBefore(end)) {
      try {
        final text = await EchoNative.readClipboard()
            .timeout(const Duration(milliseconds: 150));
        if (text != null && text.isNotEmpty) return text;
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 50));
    }
    return null;
  }

  Future<void> readAloud(String rawText) async {
    final prepared = PreparedText.prepare(rawText);
    if (prepared.isEmpty) {
      state = state.copyWith(
        grabbedText: '',
        grabFailed: true,
        grabSession: state.grabSession + 1,
      );
      return;
    }

    // Resume from a crash-interrupted read of the same text (M8).
    final prefs = await SharedPreferences.getInstance();
    _playingHash = prepared.clean.hashCode.toString();
    var startAt = 0;
    if (prefs.getString(_kCursorHash) == _playingHash) {
      final saved = prefs.getInt(_kCursorIndex) ?? 0;
      if (saved > 0 && saved < prepared.chunks.length) startAt = saved;
    }

    _log('read aloud: ${prepared.chunks.length} chunks, '
        '~${prepared.estimate.inSeconds}s, startAt=$startAt');

    state = state.copyWith(
      panel: PanelState.dashboard,
      chunkIndex: startAt,
      chunkCount: prepared.chunks.length,
    );
    _cancelIdle();
    // Content swaps out, then the window shrinks under it (M7 sequencing).
    await Future.delayed(const Duration(milliseconds: 180));
    await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
    await FlutterOverlayWindow.resizeOverlay(
      OverlayWindows.dashboard.w,
      OverlayWindows.dashboard.h,
      false,
    );
    unawaited(tts.play(prepared.chunks, startAt: startAt));
  }

  Future<void> pause() async {
    await tts.pause();
    _touchIdle(const Duration(seconds: 60)); // parked too long → ghost
  }

  Future<void> resume() async {
    _cancelIdle();
    unawaited(tts.resume());
  }

  Future<void> stopReading() async {
    await tts.stop();
    await _clearCursor();
    _log('stopped');
    await collapseToGhost();
  }

  Future<void> collapseToGhost() async {
    if (state.panel == PanelState.ghost) return;
    _cancelIdle();
    state = state.copyWith(panel: PanelState.ghost);
    await Future.delayed(const Duration(milliseconds: 180));
    await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
    await FlutterOverlayWindow.resizeOverlay(
      OverlayWindows.ghost.w,
      OverlayWindows.ghost.h,
      true,
    );
  }

  Future<void> installVoiceData() async {
    await tts.installVoiceData();
  }

  // ── Idle handling ───────────────────────────────────────────────────────

  /// Call on every interaction inside the intercept panel.
  void touch() {
    if (state.panel == PanelState.intercept) {
      _touchIdle(const Duration(seconds: 45));
    }
  }

  void _touchIdle(Duration after) {
    _idle?.cancel();
    _idle = Timer(after, () => unawaited(collapseToGhost()));
  }

  void _cancelIdle() {
    _idle?.cancel();
    _idle = null;
  }

  // ── TTS plumbing ────────────────────────────────────────────────────────

  void _syncFromTts() {
    state = state.copyWith(
      play: tts.state,
      chunkIndex: tts.chunkIndex,
      chunkCount: tts.chunkCount == 0 ? state.chunkCount : tts.chunkCount,
    );
  }

  void _onPlaybackComplete() {
    _log('playback complete');
    unawaited(_clearCursor());
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (state.panel == PanelState.dashboard &&
          tts.state == PlayState.idle) {
        unawaited(collapseToGhost());
      }
    });
  }

  void _persistCursor(int index) {
    final hash = _playingHash;
    if (hash == null) return;
    unawaited(SharedPreferences.getInstance().then((prefs) async {
      await prefs.setString(_kCursorHash, hash);
      await prefs.setInt(_kCursorIndex, index);
    }));
  }

  Future<void> _clearCursor() async {
    _playingHash = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kCursorHash);
    await prefs.remove(_kCursorIndex);
  }
}
