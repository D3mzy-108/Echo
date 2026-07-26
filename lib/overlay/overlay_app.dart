import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/text_pipeline.dart';
import 'overlay_controller.dart';
import 'tts_controller.dart';

/// Design tokens (M5). The overlay sits on top of someone else's UI, so it
/// has to read as a quiet system surface, not a competing app.
class EchoTokens {
  EchoTokens._();

  static const surface = Color(0xFFFFFFFF);
  static const canvas = Color(0xFFF8FAFC); // slate-50
  static const text = Color(0xFF1E293B); // slate-800, never pure black
  static const secondary = Color(0xFF64748B); // slate-500
  static const accent = Color(0xFF818CF8); // muted indigo
  static const panelRadius = 28.0;
  static const nestedRadius = 16.0;
  static const pad = 24.0;
  static const gap = 16.0;

  /// Slate-tinted, not black, so it sits on any wallpaper.
  static const shadow = [
    BoxShadow(
      blurRadius: 30,
      spreadRadius: -8,
      color: Color(0x1A64748B),
      offset: Offset(0, 8),
    ),
  ];
}

class EchoOverlayApp extends StatelessWidget {
  const EchoOverlayApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: OverlayRoot(),
    );
  }
}

class OverlayRoot extends ConsumerWidget {
  const OverlayRoot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(overlayControllerProvider);
    // Draw nothing while the window is being resized/moved: a widget laid
    // out against the old window size lands in the wrong place, which shows
    // up as content flashing at screen centre or half off an edge.
    final child = ui.transitioning
        ? const SizedBox.shrink(key: ValueKey('transition'))
        : switch (ui.panel) {
            PanelState.ghost => const GhostBubble(key: ValueKey('ghost')),
            PanelState.intercept => InterceptPanel(
                key: ValueKey('intercept-${ui.grabSession}'),
              ),
            PanelState.dashboard => const DashboardBar(
                key: ValueKey('dashboard'),
              ),
          };
    return Material(
      type: MaterialType.transparency,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        reverseDuration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween(begin: 0.92, end: 1.0).animate(animation),
            child: child,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// State 1 — the ghost. 64dp circle, fades to 40% after 5s idle. Touches
/// outside the (small) window pass through to WhatsApp.
class GhostBubble extends ConsumerStatefulWidget {
  const GhostBubble({super.key});

  @override
  ConsumerState<GhostBubble> createState() => _GhostBubbleState();
}

class _GhostBubbleState extends ConsumerState<GhostBubble> {
  /// Awake, then at rest. The window is resized to match by the controller,
  /// so these must stay in step with OverlayWindows.ghost/ghostCompact.
  static const _awakeDiameter = 64.0;
  static const _restingDiameter = 40.0;

  @override
  void initState() {
    super.initState();
    // A dismissed bubble comes back already at rest. Otherwise start the
    // settle countdown — the controller owns the timer because it also has
    // to start it when the overlay is first shown, which this widget (built
    // in a pre-warmed engine) never sees.
    if (!ref.read(overlayControllerProvider).ghostCompact) {
      ref.read(overlayControllerProvider.notifier).wakeGhost();
    }
  }

  void _wake() => ref.read(overlayControllerProvider.notifier).wakeGhost();

  @override
  Widget build(BuildContext context) {
    final compact = ref.watch(overlayControllerProvider).ghostCompact;
    final diameter = compact ? _restingDiameter : _awakeDiameter;
    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _wake(),
        onTapCancel: _wake, // a drag also counts as interaction
        onTap: () => ref.read(overlayControllerProvider.notifier).tapGhost(),
        child: AnimatedOpacity(
          opacity: compact ? 0.4 : 1.0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            width: diameter,
            height: diameter,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            decoration: const BoxDecoration(
              color: EchoTokens.surface,
              shape: BoxShape.circle,
              boxShadow: EchoTokens.shadow,
            ),
            child: Icon(
              Icons.graphic_eq,
              color: EchoTokens.accent,
              size: compact ? 18 : 28,
            ),
          ),
        ),
      ),
    );
  }
}

/// State 2 — the intercept. Editable field pre-filled with the grab, char
/// count + duration estimate, Clear, and the primary "Read aloud" pill.
class InterceptPanel extends ConsumerStatefulWidget {
  const InterceptPanel({super.key});

  @override
  ConsumerState<InterceptPanel> createState() => _InterceptPanelState();
}

class _InterceptPanelState extends ConsumerState<InterceptPanel> {
  late final TextEditingController _text;

  /// Live drag offset in logical pixels while swiping the panel away.
  Offset _drag = Offset.zero;
  bool _dragging = false;

  static const _dismissDistance = 96.0;
  static const _dismissVelocity = 700.0;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(
      text: ref.read(overlayControllerProvider).grabbedText,
    );
    _text.addListener(() {
      setState(() {}); // live char count / estimate
      ref.read(overlayControllerProvider.notifier).touch();
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _dismiss() =>
      ref.read(overlayControllerProvider.notifier).dismissToGhost();

  void _onPanUpdate(DragUpdateDetails d) {
    ref.read(overlayControllerProvider.notifier).touch();
    setState(() {
      _dragging = true;
      _drag += d.delta;
    });
  }

  void _onPanEnd(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond;
    final flung = v.distance > _dismissVelocity;
    final far = _drag.distance > _dismissDistance;
    if (flung || far) {
      _dismiss();
      return;
    }
    setState(() {
      _dragging = false;
      _drag = Offset.zero; // springs back, animated by AnimatedSlide
    });
  }

  String _fmt(Duration d) {
    if (d.inSeconds < 45) return 'under a minute';
    final mins = (d.inSeconds / 60).round();
    return 'about $mins min';
  }

  @override
  Widget build(BuildContext context) {
    final ui = ref.watch(overlayControllerProvider);
    final notifier = ref.read(overlayControllerProvider.notifier);
    final chars = _text.text.length;
    final estimate = estimateSpokenDuration(_text.text);
    // Long-text guard (M8): above ~8k chars the estimate becomes the
    // headline — nobody wants to discover they committed to 11 minutes.
    final longText = chars > 8000;

    // The window is fullscreen in this state, so Flutter — not the window
    // manager — decides where the panel sits. It stays centered and inside
    // the safe area regardless of where the bubble was parked.
    final dragFade = (1 - _drag.distance / 260).clamp(0.45, 1.0).toDouble();
    final snap = _dragging ? Duration.zero : const Duration(milliseconds: 200);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _dismiss();
      },
      child: Stack(
        children: [
          // Scrim: tap anywhere outside the panel to put Echo away. This is
          // also what makes the fullscreen window feel modal rather than
          // like a hijacked screen.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _dismiss,
              child: const ColoredBox(color: Color(0x0D0F172A)),
            ),
          ),
          SafeArea(
            minimum: const EdgeInsets.all(12),
            child: AnimatedPadding(
              // Ride above the keyboard rather than hiding behind it.
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              duration: const Duration(milliseconds: 150),
              curve: Curves.easeOut,
              child: Center(
                child: AnimatedSlide(
                  offset: Offset(
                    _drag.dx / OverlayWindows.panel.w,
                    _drag.dy / OverlayWindows.panel.h,
                  ),
                  duration: snap,
                  curve: Curves.easeOut,
                  child: AnimatedOpacity(
                    opacity: dragFade,
                    duration: snap,
                    child: GestureDetector(
                      // Swipe the panel in any direction to dismiss; short
                      // drags spring back.
                      onPanUpdate: _onPanUpdate,
                      onPanEnd: _onPanEnd,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: OverlayWindows.panel.w,
                          maxHeight: OverlayWindows.panel.h,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(EchoTokens.pad),
                          decoration: BoxDecoration(
                            color: EchoTokens.surface,
                            borderRadius: BorderRadius.circular(
                              EchoTokens.panelRadius,
                            ),
                            boxShadow: EchoTokens.shadow,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // Grab handle: a visual affordance for the
                              // swipe-to-dismiss gesture.
                              Center(
                                child: Container(
                                  width: 36,
                                  height: 4,
                                  margin: const EdgeInsets.only(bottom: 16),
                                  decoration: BoxDecoration(
                                    color: EchoTokens.canvas,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextField(
                                  controller: _text,
                                  maxLines: null,
                                  expands: true,
                                  textAlignVertical: TextAlignVertical.top,
                                  style: const TextStyle(
                                    color: EchoTokens.text,
                                    fontSize: 14,
                                    height: 1.45,
                                  ),
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: EchoTokens.canvas,
                                    hintText: ui.grabFailed
                                        ? 'Nothing copied yet. Copy a '
                                            'message, then tap Echo — or '
                                            'paste here.'
                                        : null,
                                    hintStyle: const TextStyle(
                                      color: EchoTokens.secondary,
                                      fontSize: 13,
                                    ),
                                    contentPadding: const EdgeInsets.all(14),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(
                                        EchoTokens.nestedRadius,
                                      ),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: EchoTokens.gap),
                              Text(
                                chars == 0
                                    ? ' '
                                    : '$chars characters · '
                                        '${_fmt(estimate)}',
                                style: TextStyle(
                                  color: longText
                                      ? EchoTokens.accent
                                      : EchoTokens.secondary,
                                  fontSize: longText ? 14 : 12,
                                  fontWeight: longText
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                              const SizedBox(height: EchoTokens.gap),
                              Row(
                                children: [
                                  TextButton(
                                    onPressed: () {
                                      _text.clear();
                                      notifier.touch();
                                    },
                                    child: const Text(
                                      'Clear',
                                      style: TextStyle(
                                        color: EchoTokens.secondary,
                                      ),
                                    ),
                                  ),
                                  const Spacer(),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: EchoTokens.accent,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 24,
                                        vertical: 14,
                                      ),
                                      shape: const StadiumBorder(),
                                    ),
                                    onPressed: chars == 0
                                        ? null
                                        : () => notifier.readAloud(_text.text),
                                    child: const Text('Read aloud'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// State 3 — the dashboard. Sentence progress, a 2px ambient progress line,
/// pause/resume and stop. The window is back on pass-through flags, so
/// WhatsApp scrolls underneath while this plays.
class DashboardBar extends ConsumerWidget {
  const DashboardBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ui = ref.watch(overlayControllerProvider);
    final notifier = ref.read(overlayControllerProvider.notifier);

    final noVoice = ui.play == PlayState.noVoice;
    final playing = ui.play == PlayState.playing;
    final total = ui.chunkCount == 0 ? 1 : ui.chunkCount;
    final current = (ui.chunkIndex + 1).clamp(1, total);

    return Container(
      margin: const EdgeInsets.all(8),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: EchoTokens.surface,
        borderRadius: BorderRadius.circular(24),
        boxShadow: EchoTokens.shadow,
      ),
      child: noVoice
          ? Row(
              children: [
                const Expanded(
                  child: Text(
                    'No voice data installed',
                    style:
                        TextStyle(color: EchoTokens.text, fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: () => notifier.installVoiceData(),
                  child: const Text(
                    'Install voices',
                    style: TextStyle(color: EchoTokens.accent),
                  ),
                ),
              ],
            )
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$current of $total',
                        style: const TextStyle(
                          color: EchoTokens.secondary,
                          fontSize: 13,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _RoundIcon(
                      label: playing ? 'Pause' : 'Resume',
                      icon: playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      onTap: () =>
                          playing ? notifier.pause() : notifier.resume(),
                    ),
                    const SizedBox(width: 8),
                    _RoundIcon(
                      label: 'Stop',
                      icon: Icons.stop_rounded,
                      onTap: () => notifier.stopReading(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(1),
                  child: LinearProgressIndicator(
                    value: ui.chunkIndex / total,
                    minHeight: 2,
                    color: EchoTokens.accent.withValues(alpha: 0.7),
                    backgroundColor: EchoTokens.canvas,
                  ),
                ),
              ],
            ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(
            color: EchoTokens.canvas,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 22, color: EchoTokens.accent),
        ),
      ),
    );
  }
}
