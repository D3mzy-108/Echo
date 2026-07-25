import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'launcher/launcher_screen.dart';
import 'overlay/overlay_app.dart';

void main() {
  runApp(const ProviderScope(child: EchoApp()));
}

/// Entry point for the overlay window's Flutter engine. The hosting foreground
/// service looks this function up by this exact name, and the pragma keeps AOT
/// tree-shaking from stripping it — without it, release builds show a blank
/// overlay with no stack trace.
@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: EchoOverlayApp()));
}

class EchoApp extends StatelessWidget {
  const EchoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Echo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF818CF8)),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
      ),
      home: const LauncherScreen(),
    );
  }
}
