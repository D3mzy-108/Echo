/// Compile-time switch for the neural-voice build.
///
/// The neural runtime is 25MB of native library that Android loads eagerly,
/// so it is stripped from the standard flavour (see android/app/build.gradle
/// .kts). Nothing may touch `sherpa_onnx` unless this is true — the library
/// simply is not in the APK, and calling in would crash on load.
///
/// Slim build:    flutter build apk --release --flavor standard
/// Neural build:  flutter build apk --release --flavor hd \
///                  --dart-define=ECHO_HD=true
const bool kNeuralVoicesAvailable = bool.fromEnvironment('ECHO_HD');
