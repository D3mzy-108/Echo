## 0.1.0

Extracted from Echo.

- Voice store: catalogue, download with progress, native `tar.bz2` extraction,
  three-file verification, removal, disk usage.
- Neural engine: sherpa-onnx synthesis and PCM playback that completes only
  once the audio has finished rather than when it has been queued.
- Store layer imports no `sherpa_onnx`, asserted by a test.
- The catalogue is supplied by the app; `kPiperEnglishVoices` is a
  convenience, not a requirement.
- Android: `minSdk` 26, NDK 28.2+.
- iOS: written, **not yet compiled** — CI on a macOS runner is what will
  verify it. See the README.
