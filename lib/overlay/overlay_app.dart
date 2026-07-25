import 'dart:async';

import 'package:echo_native/echo_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';

/// M1 spike overlay: a grey square that (a) proves the overlay engine runs in
/// a release build, (b) exercises the focus-steal + clipboard-grab dance, and
/// (c) reports what happened both on the square itself and to logcat.
class EchoOverlayApp extends StatelessWidget {
  const EchoOverlayApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: OverlaySpike(),
    );
  }
}

class OverlaySpike extends StatefulWidget {
  const OverlaySpike({super.key});

  @override
  State<OverlaySpike> createState() => _OverlaySpikeState();
}

class _OverlaySpikeState extends State<OverlaySpike> {
  String _status = 'Echo\ntap to grab';
  int _attempt = 0;
  bool _busy = false;

  static void _log(String message) {
    // print, not debugPrint: the M1 release-build check reads logcat, and
    // print is guaranteed to reach it in AOT builds.
    // ignore: avoid_print
    print('ECHO $message');
  }

  Future<void> _grab() async {
    if (_busy) return;
    _busy = true;
    _attempt++;
    setState(() => _status = 'grab #$_attempt…');
    var outcome = 'error';
    try {
      await FlutterOverlayWindow.updateFlag(OverlayFlag.focusPointer);
      outcome = await _readClipboardWhenFocused();
    } catch (e) {
      outcome = 'error: $e';
    } finally {
      try {
        await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
      } catch (_) {}
      _busy = false;
    }
    _log('grab #$_attempt → $outcome');
    if (mounted) setState(() => _status = outcome);
  }

  /// updateFlag returns before the window manager has actually granted focus,
  /// so poll against a deadline instead of trusting one delay. Reads go
  /// through the echo_native shim: Flutter's own Clipboard channel has no
  /// native listener in this service-hosted engine (M1 finding). A null from
  /// the shim means "empty, or Android denied the read because our window
  /// isn't focused yet" — both retry until the deadline.
  Future<String> _readClipboardWhenFocused({
    Duration deadline = const Duration(milliseconds: 800),
  }) async {
    final end = DateTime.now().add(deadline);
    while (DateTime.now().isBefore(end)) {
      try {
        final text = await EchoNative.readClipboard()
            .timeout(const Duration(milliseconds: 150));
        if (text != null && text.isNotEmpty) return text;
      } on TimeoutException {
        // Shouldn't happen with the shim; keep the guard anyway.
      } on MissingPluginException {
        return 'NO HANDLER: echo_native not registered in this engine';
      } on PlatformException catch (e) {
        return 'PLATFORM ERROR: ${e.code} ${e.message}';
      }
      await Future.delayed(const Duration(milliseconds: 50));
    }
    return 'NULL: clipboard empty or unreadable after '
        '${deadline.inMilliseconds}ms';
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _grab,
        child: Container(
          margin: const EdgeInsets.all(6),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: const Color(0xE64B5563), // grey, slightly translucent
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            child: Text(
              _status,
              textAlign: TextAlign.center,
              maxLines: 7,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
