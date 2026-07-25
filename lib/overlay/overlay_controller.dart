import 'dart:async';
import 'dart:ui' as ui;

import 'package:echo_native/echo_native.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/text_pipeline.dart';
import 'tts_controller.dart';

enum PanelState { ghost, intercept, dashboard }

/// Window sizes in dp (the plugin converts natively). Ghost and dashboard
/// stay tight to their content: a large transparent window swallows taps in
/// its empty regions and WhatsApp stops responding around the invisible
/// bubble. The intercept is the exception — it goes full-screen on purpose,
/// with the panel centered by Flutter (immune to where the bubble was
/// dragged) and the scrim doubling as tap-outside-to-dismiss.
class OverlayWindows {
  OverlayWindows._();

  static const ghost = (w: 96, h: 96);
  static const dashboard = (w: 320, h: 96);

  /// Max size of the intercept panel widget inside the fullscreen window.
  static const panel = (w: 340.0, h: 480.0);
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
    this.ghostStartsDimmed = false,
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

  /// After a deliberate dismiss the bubble should return already faded —
  /// waiting out the 5s fade would read as "it didn't take".
  final bool ghostStartsDimmed;

  OverlayUiState copyWith({
    PanelState? panel,
    PlayState? play,
    int? chunkIndex,
    int? chunkCount,
    String? grabbedText,
    bool? grabFailed,
    int? grabSession,
    bool? ghostStartsDimmed,
  }) {
    return OverlayUiState(
      panel: panel ?? this.panel,
      play: play ?? this.play,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      chunkCount: chunkCount ?? this.chunkCount,
      grabbedText: grabbedText ?? this.grabbedText,
      grabFailed: grabFailed ?? this.grabFailed,
      grabSession: grabSession ?? this.grabSession,
      ghostStartsDimmed: ghostStartsDimmed ?? this.ghostStartsDimmed,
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

  /// Where the bubble sat before expanding, so dismissing puts it back
  /// instead of snapping it to wherever the fullscreen window landed.
  OverlayPosition? _ghostAnchor;

  /// Full display size in dp. Read from `display`, not from the view: the
  /// overlay's own FlutterView reports the *window* size, which is 96dp
  /// while the ghost is showing.
  ({int w, int h}) _screenDp() {
    final display = ui.PlatformDispatcher.instance.views.first.display;
    final ratio = display.devicePixelRatio;
    if (ratio <= 0) return (w: 420, h: 900);
    return (
      w: (display.size.width / ratio).round().clamp(320, 4000),
      h: (display.size.height / ratio).round().clamp(480, 4000),
    );
  }

  Future<void> tapGhost() async {
    if (state.panel != PanelState.ghost) return;
    try {
      _ghostAnchor = await FlutterOverlayWindow.getOverlayPosition();
    } catch (_) {
      _ghostAnchor = null;
    }
    // Go fullscreen and let Flutter lay the panel out. A fixed-size window
    // inherits the bubble's position, so a bubble parked near the top edge
    // pushed the panel off-screen; centering inside a fullscreen window is
    // immune to that, and the surrounding scrim becomes the tap-outside
    // dismiss target.
    final screen = _screenDp();
    // Resize *then* move: resizing re-anchors the window against its
    // gravity, so moving first leaves a fullscreen window still hanging off
    // wherever the bubble was parked (panel ends up half off-screen when the
    // bubble is near the bottom).
    await FlutterOverlayWindow.resizeOverlay(screen.w, screen.h, false);
    await FlutterOverlayWindow.moveOverlay(const OverlayPosition(0, 0));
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
    // The intercept left the window parked at the origin, which puts the bar
    // under the status bar. Put it back near where the bubble was — that's
    // where the user is already looking.
    final anchor = _ghostAnchor;
    if (anchor != null) await FlutterOverlayWindow.moveOverlay(anchor);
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

  /// User-initiated dismiss: swipe the panel away, tap the scrim, or press
  /// back. Same collapse, but the bubble returns already dimmed so it reads
  /// as "put away" rather than "re-summoned".
  Future<void> dismissToGhost() async {
    if (state.panel != PanelState.intercept) return;
    _log('dismissed');
    await collapseToGhost(dimmed: true);
  }

  Future<void> collapseToGhost({bool dimmed = false}) async {
    if (state.panel == PanelState.ghost) return;
    _cancelIdle();
    state = state.copyWith(panel: PanelState.ghost, ghostStartsDimmed: dimmed);
    await Future.delayed(const Duration(milliseconds: 180));
    await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
    await FlutterOverlayWindow.resizeOverlay(
      OverlayWindows.ghost.w,
      OverlayWindows.ghost.h,
      true,
    );
    // Put the bubble back where the user left it.
    final anchor = _ghostAnchor;
    if (anchor != null) {
      await FlutterOverlayWindow.moveOverlay(anchor);
      _ghostAnchor = null;
    }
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
