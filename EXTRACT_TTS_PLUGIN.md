# Brief: extract Echo's TTS engine into `echo_neural_tts`

You are picking this up cold. This supersedes an earlier draft that assumed
Echo kept its `standard`/`hd` flavour split. **It does not** — see M1.
Everything below was verified against the code, but re-check before acting on
anything load-bearing.

---

## The goal

Echo has an on-device neural text-to-speech setup that works well. It is about
to be needed in other projects (the next is a Flutter app called Comforter's
Lodge, at `C:\Users\HP\Desktop\PROJECTS\ComfortersLodge\mobile` — **that path
does not exist yet**, so there is no second consumer to design against).

Extract it into a standalone package, then migrate Echo onto it so there is
exactly one copy of this code.

**Echo is at** `C:\Users\HP\Desktop\PROJECTS\Flutter\echo` (a git repo).

**Package name:** `echo_neural_tts`. One package, not two — matching the
existing `packages/echo_native` naming convention.

**Platforms:** Android and iOS, both in v0.1.

### Explicitly out of scope

- **`lib/overlay/tts_controller.dart` stays in Echo.** 315 lines of chunked
  playback orchestration welded to Echo's MediaSession, wake lock, notification
  and overlay engine. It is an app concern. It will need editing to call the new
  package, but it does not move.
- **`lib/launcher/voice_page.dart` stays whole.** Verified by reading: 669 lines
  of settings page — system voices grouped by locale, speed slider, neural
  tiles, Echo's own copy, `flutter_tts` previews, `EchoNative.installTtsData`.
  The only reusable thing in it is a six-line `InstallStage`→label switch at
  line 461. Not worth extracting.
- **`lib/core/voice_settings.dart` stays whole — nothing moves.** Verified by
  reading: prefs keys are `echo.voice.*`, `SystemVoice` is `flutter_tts` map
  parsing, and there is a hardcoded table of English locale names. `VoiceKind`
  is the only generic symbol and it is two lines. The package is a *store and an
  engine*; which voice is selected is the app's business.
- No new voices, no new languages, no cloud TTS. Same three Piper voices.
- No changes to Echo's overlay, clipboard or notification code.

---

## Milestones

Each milestone ends in a state that builds and runs. Detail for each lives in
the correspondingly-named section below.

| # | Milestone | Done when | Needs the owner |
|---|---|---|---|
| **M1** | Remove the flavour split | Echo builds and runs with no `--flavor`; a neural voice still downloads and speaks | device check |
| **M2** | Package scaffold + Android native | Extraction and PCM playback run from the package's own plugin registration; Echo behaviourally unchanged | device check |
| **M3** | Dart API + Echo migration | Store and engine live in the package, catalogue is app-supplied, `echo_native` slimmed; Echo fully migrated | device check |
| **M4** | `example/` + tests + README | The example installs, speaks and removes a voice on Android; import-boundary test green | — |
| **M5** | iOS | Swift extraction + `AVAudioPlayerNode` playback, exercised by the example on iOS | **Mac or CI — see below** |
| **M6** | Release prep | `flutter analyze` clean and `flutter test` green in both projects; Echo release build installed and verified | device check |

M1 is behaviour-neutral and self-contained. M2 is the riskiest — native code
fails at runtime on a device, not at compile time — which is why it comes
before the Dart tidy-up rather than after.

### The M5 constraint

**iOS cannot be built on the development machine** (Windows; `flutter build ios`
requires Xcode on macOS). The Swift can be written blind, but it would reach the
package having never been compiled. Three ways forward, to be decided before M5
starts — M1 to M4 are unaffected either way:

1. **CI on a macOS runner** (recommended). GitHub Actions provides one; a
   workflow doing `flutter build ios --no-codesign` on `example/` catches
   compile and link errors, and a simulator run exercises extraction and
   playback for real. Turns "unverified" into "verified short of device audio".
2. **Defer M5.** Ship v0.1 Android-only with the Dart API already free of
   Android assumptions, so iOS lands later without a breaking change.
3. **Write it blind.** Only sensible if a Mac is coming soon. Whatever ships
   must then declare iOS support honestly — an unverified `ios:` entry in the
   pubspec is worse than no entry.

---

## What exists today

### Dart

| File | Lines | What it is |
|---|---|---|
| `lib/core/neural_voice.dart` | 211 | `NeuralVoice`, the `kNeuralVoices` catalogue, `NeuralVoicePaths`, `InstallStage`/`InstallProgress`, `NeuralVoiceStore` — download with progress, native extract, verify, remove, disk usage. **All static.** |
| `lib/overlay/neural_tts.dart` | 95 | `NeuralTts` — sherpa-onnx load/unload, `synthesize()` → PCM, `play()`, `stop()` |
| `lib/core/build_flags.dart` | 12 | `kNeuralVoicesAvailable = bool.fromEnvironment('ECHO_HD')` — **deleted in M1** |
| `packages/echo_native/lib/echo_native.dart` | ~150 | `EchoNative`, channel `echo/native` |

### Android

| File | What it is |
|---|---|
| `android/app/src/hd/kotlin/.../NeuralInstaller.kt` | Real implementation: streaming `tar.bz2` via commons-compress on a background executor, with a `safeChild` path-traversal guard |
| `android/app/src/standard/kotlin/.../NeuralInstaller.kt` | Stub that errors |
| `android/app/src/main/kotlin/.../MainActivity.kt` | Registers `echo/install` — with a comment warning that `package_rename` regenerates this file and drops the override |
| `packages/echo_native/android/.../EchoNativePlugin.java` | 288 lines: `echo/native`, including `playPcm`/`stopPcm`. Also `EchoPlayback.java` (354), `EchoPlaybackReceiver.java` (31) |

**Verified:** those two flavour source sets contain *nothing but*
`NeuralInstaller.kt`. No manifests, no resources, no separate labels. The entire
flavour dimension exists to serve one native-library exclusion.

---

## M1 — Remove the flavour split

Echo ships **HD only**, and already has. The `standard` flavour is dead.

Delete:

- `flavorDimensions` and both `productFlavors` from `android/app/build.gradle.kts`
- the `androidComponents { onVariants(...) }` jniLibs exclusion block
- the `"hdImplementation"(...)` scoping of commons-compress (plain
  `implementation` for now — it moves into the package in M2 anyway)
- `android/app/src/standard/` entirely
- `lib/core/build_flags.dart` and all five `kNeuralVoicesAvailable` sites
  (`neural_tts.dart:41`, `tts_controller.dart:114`, `voice_page.dart:64` and `:345`)
- the `MainActivity` override *and* its `package_rename` warning comment (the
  hazard disappears once the channel is plugin-registered in M2)
- all three configs in `.vscode/launch.json`
- `versionNameSuffix = "-hd"`

Then fix the docs, which are **out of date and now actively wrong**:

- `README.md` — the Build, "Why two flavours" and size-table sections all
  describe `standard` as "the one to ship". It is not and has not been.
- `store/release-notes-1.2.0.md` — omits neural voices on the stated grounds
  that hd does not go to Play. It does. This text is on the live listing.

After this commit `flutter run` works with no `--flavor` argument, which is the
failure documented in commit 629f658.

**This commit must not change app behaviour.** Build, install, confirm a neural
voice still downloads and speaks, then move on.

## M2 + M3 — Extract `echo_neural_tts`

Two layers in one package. The boundary is a hard rule:

> **Nothing in the store layer may import `sherpa_onnx`.**

That keeps the option of splitting the store into its own package later, with
`echo_neural_tts` re-exporting it — non-breaking for anyone already depending on
it. Enforce the rule with a test that greps the store sources, not with good
intentions.

```dart
// ── store layer: no sherpa import ──────────────────────────────────────────
class NeuralVoice { id, name, accent, downloadBytes }

class NeuralVoiceStore {
  NeuralVoiceStore({
    required List<NeuralVoice> catalogue,     // app-supplied, see below
    String baseUrl = kSherpaReleaseBase,      // was the ECHO_MODEL_BASE define
    Future<String?> Function()? rootResolver, // defaults to path_provider
    String subdirectory = 'voices',
  });
  Future<NeuralVoicePaths?> pathsFor(NeuralVoice v);
  Future<bool> isInstalled(NeuralVoice v);
  Future<void> install(NeuralVoice v, {void Function(InstallProgress)? onProgress});
  Future<void> remove(NeuralVoice v);
  Future<int> installedBytes();
}

// ── engine layer: imports sherpa ───────────────────────────────────────────
class NeuralTts {
  Future<bool> load(NeuralVoicePaths paths);   // takes paths, NOT a NeuralVoice
  Uint8List? synthesize(String text, {double speed = 1.0});
  Future<bool> play(Uint8List pcm, {bool manageAudioSession = true});
  Future<void> stop();
}
```

`load()` taking `NeuralVoicePaths` rather than `NeuralVoice` is deliberate: the
engine then knows nothing about catalogues or stores, and the import rule holds
in both directions.

### Four things that must change during extraction

1. **`echo/install` moves into the package's own `FlutterPlugin` registration.**
   It is registered in `MainActivity` today, which is why `package_rename` can
   silently break neural installs. A consumer must get the channel by adding a
   dependency and nothing else. Rename both channels while it is cheap —
   `echo/install` and `echo/native` are Echo-branded, and renaming after other
   apps depend on them is breaking.

2. **`pcmPlay` / `pcmStop` / `floatsToPcm16` move out of `echo_native`.** They
   are engine concerns: sherpa returns raw samples and something has to play
   them.

   **`pcmPlay` completes only when the audio has actually finished**, not when
   it has been queued. On Android that is the spin on
   `getPlaybackHeadPosition() < totalFrames` at `EchoNativePlugin.java:169`.
   That guarantee is what lets the caller synthesise the next sentence while the
   current one plays — it is the reason a stock audio package was not used.
   **Preserve it exactly on both platforms.**

   The rest of `EchoNative` stays in Echo: `playbackStart/Update/Stop`,
   `setPlaybackCommandHandler`, `readClipboard`, `deviceInfo`,
   `openBatterySettings`, `filesDir`. `installTtsData` concerns *system* voices
   and the controller that uses it stays behind — leave it in `echo_native`.

3. **Audio focus is now split across two plugins — resolve it explicitly.**
   `playPcm` requests focus per chunk via the legacy
   `requestAudioFocus(null, STREAM_MUSIC, ...)` (null listener) while
   `EchoPlayback` holds a modern `AudioFocusRequest` with a real focus-loss
   listener for the whole session. Those already coexist awkwardly — every
   sentence requests and abandons focus underneath a session that believes it
   owns it. It works today; moving `pcmPlay` out makes the coupling
   cross-package and invisible.

   Fix: `play(..., manageAudioSession:)`. Echo's `TtsController` passes `false`
   (the host owns focus via `playbackStart`); `voice_page`'s preview passes
   `true`, because it calls `play()` with no session at all. The hardcoded
   `USAGE_ASSISTANCE_ACCESSIBILITY` must become configurable for the same
   reason — it is an Echo choice, not a universal one.

4. **The catalogue becomes data.** `kNeuralVoices` is a hardcoded `const List`
   today, so adding a voice means releasing the package. The app supplies it.
   Ship Echo's three as an exported convenience constant so consumers are not
   forced to retype them, but the package must not require it.

   | id | name | accent | download |
   |---|---|---|---|
   | `vits-piper-en_US-amy-medium` | Amy | American English | 67.2 MB |
   | `vits-piper-en_US-lessac-medium` | Lessac | American English | 67.1 MB |
   | `vits-piper-en_GB-alba-medium` | Alba | British English | 67.1 MB |

   Base URL `https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models`,
   asset `<id>.tar.bz2`. The archive expands to a directory named after the id
   containing `<id minus "vits-piper-">.onnx`, `tokens.txt`, and
   `espeak-ng-data/`. **All three must exist** for a voice to count as installed
   — a half-finished extraction must never look usable. That logic is already in
   `NeuralVoiceStore.pathsFor`; keep it.

### Also

- `NeuralVoiceStore` is entirely static today and becomes an instance class.
  Mechanical, but it touches both call sites.
- `EchoNative.filesDir()` exists because `path_provider` does not work inside
  Echo's overlay (a service-hosted Flutter engine). That is an Echo problem, not
  a general one. The package defaults to `path_provider`; Echo injects
  `rootResolver`.
- **No availability flag.** `sherpa.initBindings()` is
  `DynamicLibrary.open('libsherpa-onnx-c-api.so')`, which throws a *catchable*
  `ArgumentError` when the library is absent, and `NeuralTts.load()` already
  wraps it in a try/catch. Expose a runtime `isAvailable` if useful, but the
  package must not read a dart-define — `ECHO_HD` is Echo's name, not a
  library's. (Worth confirming on device: `build_flags.dart` claims the process
  would crash on load. The sherpa Dart source says otherwise.)

## M3 — Migrate Echo

`TtsController` and `voice_page` change their calls only. No behaviour change.

---

## M5 — iOS

`sherpa_onnx` federates to `sherpa_onnx_ios` (vendored `sherpa_onnx.xcframework`,
iOS 13.0+), so **synthesis works on iOS with no new code** — the Dart FFI path
already resolves `sherpa_onnx.framework/sherpa_onnx` on that platform. Two
pieces need writing in Swift:

1. **`tar.bz2` extraction.** iOS ships `libbz2` in the SDK, so decompression is
   a bridging-header call rather than a vendored decoder. Tar is a hand-rolled
   512-byte-header reader, roughly 100 lines. **Port the `safeChild`
   path-traversal guard** — a tar entry named `../..` must not escape the
   install directory. Stream it; do not buffer. A voice is ~64MB compressed
   expanding to ~78MB, and buffering peaks near 140MB.

2. **PCM playback.** Use `AVAudioPlayerNode.scheduleBuffer(_:completionCallbackType:)`
   with `.dataPlayedBack`. That callback type fires when the buffer has actually
   been played back rather than merely rendered — an exact match for the Android
   guarantee, and cleaner than the spin loop. `AVAudioSession` category
   `.playback` with `.duckOthers` is the analogue of the Android focus request,
   gated behind the same `manageAudioSession` flag.

**Echo cannot verify any of this.** `flutter_overlay_window` is Android-only, so
Echo's core feature cannot exist on iOS and its `ios/` directory is vestigial
Flutter scaffold. The package therefore **needs its own `example/` app** — list
voices, install with progress, speak, remove. That example is the only way the
iOS half gets tested, and it is a required deliverable, not a nicety.

---

## Definition of done

- `echo_neural_tts` exists with its own `pubspec.yaml`, README and unit tests.
- The README documents the Android `jniLibs` exclusion snippet for consumers who
  want a slim build of their own app. Echo no longer needs it, but it is the
  expensive knowledge in this repo and costs nothing to write down.
- **A test asserts no `sherpa_onnx` import in the store layer.**
- The extraction channel is registered by the package. A consumer adds a
  dependency and nothing else — no `MainActivity` edits.
- The catalogue is supplied by the app; nothing voice-specific is *required* by
  the package.
- `example/` runs on both Android and iOS: a voice downloads with visible
  progress, extracts, verifies, speaks, and can be removed.
- **Echo builds and runs unchanged in behaviour**, with no flavour argument:

  ```
  flutter build apk --release
  flutter build appbundle --release
  ```

- `TtsController` is unchanged in behaviour, editing only its calls.
- `flutter analyze` clean, `flutter test` green in Echo and the package.
- `README.md` and `store/release-notes-1.2.0.md` no longer claim `standard`
  ships.

## How to work

Six milestones, in order, each reviewable alone. M1, M3 and M5 each end in a
commit; M2 and M4 fold into the M3 commit if they are short.
Do not push without being asked.

The riskiest step is moving the native code, because a mistake there fails at
runtime on a device rather than at compile time. Get Android moved and Echo
working against the package first; write the Swift second, against `example/`;
tidy the Dart API last.
