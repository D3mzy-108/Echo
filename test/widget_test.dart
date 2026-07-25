import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:echo/main.dart';

void main() {
  testWidgets('launcher shows the permission gate when nothing is granted',
      (tester) async {
    // Answer the overlay plugin's channel so the gate resolves untimely
    // spinner-free: permission not granted.
    const channel = MethodChannel('x-slayer/overlay_channel');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'checkPermission') return false;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(const ProviderScope(child: EchoApp()));
    await tester.pump();
    await tester.pump();

    expect(find.text('Echo'), findsOneWidget);
    expect(find.text('Grant overlay permission'), findsOneWidget);
  });
}
