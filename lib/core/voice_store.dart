import 'package:echo_native/echo_native.dart';
import 'package:echo_neural_tts/echo_neural_tts.dart';

/// Echo's neural voice store, configured once for both engines.
///
/// The launcher and the overlay are separate Flutter engines with separate
/// memory, so each builds its own instance — but they must agree on where
/// voices live or the overlay will not find what the launcher installed.
///
/// The storage root is injected rather than left to `path_provider`, which
/// is channel-based and therefore dead inside the overlay's service-hosted
/// engine. `EchoNative.filesDir` works in both.
NeuralVoiceStore createVoiceStore() => NeuralVoiceStore(
      catalogue: kPiperEnglishVoices,
      rootResolver: EchoNative.filesDir,
    );
