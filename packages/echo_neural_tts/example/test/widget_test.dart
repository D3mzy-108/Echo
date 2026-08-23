import 'package:echo_neural_tts_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('lists the bundled catalogue', (tester) async {
    await tester.pumpWidget(const ExampleApp());
    await tester.pump();

    expect(find.text('Amy'), findsOneWidget);
    expect(find.text('Lessac'), findsOneWidget);
    expect(find.text('Alba'), findsOneWidget);
  });
}
