import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:permission_handler/permission_handler.dart';

/// The main app has exactly one job: get permission, start the overlay, then
/// get out of the way. One screen, three states: not granted /
/// granted-not-running / running.
class LauncherScreen extends StatefulWidget {
  const LauncherScreen({super.key});

  @override
  State<LauncherScreen> createState() => _LauncherScreenState();
}

enum _Gate { checking, needsPermission, idle, running }

class _LauncherScreenState extends State<LauncherScreen>
    with WidgetsBindingObserver {
  _Gate _gate = _Gate.checking;

  static const _sampleText =
      'Echo spike test: the quick brown fox jumps over the lazy dog. '
      '🦊 And a link https://example.com/very/long/path to chew on later.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Overlay permission is a special-access grant with no result callback —
  /// the user comes back from a Settings page, so re-check on every resume.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    var next = _Gate.needsPermission;
    try {
      if (await FlutterOverlayWindow.isPermissionGranted()) {
        next =
            await FlutterOverlayWindow.isActive() ? _Gate.running : _Gate.idle;
      }
    } catch (_) {
      // Platform channel unavailable (widget tests) — stay at the gate.
    }
    if (mounted) setState(() => _gate = next);
  }

  Future<void> _requestPermission() async {
    await FlutterOverlayWindow.requestPermission();
    await _refresh();
  }

  Future<void> _start() async {
    // The plugin hosts the overlay in a foreground service; on Android 13+
    // its persistent notification needs POST_NOTIFICATIONS or the service
    // may be blocked from starting.
    await Permission.notification.request();
    await FlutterOverlayWindow.showOverlay(
      height: 120,
      width: 120, // dp — the plugin converts to px natively
      alignment: OverlayAlignment.centerRight,
      flag: OverlayFlag.defaultFlag, // taps outside pass through to WhatsApp
      enableDrag: true,
      positionGravity: PositionGravity.auto,
      overlayTitle: 'Echo',
      overlayContent: 'Tap the bubble to read text aloud',
    );
    await _refresh();
  }

  Future<void> _stop() async {
    await FlutterOverlayWindow.closeOverlay();
    await _refresh();
  }

  Future<void> _copySample() async {
    await Clipboard.setData(const ClipboardData(text: _sampleText));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sample text copied')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 48),
              Text('Echo', style: theme.textTheme.displaySmall),
              const SizedBox(height: 8),
              Text(
                'Reads WhatsApp messages aloud, without leaving the chat.',
                style: theme.textTheme.bodyLarge
                    ?.copyWith(color: const Color(0xFF64748B)),
              ),
              const Spacer(),
              ..._stateSection(theme),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _stateSection(ThemeData theme) {
    switch (_gate) {
      case _Gate.checking:
        return const [Center(child: CircularProgressIndicator())];
      case _Gate.needsPermission:
        return [
          Text(
            'Echo needs permission to draw over other apps. Android will '
            'open a Settings page — find Echo and allow it.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _requestPermission,
            child: const Text('Grant overlay permission'),
          ),
        ];
      case _Gate.idle:
        return [
          FilledButton(
            onPressed: _start,
            child: const Text('Start Echo'),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: _copySample,
            child: const Text('Copy sample text (dev)'),
          ),
        ];
      case _Gate.running:
        return [
          Text(
            'Echo is running. Open WhatsApp, copy a message, then tap the '
            'bubble.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: _stop,
            child: const Text('Stop Echo'),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: _copySample,
            child: const Text('Copy sample text (dev)'),
          ),
        ];
    }
  }
}
