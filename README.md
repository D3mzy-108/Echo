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

```sh
flutter run          # picks the connected device
```

Then in the app: grant the overlay permission → **Start Echo** → copy some
text (the launcher has a *Copy sample text* dev button) → tap the bubble.

On an emulator you can skip the Settings round-trip:

```sh
adb shell appops set com.demilade.echo SYSTEM_ALERT_WINDOW allow
adb shell pm grant com.demilade.echo android.permission.POST_NOTIFICATIONS
```

## Build

```sh
# Fat APK (all ABIs, ~48 MB) — sideloading and Firebase App Distribution
flutter build apk --release

# Per-ABI APKs — ship app-arm64-v8a-release.apk, roughly half the size
flutter build apk --release --split-per-abi

# App bundle — only needed for Play Store uploads
flutter build appbundle --release
```

Outputs land in `build/app/outputs/flutter-apk/` (APKs) and
`build/app/outputs/bundle/release/` (AAB). Install with
`adb install -r build/app/outputs/flutter-apk/app-release.apk`.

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
