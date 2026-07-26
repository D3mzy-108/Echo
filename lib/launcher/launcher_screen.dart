import 'package:echo_native/echo_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:permission_handler/permission_handler.dart';

import '../overlay/overlay_controller.dart' show OverlayWindows;
import 'voice_page.dart';

/// The main app has exactly one job: get permission, start the overlay, then
/// get out of the way. This screen doubles as the tester onboarding (M8):
/// what to grant, why, and where the OEM hid the toggles.
class LauncherScreen extends StatefulWidget {
  const LauncherScreen({super.key});

  @override
  State<LauncherScreen> createState() => _LauncherScreenState();
}

enum _Gate { checking, needsPermission, idle, running }

class _LauncherScreenState extends State<LauncherScreen>
    with WidgetsBindingObserver {
  _Gate _gate = _Gate.checking;
  String _manufacturer = '';

  static const _sampleText =
      'Echo sample: the quick brown fox jumps over the lazy dog. '
      '🦊 And a link https://example.com/very/long/path to chew on. '
      'A second sentence so the progress counter has something to count!';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _loadDeviceInfo();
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

  Future<void> _loadDeviceInfo() async {
    try {
      final info = await EchoNative.deviceInfo();
      if (mounted) {
        setState(() => _manufacturer =
            '${info['manufacturer'] ?? ''} ${info['brand'] ?? ''}'
                .toLowerCase());
      }
    } catch (_) {}
  }

  Future<void> _requestPermission() async {
    await FlutterOverlayWindow.requestPermission();
    await _refresh();
  }

  Future<void> _start() async {
    // showOverlay takes raw pixels while resizeOverlay takes dp and
    // converts (flutter_overlay_window 0.5.0 is inconsistent here). Passing
    // dp to both made the bubble start small and then jump to 2.4x that
    // size the first time anything resized it, permanently. Convert here so
    // the initial window matches every later resize. Read before the await
    // so no BuildContext is used across the gap.
    final px = MediaQuery.devicePixelRatioOf(context);
    // The plugin hosts the overlay in a foreground service; on Android 13+
    // its persistent notification needs POST_NOTIFICATIONS or the service
    // may be blocked from starting.
    await Permission.notification.request();
    await FlutterOverlayWindow.showOverlay(
      height: (OverlayWindows.ghost.h * px).round(),
      width: (OverlayWindows.ghost.w * px).round(),
      alignment: OverlayAlignment.centerRight,
      flag: OverlayFlag.defaultFlag, // taps outside pass through to WhatsApp
      enableDrag: true,
      positionGravity: PositionGravity.auto, // free edge-snap (F7.1)
      overlayTitle: 'Echo',
      overlayContent: 'Tap the bubble to read text aloud',
    );
    await _refresh();
    // showOverlay returns before the service finishes starting, so the
    // first isActive() can race false; settle the UI a beat later.
    await Future.delayed(const Duration(milliseconds: 800));
    await _refresh();
    // Tell the overlay it is now actually on screen so it starts its
    // settle countdown from here rather than from engine pre-warm.
    try {
      await FlutterOverlayWindow.shareData('echo.shown');
    } catch (_) {}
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

  bool _isAny(List<String> keys) => keys.any(_manufacturer.contains);

  /// Heavily customised skins gate overlays behind a second permission the
  /// standard grant does not cover, and kill background services besides.
  String get _oemAdvice {
    if (_isAny(['xiaomi', 'redmi', 'poco'])) {
      return 'Xiaomi phones need one extra switch: Settings → Apps → Manage '
          'apps → Echo → Other permissions → allow "Display pop-up windows '
          'while running in the background". Then set Battery saver for '
          'Echo to "No restrictions".';
    }
    if (_isAny(['tecno', 'infinix', 'itel'])) {
      return 'On Tecno / Infinix / itel, open Settings → Apps → Echo and '
          'allow "Display over other apps" AND any "pop-up window" toggle '
          'in the permissions list. Then in Battery settings, remove Echo '
          'from any cleaner/optimiser so the bubble is not killed.';
    }
    if (_isAny(['oppo', 'realme'])) {
      return 'On Oppo / Realme, allow "Display over other apps" in app '
          'settings, and in Battery → Echo choose "Don\'t optimise" / allow '
          'background activity.';
    }
    if (_isAny(['vivo', 'iqoo'])) {
      return 'On Vivo, enable "Display pop-up window" and "Background '
          'pop-up window" under Echo\'s permissions, and allow high '
          'background power consumption.';
    }
    return 'If the bubble disappears after a while, exempt Echo from '
        'battery optimisation so Android does not kill it in the '
        'background.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            Text('Echo', style: theme.textTheme.displaySmall),
            const SizedBox(height: 8),
            Text(
              'Reads WhatsApp messages aloud, without leaving the chat.',
              style: theme.textTheme.bodyLarge
                  ?.copyWith(color: const Color(0xFF64748B)),
            ),
            const SizedBox(height: 32),
            _StepTile(
              index: 1,
              done: _gate == _Gate.idle || _gate == _Gate.running,
              title: 'Allow "Display over other apps"',
              body: 'Echo draws a small bubble on top of WhatsApp. Android '
                  'opens a Settings page — find Echo and switch it on.',
            ),
            _StepTile(
              index: 2,
              done: _gate == _Gate.running,
              title: 'Start Echo',
              body: 'A bubble appears at the right edge of the screen. '
                  'You can drag it anywhere; it snaps to the edges.',
            ),
            const _StepTile(
              index: 3,
              done: false,
              title: 'Open WhatsApp and copy a message',
              body: 'Long-press a message → Copy → tap the bubble. Edit if '
                  'you like, press "Read aloud", and keep scrolling while '
                  'it plays.',
            ),
            const SizedBox(height: 24),
            ..._actions(theme),
            const SizedBox(height: 16),
            Card(
              elevation: 0,
              color: const Color(0xFFF8FAFC),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                leading: const Icon(
                  Icons.record_voice_over_outlined,
                  color: Color(0xFF818CF8),
                ),
                title: const Text('Voice'),
                subtitle: const Text(
                  'Choose how Echo sounds',
                  style: TextStyle(fontSize: 12),
                ),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const VoicePage(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: _copySample,
                child: const Text('Copy sample text (dev)'),
              ),
            ),
            const SizedBox(height: 24),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              shape: const Border(),
              title: Text(
                'The bubble isn\'t showing?',
                style: theme.textTheme.titleSmall,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _oemAdvice,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: const Color(0xFF64748B)),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: openAppSettings,
                        child: const Text('App settings'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: EchoNative.openBatterySettings,
                        child: const Text('Battery settings'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(ThemeData theme) {
    switch (_gate) {
      case _Gate.checking:
        return const [Center(child: CircularProgressIndicator())];
      case _Gate.needsPermission:
        return [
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
        ];
      case _Gate.running:
        return [
          Text(
            'Echo is running — the bubble is on your screen.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: const Color(0xFF64748B)),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _stop,
            child: const Text('Stop Echo'),
          ),
        ];
    }
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.index,
    required this.done,
    required this.title,
    required this.body,
  });

  final int index;
  final bool done;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: done ? const Color(0xFF818CF8) : const Color(0xFFF1F5F9),
              shape: BoxShape.circle,
            ),
            child: done
                ? const Icon(Icons.check, size: 16, color: Colors.white)
                : Text(
                    '$index',
                    style: const TextStyle(
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: const Color(0xFF64748B), height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
