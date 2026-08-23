/// On-device neural text-to-speech.
///
/// Two layers. The **store** — catalogue, download, extraction, verification,
/// removal — never imports `sherpa_onnx`. The **engine** does, and pulls in
/// ~25MB of native library per ABI with it.
///
/// That boundary is enforced by a test. It exists so the store can be split
/// into its own package later without breaking anyone depending on this one.
library;

export 'src/catalogue.dart' show kPiperEnglishVoices, kSherpaTtsModelBase;
export 'src/engine.dart' show NeuralTts;
export 'src/platform.dart' show AudioUsage, NeuralTtsPlatform;
export 'src/store.dart' show NeuralVoiceStore;
export 'src/voice.dart'
    show InstallProgress, InstallStage, NeuralVoice, NeuralVoicePaths;
