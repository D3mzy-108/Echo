import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Import and export directives only — a doc comment that merely *mentions*
/// sherpa is fine, and in fact the store says so about itself.
Iterable<String> directivesOf(String path) {
  final file = File(path);
  expect(file.existsSync(), isTrue, reason: '$path is missing');
  return RegExp(r"^\s*(?:import|export)\s+'([^']+)'", multiLine: true)
      .allMatches(file.readAsStringSync())
      .map((m) => m.group(1)!);
}

/// The store layer must stay usable by an app that does not want the neural
/// runtime. If this fails, the two halves have grown together and splitting
/// the store into its own package would become a breaking change.
void main() {
  const storeLayer = [
    'lib/src/catalogue.dart',
    'lib/src/platform.dart',
    'lib/src/store.dart',
    'lib/src/voice.dart',
  ];

  for (final path in storeLayer) {
    test('$path does not import sherpa_onnx', () {
      expect(
        directivesOf(path).where((d) => d.contains('sherpa')),
        isEmpty,
        reason: '$path is in the store layer and must not reach for sherpa',
      );
    });
  }

  test('the store layer does not reach into the engine', () {
    for (final path in storeLayer) {
      expect(
        directivesOf(path).where((d) => d.contains('engine.dart')),
        isEmpty,
        reason: '$path would pull the engine in transitively',
      );
    }
  });

  test('the engine layer is where sherpa_onnx lives', () {
    expect(
      directivesOf('lib/src/engine.dart').where((d) => d.contains('sherpa')),
      isNotEmpty,
    );
  });
}
