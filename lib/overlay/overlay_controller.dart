import 'dart:async';
import 'dart:ui' as ui;

import 'package:echo_native/echo_native.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/text_pipeline.dart';
import 'tts_controller.dart';

/// ghost      — idle bubble
/// intercept  — review/edit the grabbed text before reading
/// caption    — reading: bubble plus a caption pill showing the sentence
/// lyrics     — reading, expanded: the whole message, tap a line to jump
enum PanelState { ghost, intercept, caption, lyrics }

/// Window sizes in dp (the plugin converts natively). Ghost and dashboard
/// stay tight to their content: a large transparent window swallows taps in
/// its empty regions and WhatsApp stops responding around the invisible
/// bubble. The intercept is the exception — it goes full-screen on purpose,
/// with the panel centered by Flutter (immune to where the bubble was
/// dragged) and the scrim doubling as tap-outside-to-dismiss.
class OverlayWindows {
  OverlayWindows._();

  /// Awake bubble, and the shrunken one it settles into when idle. The
  /// window shrinks with the widget rather than just fading it: a window
  /// larger than what is drawn still swallows taps meant for WhatsApp.
  static const ghost = (w: 96, h: 96);
  static const ghostCompact = (w: 60, h: 60);

  /// Bubble plus caption pill. Wide enough for a readable line, short
  /// enough that it never becomes the bar it replaced.
  static const caption = (w: 330, h: 96);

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
    this.ghostCompact = false,
    this.transitioning = false,
    this.bubbleOnLeft = false,
    this.lines = const [],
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

  /// The bubble's resting state: small and faded. Set after the idle
  /// timeout, and immediately after a deliberate dismiss — waiting out the
  /// fade there would read as "it didn't take".
  final bool ghostCompact;

  /// True while the window is being resized/moved between states. Nothing
  /// is drawn during that gap: a widget rendered against a window that is
  /// about to change size lands in the wrong place for a frame or two.
  final bool transitioning;

  /// Which screen edge the bubble is parked against. The caption pill hangs
  /// off the opposite side so it always grows inward, never off-screen.
  final bool bubbleOnLeft;

  /// The sentences of the message being read, for the caption and lyrics.
  final List<String> lines;

  OverlayUiState copyWith({
    PanelState? panel,
    PlayState? play,
    int? chunkIndex,
    int? chunkCount,
    String? grabbedText,
    bool? grabFailed,
    int? grabSession,
    bool? ghostCompact,
    bool? transitioning,
    bool? bubbleOnLeft,
    List<String>? lines,
  }) {
    return OverlayUiState(
      panel: panel ?? this.panel,
      play: play ?? this.play,
      chunkIndex: chunkIndex ?? this.chunkIndex,
      chunkCount: chunkCount ?? this.chunkCount,
      grabbedText: grabbedText ?? this.grabbedText,
      grabFailed: grabFailed ?? this.grabFailed,
      grabSession: grabSession ?? this.grabSession,
      ghostCompact: ghostCompact ?? this.ghostCompact,
      transitioning: transitioning ?? this.transitioning,
      bubbleOnLeft: bubbleOnLeft ?? this.bubbleOnLeft,
      lines: lines ?? this.lines,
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
  String? _playingHash;

  @override
  OverlayUiState build() {
    tts = TtsController(
      onUpdate: _syncFromTts,
      onComplete: _onPlaybackComplete,
      onCursor: _persistCursor,
    );
    unawaited(_initTts());
    // Notification buttons, lock screen, headset/Bluetooth buttons, and
    // audio-focus changes (a call taking over) all arrive here.
    EchoNative.setPlaybackCommandHandler(_onPlaybackCommand);
    // The launcher pings us once the overlay is actually on screen. This
    // engine is pre-warmed at app launch, long before that, so it is the
    // only reliable moment to start the settle countdown — otherwise the
    // bubble is already shrunken the instant it appears.
    FlutterOverlayWindow.overlayListener.listen((event) {
      if (event == _shownPing) wakeGhost();
    });
    return const OverlayUiState();
  }

  static const _shownPing = 'echo.shown';

  Future<void> _initTts() => tts.init();

  void _log(String m) {
    // ignore: avoid_print
    print('ECHO $m');
  }

  // ── Transitions ─────────────────────────────────────────────────────────
  // Every transition is: hide content → move/resize the window → show the
  // new content. Widgets are never drawn against a window that is about to
  // change shape, and transitions never overlap (see _serialize).

  /// Where the bubble sat before expanding, so dismissing puts it back
  /// instead of snapping it to wherever the fullscreen window landed.
  OverlayPosition? _ghostAnchor;

  /// Serializes window transitions. A transition spans several awaited
  /// plugin calls, so dismissing and immediately re-tapping used to run
  /// collapse and expand concurrently — they interleaved their
  /// resize/move calls and the window ended up the wrong size or anchored
  /// off-screen (panel half into the top or bottom edge). Queueing means
  /// the collapse always finishes before the expand begins.
  Future<void> _queue = Future<void>.value();

  Future<void> _serialize(Future<void> Function() action) {
    final done = Completer<void>();
    _queue = _queue.then((_) async {
      try {
        await action();
      } catch (e) {
        _log('transition failed: $e');
      } finally {
        done.complete();
      }
    });
    return done.future;
  }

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

  /// The bubble is present in both the idle and the reading states, so what
  /// a tap means depends on which one we are in.
  Future<void> tapBubble() {
    if (state.panel == PanelState.caption) return openLyrics();
    return tapGhost();
  }

  /// Reading, expanded: the whole message with the current line locked in
  /// view. Fullscreen for the same reason the intercept panel is — Flutter
  /// lays it out, so it cannot spill off an edge.
  Future<void> openLyrics() => _serialize(() async {
        if (state.panel != PanelState.caption) return;
        final screen = _screenDp();
        state = state.copyWith(transitioning: true);
        // Go back to the ghost's size and anchor first, then expand from
        // there. Expanding straight out of the caption window inherited its
        // offset and left the fullscreen window hanging off the top with an
        // unpainted strip along the bottom; the intercept path works
        // precisely because it expands from the small window.
        await FlutterOverlayWindow.resizeOverlay(
          OverlayWindows.ghost.w,
          OverlayWindows.ghost.h,
          false,
        );
        await FlutterOverlayWindow.moveOverlay(const OverlayPosition(0, 0));
        await FlutterOverlayWindow.resizeOverlay(screen.w, screen.h, false);
        await FlutterOverlayWindow.moveOverlay(const OverlayPosition(0, 0));
        await FlutterOverlayWindow.updateFlag(OverlayFlag.focusPointer);
        state = state.copyWith(
          panel: PanelState.lyrics,
          transitioning: false,
        );
      });

  /// Back from the lyrics view to the caption pill. Playback is untouched —
  /// this is purely how much of it you are looking at.
  Future<void> closeLyrics() => _serialize(() async {
        if (state.panel != PanelState.lyrics) return;
        state = state.copyWith(transitioning: true);
        await Future.delayed(const Duration(milliseconds: 180));
        await _enterCaptionWindow();
        state = state.copyWith(
          panel: PanelState.caption,
          transitioning: false,
        );
      });

  /// Sizes and anchors the window for the bubble + caption pill, and works
  /// out which edge the bubble is on so the pill can hang off the inward
  /// side rather than off the screen.
  Future<void> _enterCaptionWindow() async {
    final screen = _screenDp();
    // Work the side out from the anchor captured before the panel expanded,
    // not from the live position: by the time we get here the intercept has
    // already gone fullscreen and moved the window to the origin, so asking
    // now always answers x=0 regardless of where the bubble actually sits.
    //
    // The window's gravity is CENTER|RIGHT and the plugin inverts drag
    // deltas for right-gravity windows, so x is the distance *from the right
    // edge* and grows positive as the bubble is dragged left.
    var onLeft = state.bubbleOnLeft;
    final anchor = _ghostAnchor;
    if (anchor != null) {
      final centreFromRight = anchor.x + OverlayWindows.ghost.w / 2;
      onLeft = centreFromRight > screen.w / 2;
      _log('caption side: anchorX=${anchor.x} screenW=${screen.w} '
          'onLeft=$onLeft');
    }
    await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
    await FlutterOverlayWindow.resizeOverlay(
      OverlayWindows.caption.w,
      OverlayWindows.caption.h,
      true,
    );
    if (anchor != null) {
      // Widening always extends leftward, because x is measured from the
      // right edge. That is what we want with the bubble parked right; with
      // it parked left the window would hang off the screen, so pull the
      // anchor in by the extra width and let it grow rightward instead.
      final grown = OverlayWindows.caption.w - OverlayWindows.ghost.w;
      final target = onLeft
          ? OverlayPosition(anchor.x - grown, anchor.y)
          : anchor;
      await FlutterOverlayWindow.moveOverlay(target);
    }
    state = state.copyWith(bubbleOnLeft: onLeft);
  }

  Future<void> tapGhost() => _serialize(() async {
        // Re-checked inside the queue: by the time a tap that arrived
        // mid-collapse gets its turn, the state may have moved on.
        if (state.panel != PanelState.ghost || state.transitioning) return;
        try {
          _ghostAnchor = await FlutterOverlayWindow.getOverlayPosition();
        } catch (_) {
          _ghostAnchor = null;
        }

        // Take focus while the window is still bubble-sized so the clipboard
        // read is legal — the bubble stays put and visible for the duration
        // instead of jumping to screen centre inside a fullscreen window.
        await FlutterOverlayWindow.updateFlag(OverlayFlag.focusPointer);
        final text = await _grabClipboard();
        _log('grab → ${text == null ? '<empty>' : '${text.length} chars'}');

        // Only now go fullscreen and let Flutter lay the panel out. A
        // fixed-size window inherits the bubble's position, so a bubble
        // parked near an edge pushed the panel off-screen; centring inside a
        // fullscreen window is immune to that, and the surrounding scrim
        // becomes the tap-outside dismiss target.
        //
        // Reset the anchor, resize, reset again. Resizing re-anchors the
        // window against its gravity, and a stale offset going in leaves
        // the fullscreen window hanging off an edge with an unpainted strip
        // along the opposite one.
        final screen = _screenDp();
        state = state.copyWith(transitioning: true);
        await FlutterOverlayWindow.moveOverlay(const OverlayPosition(0, 0));
        await FlutterOverlayWindow.resizeOverlay(screen.w, screen.h, false);
        await FlutterOverlayWindow.moveOverlay(const OverlayPosition(0, 0));

        state = state.copyWith(
          panel: PanelState.intercept,
          grabbedText: text ?? '',
          grabFailed: text == null,
          grabSession: state.grabSession + 1,
          transitioning: false,
        );
        touch();
      });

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

    _cancelIdle();
    await _serialize(() async {
      // Panel fades out first (M7 sequencing), then the window resizes
      // under cover of an empty frame, then the bubble + pill appear.
      state = state.copyWith(transitioning: true);
      await Future.delayed(const Duration(milliseconds: 180));
      await _enterCaptionWindow();
      state = state.copyWith(
        panel: PanelState.caption,
        chunkIndex: startAt,
        chunkCount: prepared.chunks.length,
        lines: prepared.chunks,
        transitioning: false,
      );
    });
    unawaited(tts.play(prepared.chunks, startAt: startAt));
  }

  /// Playback control from outside the overlay's own UI. The whole point is
  /// that a long read can be driven with the phone in a pocket.
  void _onPlaybackCommand(String command) {
    switch (command) {
      case 'play':
        unawaited(resume());
      case 'pause':
        unawaited(pause());
      case 'stop':
        unawaited(stopReading());
      case 'next':
        unawaited(tts.seekTo(tts.chunkIndex + 1));
      case 'previous':
        unawaited(tts.seekTo(tts.chunkIndex - 1));
    }
  }

  /// Tap-to-backtrack from the lyrics view. Keeps the panel open — the
  /// point is usually "I missed that, say it again", not "I'm done here".
  Future<void> seekToLine(int index) async {
    await tts.seekTo(index);
    if (state.panel == PanelState.lyrics) _cancelIdle();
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

  /// Shrinks the bubble to its resting size, or wakes it back up. The
  /// window follows the widget so the touch target matches what is drawn.
  ///
  /// Returns false when the window could not be resized — the plugin
  /// pre-warms this engine at app launch, so the very first idle timer can
  /// fire before the overlay service exists and `resizeOverlay` has no
  /// handler yet. The caller re-arms and tries again rather than leaving a
  /// shrunken widget inside a full-size window.
  Future<bool> setGhostCompact(bool compact) async {
    var applied = false;
    await _serialize(() async {
      if (state.panel != PanelState.ghost) return;
      if (state.ghostCompact == compact) {
        applied = true;
        return;
      }

      final size =
          compact ? OverlayWindows.ghostCompact : OverlayWindows.ghost;
      if (compact) {
        // Let the widget animate down before the window closes in on it,
        // otherwise the bubble is clipped mid-animation.
        state = state.copyWith(ghostCompact: true);
        await Future.delayed(const Duration(milliseconds: 220));
        if (state.panel != PanelState.ghost || !state.ghostCompact) return;
        try {
          await FlutterOverlayWindow.resizeOverlay(size.w, size.h, true);
          applied = true;
        } catch (_) {
          state = state.copyWith(ghostCompact: false); // put it back
        }
      } else {
        // Growing: make room first, then let the widget fill it.
        try {
          await FlutterOverlayWindow.resizeOverlay(size.w, size.h, true);
          applied = true;
        } catch (_) {}
        state = state.copyWith(ghostCompact: false);
      }
    });
    return applied;
  }

  Future<void> collapseToGhost({bool dimmed = false}) => _serialize(() async {
        if (state.panel == PanelState.ghost) return;
        _cancelIdle();
        // Fade the current content out, shrink the window while nothing is
        // drawn, then reveal the bubble already at its anchor. Flipping the
        // state first would render the bubble centred in the still-fullscreen
        // window for a beat, then snap it across the screen.
        state = state.copyWith(transitioning: true);
        await Future.delayed(const Duration(milliseconds: 180));
        await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
        // A dismissed bubble returns already at rest, so size the window to
        // match rather than shrinking it a beat later.
        final size =
            dimmed ? OverlayWindows.ghostCompact : OverlayWindows.ghost;
        await FlutterOverlayWindow.resizeOverlay(size.w, size.h, true);
        final anchor = _ghostAnchor;
        if (anchor != null) {
          await FlutterOverlayWindow.moveOverlay(anchor);
          _ghostAnchor = null;
        }
        state = state.copyWith(
          panel: PanelState.ghost,
          ghostCompact: dimmed,
          transitioning: false,
        );
      });

  Future<void> installVoiceData() async {
    await tts.installVoiceData();
  }

  // ── Idle handling ───────────────────────────────────────────────────────

  Timer? _ghostIdle;

  /// Brings the bubble back to full size and restarts the settle
  /// countdown. Called on touch, and when the overlay is first shown.
  void wakeGhost() {
    unawaited(setGhostCompact(false));
    _ghostIdle?.cancel();
    _ghostIdle = Timer(const Duration(seconds: 5), () async {
      final ok = await setGhostCompact(true);
      // Before the overlay service is up, resizeOverlay has no handler.
      // Keep trying so the bubble still settles once it is really visible.
      if (!ok) wakeGhost();
    });
  }

  void cancelGhostIdle() {
    _ghostIdle?.cancel();
    _ghostIdle = null;
  }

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
      final reading = state.panel == PanelState.caption ||
          state.panel == PanelState.lyrics;
      if (reading && tts.state == PlayState.idle) {
        state = state.copyWith(lines: const []);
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
