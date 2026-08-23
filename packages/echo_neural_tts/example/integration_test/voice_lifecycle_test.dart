import 'dart:io';

import 'package:echo_neural_tts/echo_neural_tts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// The only thing that exercises the native halves for real: bzip2 + tar
/// extraction, the three-file verification, sherpa load, synthesis, and
/// playback. On iOS this is the sole proof the Objective-C works, because it
/// is written on a machine that cannot compile it.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final store = NeuralVoiceStore(catalogue: kPiperEnglishVoices);
  final voice = kPiperEnglishVoices.first;
  final tts = NeuralTts();

  tearDownAll(() async {
    await tts.stop();
    tts.dispose();
    await store.remove(voice);
  });

  testWidgets('a storage root resolves on this platform', (_) async {
    final dir = await store.directoryFor(voice);
    expect(dir, isNotNull);
    expect(dir, contains(voice.id));
  });

  testWidgets('nothing reads as installed before installing', (_) async {
    await store.remove(voice);
    expect(await store.isInstalled(voice), isFalse);
  });

  testWidgets(
    'install, verify, load, synthesize, play, remove',
    (_) async {
      final stages = <InstallStage>{};
      var lastFraction = 0.0;

      await store.install(
        voice,
        onProgress: (p) {
          stages.add(p.stage);
          if (p.fraction != null) lastFraction = p.fraction!;
        },
      );

      // Progress actually reported, not just a spinner.
      expect(stages, contains(InstallStage.downloading));
      expect(stages, contains(InstallStage.extracting));
      expect(stages, contains(InstallStage.done));
      expect(lastFraction, greaterThan(0.9));

      // Extraction produced all three pieces sherpa needs.
      final paths = await store.pathsFor(voice);
      expect(paths, isNotNull, reason: 'extraction did not produce a usable voice');
      expect(File(paths!.model).lengthSync(), greaterThan(1024 * 1024));
      expect(File(paths.tokens).lengthSync(), greaterThan(0));
      expect(Directory(paths.dataDir).listSync(), isNotEmpty);

      expect(await store.installedBytes(), greaterThan(50 * 1024 * 1024));

      // The archive must not be left behind.
      final dir = await store.directoryFor(voice);
      expect(File('${Directory(dir!).parent.path}/${voice.id}.tar.bz2').existsSync(),
          isFalse);

      expect(NeuralTts.isAvailable, isTrue, reason: 'sherpa runtime missing');
      expect(await tts.load(paths), isTrue);

      final pcm = tts.synthesize('Testing one two three.');
      expect(pcm, isNotNull);
      expect(pcm!.lengthInBytes, greaterThan(0));
      expect(tts.sampleRate, greaterThan(0));

      // Playback needs an audio route. A headless CI simulator may not have
      // one, so a false here is not necessarily a code fault — but it must
      // not hang or throw.
      final played = await tts.play(pcm);
      expect(played, isA<bool>());

      await store.remove(voice);
      expect(await store.isInstalled(voice), isFalse);
    },
    // ~67MB download plus extraction.
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
