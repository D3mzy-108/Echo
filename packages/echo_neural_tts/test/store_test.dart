import 'dart:io';

import 'package:echo_neural_tts/echo_neural_tts.dart';
import 'package:flutter_test/flutter_test.dart';

const _amy = NeuralVoice(
  id: 'vits-piper-en_US-amy-medium',
  name: 'Amy',
  accent: 'American English',
  downloadBytes: 67200000,
);

void main() {
  late Directory root;
  late NeuralVoiceStore store;

  setUp(() {
    root = Directory.systemTemp.createTempSync('echo_neural_tts_test');
    store = NeuralVoiceStore(
      catalogue: const [_amy],
      rootResolver: () async => root.path,
    );
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  /// Writes [pieces] of the three files sherpa needs, in a fixed order, so a
  /// test can build a deliberately half-finished install.
  Future<void> installPieces(int pieces) async {
    final dir = Directory('${root.path}/voices/${_amy.id}');
    await dir.create(recursive: true);
    if (pieces > 0) {
      File('${dir.path}/${_amy.modelFileName}').writeAsStringSync('model');
    }
    if (pieces > 1) File('${dir.path}/tokens.txt').writeAsStringSync('tokens');
    if (pieces > 2) Directory('${dir.path}/espeak-ng-data').createSync();
  }

  group('NeuralVoice', () {
    test('model file name drops the framework prefix', () {
      expect(_amy.modelFileName, 'en_US-amy-medium.onnx');
    });

    test('download label is human-sized', () {
      expect(_amy.downloadLabel, '64 MB download');
    });
  });

  group('catalogue', () {
    test('byId finds a voice', () => expect(store.byId(_amy.id), _amy));
    test('byId misses cleanly', () => expect(store.byId('nope'), isNull));
    test('byId tolerates null', () => expect(store.byId(null), isNull));

    test('the bundled Piper catalogue has three distinct ids', () {
      final ids = kPiperEnglishVoices.map((v) => v.id).toSet();
      expect(ids, hasLength(kPiperEnglishVoices.length));
    });
  });

  group('urlFor', () {
    test('composes against the default release host', () {
      expect(store.urlFor(_amy), '$kSherpaTtsModelBase/${_amy.id}.tar.bz2');
    });

    test('honours a mirror', () {
      final mirrored = NeuralVoiceStore(
        catalogue: const [_amy],
        baseUrl: 'http://127.0.0.1:8770',
        rootResolver: () async => root.path,
      );
      expect(
        mirrored.urlFor(_amy),
        'http://127.0.0.1:8770/${_amy.id}.tar.bz2',
      );
    });
  });

  group('pathsFor', () {
    test('is null when nothing is installed', () async {
      expect(await store.pathsFor(_amy), isNull);
      expect(await store.isInstalled(_amy), isFalse);
    });

    // The one that matters: a download that died mid-extraction leaves some
    // of the three files behind, and must never read as usable.
    test('is null when only the model landed', () async {
      await installPieces(1);
      expect(await store.pathsFor(_amy), isNull);
    });

    test('is null when espeak data is still missing', () async {
      await installPieces(2);
      expect(await store.pathsFor(_amy), isNull);
    });

    test('resolves once all three pieces exist', () async {
      await installPieces(3);
      final paths = await store.pathsFor(_amy);
      expect(paths, isNotNull);
      expect(paths!.model, endsWith('en_US-amy-medium.onnx'));
      expect(paths.tokens, endsWith('tokens.txt'));
      expect(paths.dataDir, endsWith('espeak-ng-data'));
      expect(await store.isInstalled(_amy), isTrue);
    });

    test('respects a custom subdirectory', () async {
      final nested = NeuralVoiceStore(
        catalogue: const [_amy],
        subdirectory: 'models',
        rootResolver: () async => root.path,
      );
      expect(await nested.directoryFor(_amy), '${root.path}/models/${_amy.id}');
    });
  });

  group('disk', () {
    test('installedBytes is zero before anything is installed', () async {
      expect(await store.installedBytes(), 0);
    });

    test('installedBytes counts what is on disk', () async {
      await installPieces(3);
      expect(await store.installedBytes(), greaterThan(0));
    });

    test('remove deletes the voice directory', () async {
      await installPieces(3);
      await store.remove(_amy);
      expect(await store.isInstalled(_amy), isFalse);
      expect(Directory('${root.path}/voices/${_amy.id}').existsSync(), isFalse);
    });

    test('remove on a missing voice is a no-op', () async {
      await store.remove(_amy);
      expect(await store.isInstalled(_amy), isFalse);
    });

    test('a null storage root disables the store rather than throwing', () async {
      final rootless = NeuralVoiceStore(
        catalogue: const [_amy],
        rootResolver: () async => null,
      );
      expect(await rootless.directoryFor(_amy), isNull);
      expect(await rootless.pathsFor(_amy), isNull);
      expect(await rootless.installedBytes(), 0);
    });
  });
}
