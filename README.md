# Echo

Echo reads WhatsApp messages aloud — without you ever leaving the chat.

A small bubble floats over WhatsApp. Copy a message, tap the bubble, skim or
edit the text, press **Read aloud**, and keep scrolling while it plays. No
app-switching, no share-sheet detours.

**Android only.** The whole product is a `SYSTEM_ALERT_WINDOW` overlay, which
has no iOS equivalent.

## How it works

The app is two Flutter engines in one process:

- **Launcher** (`lib/launcher/`) — a single onboarding screen. Its only jobs
  are getting the overlay + notification permissions, starting/stopping the
  overlay service, and telling testers where their OEM hid the toggles.
- **Overlay** (`lib/overlay/`) — a second engine hosted by
  `flutter_overlay_window`'s foreground service, entered through
  `overlayMain()` in [lib/main.dart](lib/main.dart). It runs a three-state UI:

  | State | What it is |
  |---|---|
  | Ghost | 64dp bubble, edge-snapped, fades when idle; taps outside pass through |
  | Intercept | Editable panel pre-filled with the grabbed clipboard text, char count + duration estimate |
  | Dashboard | Slim playback bar — sentence progress, pause/resume, stop — while WhatsApp stays usable underneath |

- **Text pipeline** (`lib/core/text_pipeline.dart`) — pure Dart. Sanitizes
  chat text (URLs, emoji, WhatsApp headers, `WHYYYY!!!!`), chunks it under the
  TTS input limit, estimates spoken duration. Fully unit-tested.
- **`packages/echo_native`** — a tiny local plugin. Flutter's own `Clipboard`
  API has no native handler inside a service-hosted engine, so clipboard
  reads (plus device info, TTS-data install, battery-settings intents) go
  through this shim. It auto-registers into both engines.

## Requirements

- Flutter 3.32+ (Dart 3.8+)
- Android SDK 36, NDK 27, JDK 17
- A **physical Android device** (minSdk 26) for anything overlay- or
  TTS-related — emulators work for a smoke test but lie about focus,
  audio, and OEM behaviour

## Setup

```sh
flutter pub get
```

### Release signing

`android/key.properties` and the keystore are gitignored. Without them,
release builds fall back to **debug signing** (fine for local work, wrong for
distribution — testers would have to uninstall to upgrade later).

To sign properly, place a keystore at `android/app/echo-release.jks` and
create `android/key.properties`:

```properties
storePassword=<password>
keyPassword=<password>
keyAlias=echo
storeFile=echo-release.jks
```

> Back both files up somewhere private. Losing them permanently breaks
> upgrades for every installed tester.

## Run (development)

**A flavour is required.** This project defines `standard` and `hd`, so a
bare `flutter run` (or the IDE's plain run button) fails with:

> Gradle build failed to produce an .apk file.

That message is misleading — the build succeeded. Without `--flavor`,
Gradle runs the aggregate `assembleDebug`, which builds *both* flavours
into `apk/standard/debug/` and `apk/hd/debug/`, and Flutter then looks for
an unflavoured `app-debug.apk` that a flavoured project never produces.

```sh
flutter run --flavor standard
flutter run --flavor hd --dart-define=ECHO_HD=true   # neural voices
```

VS Code users can just pick a configuration from the run dropdown —
[.vscode/launch.json](.vscode/launch.json) defines both with the flags
already set.

Then in the app: grant the overlay permission → **Start Echo** → copy some
text (the launcher has a *Copy sample text* dev button) → tap the bubble.

On an emulator you can skip the Settings round-trip:

```sh
adb shell appops set com.app.echo SYSTEM_ALERT_WINDOW allow
adb shell pm grant com.app.echo android.permission.POST_NOTIFICATIONS
```

## Build

There are two flavours. **`standard`** is the one to ship; **`hd`** adds
on-device neural voices at a large size cost (see below).

```sh
# Standard — what testers get. ~48 MB fat, ~19 MB per-ABI.
flutter build apk --release --flavor standard
flutter build apk --release --flavor standard --split-per-abi

# HD — adds on-device neural TTS. ~150 MB fat, ~45 MB per-ABI.
flutter build apk --release --flavor hd --dart-define=ECHO_HD=true

# App bundle — only needed for Play Store uploads
flutter build appbundle --release --flavor standard
```

Outputs land in `build/app/outputs/flutter-apk/` (APKs) and
`build/app/outputs/bundle/` (AAB). Install with
`adb install -r build/app/outputs/flutter-apk/app-standard-release.apk`.

### Why two flavours

The neural TTS runtime is 25.3 MB of native library per ABI — 20.7 MB of
ONNX Runtime plus 4.6 MB of sherpa-onnx — and Android loads native
libraries eagerly, so it cannot be made conditional at runtime. Bundling it
for everyone would more than double the download for testers who never
enable a neural voice, which matters on metered mobile data.

So `standard` strips those libraries at packaging time (see the
`androidComponents` block in [android/app/build.gradle.kts](android/app/build.gradle.kts))
and the Dart side is fenced off behind
[`kNeuralVoicesAvailable`](lib/core/build_flags.dart), a `bool.fromEnvironment`
const that folds the neural code paths out of the standard build entirely.
**Nothing may call into `sherpa_onnx` unless that flag is true** — the
library is not in the APK and the process would crash on load.

Verified sizes (fat APK, all four ABIs):

| Flavour | Size | arm64 native libs |
|---|---|---|
| `standard` | 48.6 MB | `libapp.so`, `libflutter.so` only |
| `hd` | 150.6 MB | the above plus `libonnxruntime.so` (20.7 MB), `libsherpa-onnx-*.so` (4.6 MB) |

### Build settings that look odd on purpose

These were each a release-only failure before being fixed — don't "clean
them up" without reading the comments at the site:

- **R8 minification is off** ([android/app/build.gradle.kts](android/app/build.gradle.kts)) —
  R8 renames the plugin's `OverlayService` out of the manifest; overlay then
  fails only in release builds.
- **Impeller is off** ([AndroidManifest.xml](android/app/src/main/AndroidManifest.xml)) —
  its GLES backend freezes rendering on Android 16 emulators. Candidate for
  re-enabling once confirmed fine on real hardware.
- **The app declares `OverlayService` itself**, with
  `foregroundServiceType="mediaPlayback"` — the plugin ships no declaration
  and targetSdk 34+ requires a typed foreground service.
- `@pragma('vm:entry-point')` on `overlayMain` keeps AOT tree-shaking from
  deleting the overlay's entry point in release builds.

## Test

```sh
flutter test      # text pipeline + launcher widget tests
```

Device-dependent verification (WhatsApp-foreground clipboard grab, audio
ducking, OEM quirks) is checklisted in [TESTING.md](TESTING.md).

## Docs

- [project-echo-build-plan.md](project-echo-build-plan.md) — the milestone
  plan the project was built against (M0–M9, risk register, cut list)
- [TESTING.md](TESTING.md) — phone-test checklist + Firebase App
  Distribution steps
