# echo_neural_tts

On-device neural text-to-speech for Flutter. Downloadable Piper voices run
through sherpa-onnx, with playback that completes only once the audio has
genuinely finished — so you can synthesise the next sentence while the current
one is still being spoken.

Extracted from [Echo](../../), which reads WhatsApp messages aloud.

## Status

| Platform | State |
|---|---|
| Android | In production in Echo |
| iOS | **Written but never compiled** — see below |

The iOS implementation was written on a Windows machine, where `flutter build
ios` cannot run. Nothing in `ios/` has been through a compiler. The CI
workflow at [`.github/workflows/echo_neural_tts.yml`](../../.github/workflows/echo_neural_tts.yml)
builds it on a macOS runner and drives the full install → speak → remove cycle
on a simulator; **until that has run green, treat iOS as unproven.** The most
likely first failure is `<bzlib.h>` not resolving in the iOS SDK, which would
mean vendoring a bzip2 decoder instead of linking the system one.

## The two layers

```
store   voice.dart · catalogue.dart · store.dart · platform.dart   no sherpa
engine  engine.dart                                                imports sherpa
```

The store half — catalogue, download, extraction, verification, removal —
never imports `sherpa_onnx`. A test asserts this by parsing import directives,
so the store could be split into its own package later without breaking anyone
depending on this one.

That matters because the engine is expensive: **~25 MB of native library per
ABI**, loaded eagerly by Android. Depending on `engine.dart` is what makes an
app pay for it.

## Install

### 1. Depend on it

Not published to pub.dev. Depend on it from git, pinned to a tag:

```yaml
dependencies:
  echo_neural_tts:
    git:
      url: https://github.com/D3mzy-108/Echo.git
      path: packages/echo_neural_tts
      ref: echo_neural_tts-v0.1.0
```

Or by path, for a checkout sitting beside your app:

```yaml
dependencies:
  echo_neural_tts:
    path: ../Echo/packages/echo_neural_tts
```

Two things worth knowing about the git form. This package lives *inside* the
Echo app repo, so pub clones that whole repo to get one directory — it works,
but the package's versioning is tied to Echo's. And if the repo is private,
pub needs credentials: use the `git@github.com:D3mzy-108/Echo.git` form with
an SSH key already loaded, because pub cannot answer a password prompt.

Pin `ref` to a tag, not a branch — and **not to `v0.1.0`**. That tag exists,
but it is *Echo's*, cut long before this package did, so pinning to it
resolves to a commit with no `packages/echo_neural_tts` in it at all. Because
the package shares a repo with the app, its tags need their own prefix:
`echo_neural_tts-v0.1.0`.

No such tag exists yet. Until one is cut, `ref: extract-echo-neural-tts`
points at the branch this was built on.

### 2. Android

Two edits in `android/app/build.gradle.kts`:

```kotlin
android {
    // jni, pulled in transitively by path_provider, requires this.
    ndkVersion = "28.2.13676358"

    defaultConfig {
        minSdk = 26
    }
}
```

`minSdk` 26 is what Echo ships and therefore all this has been run against.
The technical floor is lower — `AudioTrack.Builder` is API 23 and no
dependency asks for more than 21 — so if you need 23, lowering it in the
package's own `android/build.gradle` will probably just work. It has not been
tried.

Nothing else. Specifically **no `MainActivity` edit**: the plugin registers
its own channel and attaches to every Flutter engine in the process, including
service-hosted ones. `INTERNET` merges in from the package's manifest.

### 3. iOS

Set the platform floor in `ios/Podfile`:

```ruby
platform :ios, '13.0'
```

Then `cd ios && pod install`. No `AppDelegate` edit. `libbz2` is linked by the
podspec; nothing is vendored.

**iOS has never been compiled — see [Status](#status) before relying on this.**

### 4. Budget for the size

Depending on this package adds **25.3 MB of native library per ABI**, loaded
eagerly by Android whether or not the user ever enables a neural voice. Echo's
release APK measures 46.9 MB for `arm64-v8a`, so the runtime is over half of
it. If you need a build without that, see [Slim builds](#slim-builds).

Voices themselves are a further ~64 MB download and ~78 MB on disk *each*, at
runtime, into app-private storage.

## Use

```dart
final store = NeuralVoiceStore(catalogue: kPiperEnglishVoices);
final tts = NeuralTts();

await store.install(voice, onProgress: (p) => print(p.stage));

final paths = await store.pathsFor(voice);   // null unless all three files exist
if (paths != null && await tts.load(paths)) {
  final pcm = tts.synthesize('Hello there.');
  if (pcm != null) await tts.play(pcm);      // completes when the audio ends
}
```

### The catalogue is yours

`NeuralVoiceStore` takes the voice list, so adding a voice never means
releasing this package. `kPiperEnglishVoices` is a convenience, not a
requirement:

```dart
NeuralVoiceStore(
  catalogue: [
    NeuralVoice(
      id: 'vits-piper-en_US-amy-medium',
      name: 'Amy',
      accent: 'American English',
      downloadBytes: 67200000,
    ),
  ],
  baseUrl: 'https://your-mirror.example',   // defaults to sherpa's releases
);
```

Archives are read as `$baseUrl/<id>.tar.bz2`, and must expand to a directory
named after the id containing `<id minus "vits-piper-">.onnx`, `tokens.txt`,
and `espeak-ng-data/`. All three must be present or the voice does not count
as installed — a download that died mid-extraction must never look usable.

### Storage root

Defaults to `path_provider`'s application-support directory. Override it when
that will not work:

```dart
NeuralVoiceStore(
  catalogue: kPiperEnglishVoices,
  rootResolver: EchoNative.filesDir,   // path_provider is dead in a
  subdirectory: 'voices',              // service-hosted engine
);
```

Echo needs this because its overlay runs in a second, service-hosted Flutter
engine where channel-based plugins like `path_provider` have no handler.

### Audio session

`play()` takes the audio session by default, which is right for a one-off
preview. Pass `manageAudioSession: false` when your app already holds a
playback session and its own audio focus — otherwise both fight over it on
every sentence:

```dart
await tts.play(pcm, manageAudioSession: false);
```

## Slim builds

If your app wants a variant without neural voices, the 25 MB has to be
excluded at packaging time — Android loads native libraries eagerly, so it
cannot be made conditional at runtime. Add a product flavour and exclude the
libraries from the slim one:

```kotlin
// android/app/build.gradle.kts
flavorDimensions += "tier"
productFlavors {
    create("standard") { dimension = "tier" }
    create("hd") { dimension = "tier" }
}

androidComponents {
    onVariants(selector().withFlavor("tier" to "standard")) { variant ->
        variant.packaging.jniLibs.excludes.add("**/libonnxruntime.so")
        variant.packaging.jniLibs.excludes.add("**/libsherpa-onnx-c-api.so")
        variant.packaging.jniLibs.excludes.add("**/libsherpa-onnx-cxx-api.so")
    }
}
```

Then guard every call into the engine with `NeuralTts.isAvailable`, which
returns false when the libraries are absent rather than crashing. The store
half keeps working either way.

Echo itself no longer does this — it ships one build with neural voices
included — but the mechanism is recorded here because it was expensive to
work out.

## Example

[`example/`](example) lists the bundled catalogue, installs with progress,
speaks and removes. It is also the vehicle CI uses to verify iOS.

## Licence

Unset — `ios/echo_neural_tts.podspec` declares `Proprietary` as a placeholder.
Pick one before sharing this outside your own projects.
