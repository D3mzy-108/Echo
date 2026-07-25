# Project Echo — Weekend Build Plan

**Target:** installable release APK in testers' hands by Sunday evening
**Platform:** Android only (Flutter/Dart, minSdk 26, targetSdk 34+)
**Non-negotiable:** the user never leaves WhatsApp

---

## How to read this plan

Nine milestones, each with the same four-part shape:

- **Goal** — the one thing that must be true when it's done
- **Features** — what's actually being built
- **Implementation path** — concrete steps, packages, code
- **Done when** — a testable acceptance criterion
- **Bail-out** — the degraded version to ship if you overrun

The bail-out column matters more than the feature list. The failure mode for a weekend sprint isn't building the wrong thing, it's arriving at Sunday 22:00 with a half-finished thing that won't compile. Every milestone below has a defined "good enough" so there is always a working APK on disk.

**Ordering principle:** the two things most likely to burn a day (release-mode entry points, focus-gated clipboard) are proven in the first two hours, before any UI exists. Everything else is comparatively predictable work.

---

## Dependency baseline

Pin these in `pubspec.yaml` Friday night. Resolve version conflicts before Saturday, not during.

| Package | Role | Notes |
|---|---|---|
| `flutter_overlay_window` | SYSTEM_ALERT_WINDOW host, second engine, isolate ports | The whole project rests on this. Read its example app end to end. |
| `flutter_tts` | Native TTS bridge | Needs `awaitSpeakCompletion` and `setProgressHandler` (Android-only API). |
| `flutter_riverpod` | State inside the overlay isolate | |
| `permission_handler` | Notification permission, settings deep-links | |
| `audio_session` | Ducking other audio | Optional if you use the flutter_tts navigation-usage shortcut. |
| `shared_preferences` | Voice/rate persistence, last cursor | |

Manifest permissions:

```xml
<uses-permission android:name="android.permission.SYSTEM_ALERT_WINDOW"/>
<uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>
```

Also add the TTS engine query block, or `getEngines`/`getVoices` return empty on Android 11+:

```xml
<queries>
  <intent>
    <action android:name="android.intent.action.TTS_SERVICE"/>
  </intent>
</queries>
```

---

# M0 — Pre-flight (Friday night, 30–45 min)

### Goal
Zero environment surprises at 07:00 Saturday.

### Features
Nothing user-facing. This is purely about removing tooling friction from the critical path.

### Implementation path

1. `flutter create --org com.yourname echo` and run the counter app on the physical device. Emulators are unreliable for overlay windows and TTS — use real hardware from the start.
2. Add all dependencies above and run `flutter pub get`. If `flutter_overlay_window` and your Gradle/AGP version disagree, fix it now — this is a classic 90-minute detour.
3. Bump `compileSdk`/`targetSdk`, set `minSdk 26` (TTS pause needs it), enable `multiDexEnabled` if the build complains.
4. Generate a **release keystore** and wire `key.properties` into `app/build.gradle`. Do this now, not Sunday: if you distribute a debug-signed build first and a release-signed one later, testers must uninstall to update, and half of them won't.
5. Add `key.properties` and `*.jks` to `.gitignore`. `git init`, first commit.
6. Charge the device. Turn off adaptive battery for the dev app.

### Done when
`flutter build apk --release` succeeds on the untouched counter app and the resulting APK installs and launches.

### Bail-out
None. If this doesn't pass, do not start Saturday.

---

# M1 — The Spike (Sat 07:00–09:00)

### Goal
Prove, with no UI worth the name, that (a) an overlay window appears, (b) it survives a release build, and (c) clipboard text can be read from inside it.

This is the highest-risk two hours of the weekend. Everything after this is comparatively ordinary Flutter work.

### Features

**F1.1 — Permission gateway (main app)**
The main app has exactly one job: get permission, start the overlay, then get out of the way. One screen, three states: not granted / granted-not-running / running.

**F1.2 — The grey square**
A 64dp overlay window, no styling, that logs taps. This is your test harness for the rest of the day.

**F1.3 — Focus toggle + clipboard read**
Tap the square → switch window flags to focusable → read clipboard → log the result.

**F1.4 — Release build sanity check**
Confirm the overlay works in a `--release` APK, not just debug.

### Implementation path

**The entry point pragma — do this first.**

```dart
// lib/main.dart
void main() => runApp(const ProviderScope(child: EchoApp()));

@pragma("vm:entry-point")
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: EchoOverlay()));
}
```

Without `@pragma("vm:entry-point")`, AOT tree-shaking removes `overlayMain`. Debug builds work all weekend; the release build on Sunday gives you a blank window and no useful stack trace. The annotation costs one line now and saves an evening later.

**Permission flow.** Overlay permission is a *special access* grant, not a runtime permission — it opens a Settings page, so you cannot get a callback. Check state on `AppLifecycleState.resumed` instead:

```dart
Future<void> _ensurePermission() async {
  if (await FlutterOverlayWindow.isPermissionGranted()) return;
  await FlutterOverlayWindow.requestPermission(); // opens Settings
  // Re-check in didChangeAppLifecycleState → resumed
}
```

Also request `POST_NOTIFICATIONS` on Android 13+ — the plugin runs a foreground service with a persistent notification, and without the permission the service may be blocked from starting.

**Showing the overlay:**

```dart
await FlutterOverlayWindow.showOverlay(
  height: 180, width: 180,              // logical px, ghost-sized
  alignment: OverlayAlignment.centerRight,
  flag: OverlayFlag.defaultFlag,        // NOT_FOCUSABLE | NOT_TOUCH_MODAL
  enableDrag: true,
  positionGravity: PositionGravity.auto, // free edge-snap, see M7
  overlayTitle: "Echo",
  overlayContent: "Tap the bubble to read text aloud",
);
```

`OverlayFlag.defaultFlag` means touches inside the window register, touches outside pass through to WhatsApp. That is exactly the Ghost behaviour, for free.

**The focus steal.** `defaultFlag` also means no clipboard access and no keyboard. On tap:

```dart
await FlutterOverlayWindow.updateFlag(OverlayFlag.focusPointer);
final text = await _readClipboardWhenFocused();
```

`updateFlag` calls `updateViewLayout()` under the hood and returns *before* the window manager has actually granted focus. A single `Future.delayed(300ms)` guess will pass on your device and fail on a tester's cheaper one. Use a bounded retry instead:

```dart
Future<String?> _readClipboardWhenFocused({
  Duration timeout = const Duration(milliseconds: 800),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text?.isNotEmpty ?? false) return data!.text;
    await Future.delayed(const Duration(milliseconds: 50));
  }
  return null;
}
```

A read attempt without focus returns null and should be silent. **Tripwire:** if you see the "Echo pasted from your clipboard" toast fire repeatedly instead of once, the polling itself is triggering the notice — stop and go to the native shim in M2.

### Done when
On a **release** APK: copy text in WhatsApp → tap the grey square → the exact copied string appears in `logcat`, with at most one system toast.

### Bail-out
If the auto-grab is still fighting you at 09:00, ship the manual-paste path only (M2 covers why that's genuinely fine) and move on. Do not spend the morning here.

---

# M2 — The Bridge (Sat 09:00–10:30)

### Goal
Make focus acquisition deterministic, and lock in the text-input fallback.

### Features

**F2.1 — Deterministic focus signal**
Replace the polling guess with a real `onWindowFocusChanged` callback, *if* M1 showed instability.

**F2.2 — Manual paste path**
An editable multiline field pre-populated with grabbed text. Also the recovery path when the grab returns the wrong thing.

**F2.3 — Outside-tap detection**
The signal that the user has returned to WhatsApp, so the panel can collapse.

### Implementation path

**Decision point.** Two ways forward — pick based on what M1 showed you:

**Path A — bounded retry (already built).** Ship it. Cost: zero. Risk: unproven on slow devices, no outside-tap signal.

**Path B — vendor the plugin and add a focus callback.** Clone `flutter_overlay_window` into `packages/` and point `pubspec.yaml` at it:

```yaml
dependency_overrides:
  flutter_overlay_window:
    path: packages/flutter_overlay_window
```

Then, in the Kotlin class that hosts the overlay `FlutterView`, forward focus changes across a channel:

```kotlin
override fun onWindowFocusChanged(hasFocus: Boolean) {
    super.onWindowFocusChanged(hasFocus)
    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "echo/window")
        .invokeMethod("focusChanged", hasFocus)
}
```

Exact placement depends on the plugin version — find where the `WindowManager.addView` call lives and work outward from there. Budget 40 minutes; abandon to Path A if it exceeds that.

**Path B pays for itself twice.** The same callback that tells you "focus acquired, read the clipboard now" also tells you "focus lost, the user tapped back into WhatsApp, collapse to Ghost." That's the `FLAG_WATCH_OUTSIDE_TOUCH` problem solved by the same 40 lines. If you only take one native detour this weekend, take this one.

**The paste field is not a consolation prize.** Manual paste via the keyboard is an IME operation — it does not call `getPrimaryClip()`, so it produces no toast, needs no focus games, and works identically on every OEM. The auto-grab is a convenience layered on top of a path that already works. Build the field properly and the auto-grab becomes optional polish rather than a dependency.

### Done when
Ten consecutive taps produce ten correct clipboard reads with no dropped attempts, and pasting manually into the field works with the keyboard visible above the overlay.

### Bail-out
Path A plus manual paste, with the 5-second idle timer as the only collapse trigger.

---

# M3 — The Text Pipeline (Sat 10:30–12:30)

### Goal
Turn a hostile WhatsApp message into a clean list of speakable chunks. Pure Dart, no plugins, fully unit-testable.

### Features

**F3.1 — Sanitizer**
Strips or normalises the things that make TTS unbearable: URLs, emoji, repeated punctuation, stretched words, WhatsApp export timestamps, quoted-reply headers.

**F3.2 — Chunker**
Splits on sentence boundaries and hard-caps each chunk below the engine's input limit.

**F3.3 — Duration estimate**
A word count → "about 4 minutes" readout so the user can decide whether to commit before pressing play. Small feature, disproportionate UX value on a wall of text.

### Implementation path

Write this as `lib/core/text_pipeline.dart` with a matching test file. It's the one part of the app you can test without a device, so test it — you'll be grateful when a tester sends something pathological.

```dart
class TextSanitizer {
  static final _url = RegExp(r'https?://\S+|www\.\S+');
  static final _emoji = RegExp(
    r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE00}-\u{FE0F}\u{1F1E6}-\u{1F1FF}]',
    unicode: true,
  );
  // "[12/07/25, 14:32] Demilade: " — WhatsApp export/quote headers
  static final _waHeader = RegExp(
    r'^\[?\d{1,2}/\d{1,2}(/\d{2,4})?,?\s*\d{1,2}:\d{2}\s*(am|pm)?\]?\s*[^:\n]{0,40}:\s*',
    caseSensitive: false, multiLine: true,
  );
  static final _repeatPunct = RegExp(r'([!?.,])\1+');
  static final _stretched  = RegExp(r'(\w)\1{2,}');
  static final _whitespace = RegExp(r'\s+');

  static String clean(String raw) => raw
      .replaceAll(_waHeader, '')
      .replaceAll(_url, ' link ')
      .replaceAll(_emoji, ' ')
      .replaceAllMapped(_repeatPunct, (m) => m[1]!)      // "WHY!!!!!" -> "WHY!"
      .replaceAllMapped(_stretched, (m) => '${m[1]}${m[1]}') // "WHYYYYY" -> "WHYY"
      .replaceAll(_whitespace, ' ')
      .trim();
}
```

For chunking, avoid lookbehind assertions — match forward instead, which is portable across Dart versions:

```dart
class TextChunker {
  static const int maxChars = 3500; // engine limit is ~4000; leave headroom
  static final _sentence = RegExp(r'[^.!?…\n]+[.!?…]*\s*');

  static List<String> chunk(String input) {
    final out = <String>[];
    for (final m in _sentence.allMatches(input)) {
      final s = m.group(0)!.trim();
      if (s.isEmpty) continue;
      s.length <= maxChars ? out.add(s) : out.addAll(_hardSplit(s));
    }
    return out;
  }

  static List<String> _hardSplit(String s) {
    final parts = <String>[];
    var start = 0;
    while (start < s.length) {
      var end = (start + maxChars).clamp(0, s.length);
      if (end < s.length) {
        final cut = s.lastIndexOf(RegExp(r'[,;:\s]'), end);
        if (cut > start) end = cut + 1;
      }
      parts.add(s.substring(start, end).trim());
      start = end;
    }
    return parts;
  }
}
```

Duration estimate — Android TTS at a comfortable rate lands around 150 words/minute:

```dart
Duration estimate(String text) =>
    Duration(seconds: (text.split(RegExp(r'\s+')).length / 2.5).round());
```

**Test cases to write:** empty string, one word, a 12,000-character wall, a single unbroken 5,000-character URL, a message that is only emoji, and a real message pasted from your group chat.

### Done when
`flutter test` passes, and the pathological inputs above all produce non-empty chunk lists with no chunk over 3,500 characters.

### Bail-out
Ship the chunker alone and skip the sanitizer. Chunking is load-bearing; sanitizing is quality-of-life.

---

# M4 — The Speech Engine (Sat 12:30–14:30)

### Goal
A `TtsController` that speaks a chunk list start to finish, tracks position, and survives pause/resume/stop without the OEM flakiness.

### Features

**F4.1 — Sequential queue with awaited completion**
**F4.2 — Persistent cursor** — chunk index plus word offset within chunk
**F4.3 — Pause / Resume / Stop** built on your own cursor rather than the engine's pause
**F4.4 — Audio focus and ducking**
**F4.5 — Missing-voice-data recovery**

### Implementation path

**Init:**

```dart
final _tts = FlutterTts();

Future<void> init() async {
  await _tts.setLanguage("en-US");
  await _tts.setSpeechRate(0.5);   // tune by ear; Android's scale is not linear
  await _tts.awaitSpeakCompletion(true);
  await _tts.setAudioAttributesForNavigation(); // ducks music instead of talking over it
  _tts.setProgressHandler((text, start, end, word) => _wordOffset = start);
  _tts.setErrorHandler((msg) { _state = PlayState.idle; _log(msg); });
}
```

**The queue.** `awaitSpeakCompletion(true)` collapses the whole queue into a `for` loop:

```dart
Future<void> _run() async {
  _state = PlayState.playing;
  while (_index < _chunks.length && _state == PlayState.playing) {
    await _tts.speak(_chunks[_index]);
    if (_state != PlayState.playing) break; // pause/stop flipped it mid-utterance
    _index++;
    _notify();
  }
  if (_index >= _chunks.length) { _state = PlayState.idle; _index = 0; }
}

Future<void> pause()  async { _state = PlayState.paused; await _tts.stop(); }
Future<void> resume() async { if (_state == PlayState.paused) await _run(); }
Future<void> stop()   async { _state = PlayState.idle; _index = 0; await _tts.stop(); }
```

Pause is implemented as stop-and-remember. The engine's own `pause()` is inconsistent across OEM TTS implementations; your cursor is not. The cost is re-reading the current sentence from its start on resume, which sounds natural anyway.

**Known sharp edge:** on some `flutter_tts` versions, calling `stop()` while a `speak()` future is pending leaves that future unresolved and `_run()` hangs. Guard it:

```dart
await _tts.speak(chunk).timeout(
  estimate(chunk) * 2 + const Duration(seconds: 5),
  onTimeout: () {},
);
```

Also wire `setCancelHandler` to complete cleanly.

**Missing voice data** is common on fresh budget devices — `speak()` silently no-ops. Detect and offer the fix:

```dart
final langs = await _tts.getLanguages;
if (!langs.contains("en-US")) {
  // Surface a button that fires Intent ACTION_INSTALL_TTS_DATA via MethodChannel
}
```

### Done when
A 6,000-character message reads to completion; pause mid-sentence, wait 30 seconds, resume, and it continues from the correct sentence; music playing in the background ducks rather than being drowned out.

### Bail-out
Play and Stop only. Pause is the feature most likely to expose engine quirks, and a 90-second message rarely needs it.

---

# M5 — Overlay UI & State Machine (Sat 14:30–17:30)

### Goal
The three states, wired to real logic, looking deliberate rather than debug-grade.

### Design tokens

The overlay sits on top of *someone else's* UI, which means it has to read as a system surface rather than a competing app. Soft, quiet, unmistakably not-WhatsApp.

| Token | Value | Applied to |
|---|---|---|
| Surface | `#FFFFFF` | Panel background |
| Canvas | `#F8FAFC` (slate-50) | Text field fill, inset areas |
| Primary text | `#1E293B` (slate-800) | Body, never pure black |
| Secondary text | `#64748B` (slate-500) | Counts, hints, duration |
| Accent | `#94A3B8` → muted indigo `#818CF8` | Play button, progress |
| Panel radius | `28` | Outer container |
| Nested radius | `16` | Text field, buttons inside panel |
| Ghost radius | `999` (circle) | The bubble |
| Elevation | `BoxShadow(blurRadius: 30, spreadRadius: -8, color: Color(0x0A64748B), offset: Offset(0, 8))` | Panel only |
| Padding | `24` outer, `16` between elements | Everything |

No dividers, no borders. Whitespace separates elements. The shadow is tinted slate rather than black so it sits on any wallpaper without looking like a cut-out.

### Features

**F5.1 — State 1: The Ghost**
64dp circle, 40% opacity after 5s idle, edge-snapped, drag-to-move. Touches outside pass through.

**F5.2 — State 2: The Intercept**
Expands to ~320×420. Contains: a multiline `TextField` pre-filled with the grabbed clipboard text, a character count and duration estimate, a "Clear" text button, and a pill-shaped "Read aloud" primary action.

**F5.3 — State 3: The Dashboard**
Collapses to a ~280×72 horizontal bar. Sentence progress ("4 of 17"), a thin progress line, and three controls: Pause, Resume, Stop. Window returns to `defaultFlag` so WhatsApp is usable underneath.

### Implementation path

**State enum drives both the widget tree and the window flags** — keep them in one place or they will drift:

```dart
enum EchoState { ghost, intercept, dashboard }

Future<void> _transition(EchoState next) async {
  switch (next) {
    case EchoState.ghost:
      await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
      await FlutterOverlayWindow.resizeOverlay(180, 180, true);
    case EchoState.intercept:
      await FlutterOverlayWindow.resizeOverlay(1000, 1300, false); // resize first
      await FlutterOverlayWindow.updateFlag(OverlayFlag.focusPointer);
    case EchoState.dashboard:
      await FlutterOverlayWindow.updateFlag(OverlayFlag.defaultFlag);
      await FlutterOverlayWindow.resizeOverlay(900, 260, false);
  }
  ref.read(echoStateProvider.notifier).state = next;
}
```

**Order of operations matters.** Expanding: resize the *window* first, then animate the contents in — otherwise the growing widget is clipped by the still-small window. Collapsing: animate contents out, then shrink the window. Getting this backwards produces a flicker you'll spend an hour chasing.

**Keep the window tight to the content.** A large transparent window swallows taps in its empty regions even at zero opacity, so WhatsApp stops responding around your invisible bubble. Size the window to what's actually drawn.

**Riverpod lives entirely in the overlay isolate.** The overlay runs a separate Flutter engine with its own memory; providers in the main app are invisible to it. Since the main app is just a launcher, this is fine — but don't try to read a provider across the boundary. If you later need to (settings sync), use `FlutterOverlayWindow.shareData()` / `overlayListener`.

**Idle timer:**

```dart
Timer? _idle;
void _touch() {
  _idle?.cancel();
  _idle = Timer(const Duration(seconds: 5), () => _transition(EchoState.ghost));
}
```

Call `_touch()` on every interaction. If you took Path B in M2, also collapse on focus-lost, which feels dramatically more responsive than waiting out the timer.

### Done when
Full loop with no `logcat` errors: copy in WhatsApp → tap ghost → text appears in the field → tap Read aloud → panel collapses to the bar → WhatsApp scrolls normally while audio plays → Stop returns to ghost.

### Bail-out
Skip the Dashboard bar; make the ghost bubble itself a stop button while playing. One state less to debug.

---

# M6 — First Full Build (Sat 17:30–18:00)

### Goal
A release APK on the device that does the whole job. Then pasta.

### Implementation path

1. `flutter build apk --release`
2. Install over the debug build (same keystore from M0, so it upgrades cleanly)
3. Reboot the phone. Confirm the overlay permission survived and the app relaunches cleanly.
4. Run the loop three times: a short message, a 5,000-character message, and one containing a URL and emoji.
5. Commit and tag `v0.1.0`.

### Done when
The tagged APK exists and works after a reboot. This is now your fallback deliverable — everything on Sunday is additive.

---

# M7 — Feel & Polish (Sunday morning)

### Goal
Make it feel native rather than bolted on.

### Features

**F7.1 — Edge snap.** Mostly free: `positionGravity: PositionGravity.auto` with `enableDrag: true` already snaps the window to the nearest edge on release. Don't rebuild it in Dart.

**F7.2 — Ghost fade.** `AnimatedOpacity` inside the small window, 40% at rest, 100% on touch, 200ms `Curves.easeOut`. Purely widget-side, no window calls.

**F7.3 — Half-peek.** For the "half off-screen" look, `moveOverlay(OverlayPosition(x, y))` with x set past the screen edge — animate the *window*, not a widget inside an oversized one.

**F7.4 — Expand/collapse motion.** `AnimatedSize` + `FadeTransition` on the panel contents, sequenced against the window resize as described in M5. 220ms in, 180ms out.

**F7.5 — Progress line.** A 2px `LinearProgressIndicator` driven by `_index / _chunks.length`, in the accent colour at low opacity. Reads as ambient rather than as a loading bar.

### Done when
Someone watching over your shoulder can't immediately tell it's a third-party overlay.

### Bail-out
Cut everything except F7.1 and F7.2. Snap and fade are 80% of the perceived quality for 10% of the work.

---

# M8 — Hardening (Sunday afternoon)

### Goal
Survive contact with other people's phones.

### Features

**F8.1 — Empty and error states.** Empty clipboard: "Nothing copied yet. Copy a message, then tap Echo." Not an apology, not a dialog — just the field's placeholder telling you what to do next. TTS unavailable: a single line plus an "Install voice data" button.

**F8.2 — Long-text guard.** Above ~8,000 characters, show the duration estimate prominently before playing. Nobody wants to discover they've committed to eleven minutes.

**F8.3 — Persistence.** Save speech rate and last cursor to `shared_preferences` so a crash mid-message can resume.

**F8.4 — OEM survival.** Test on a second device if you can borrow one.

**F8.5 — Onboarding screen.** The main app's permission screen becomes the tester onboarding: what to grant, why, and how to find the toggles.

### The OEM problem (read this before distributing)

Heavily customised Android skins — Xiaomi's MIUI/HyperOS, Transsion's HiOS and XOS (Tecno, Infinix, itel), Oppo's ColorOS, Vivo's Funtouch — gate overlays behind **a second permission** that the standard `SYSTEM_ALERT_WINDOW` grant does not cover. It's usually labelled something like "Display pop-up windows while running in background" and lives in the per-app permission list rather than the standard overlay settings page. Without it, your overlay silently never appears and the tester concludes your app is broken.

These skins also kill background services aggressively, so the foreground service may still be culled unless the app is locked in recents or exempted from battery optimisation.

Mitigation: in the onboarding screen, detect `Build.MANUFACTURER` and show device-specific instructions with a deep-link to the right settings page. Add a "the bubble isn't showing?" troubleshooting entry. This will save you more support messages than any other single feature.

### Done when
A clean install on a device that has never seen the app reaches a working overlay using only on-screen instructions, with no help from you.

---

# M9 — Distribution (Sunday evening)

### Goal
The APK is on other people's phones before you travel.

### Implementation path

1. `flutter build apk --release` — signed with the M0 keystore. Consider `--split-per-abi` to cut download size (`arm64-v8a` covers essentially all modern devices).
2. Firebase project → App Distribution → upload the APK → create a "Group chat victims" tester group.
3. Write release notes in the same voice as the pitch. This is the payoff of the long message; don't waste it on "Initial release."
4. Testers install the **Firebase App Tester** app, accept the invite, then install Echo. Note that App Distribution reduces the unknown-source friction but does *not* pre-grant overlay permission — that still needs the Settings visit, which is what F8.5 is for.
5. Ask for exactly one thing back: the device model, and whether the bubble appeared. Open-ended "let me know what you think" gets you nothing actionable.
6. Tag `v1.0.0`, push, close the laptop.

### Done when
Three people other than you have it running.

---

## Risk register

| Risk | Likelihood | Impact | Mitigation | Detect by |
|---|---|---|---|---|
| Blank overlay in release build | High if pragma forgotten | Kills Sunday | `@pragma("vm:entry-point")` | M1 release check |
| Clipboard returns null | High | Core feature | Bounded retry → native focus callback | M1 spike |
| Toast spam on repeated reads | Medium | UX credibility | Native focus callback (Path B) | M1 tripwire |
| Overlay invisible on Transsion/Xiaomi | **High for your testers** | Beta fails silently | OEM instructions in onboarding | M8, second device |
| TTS `speak()` future never resolves | Medium | Playback hangs | `.timeout()` guard + cancel handler | M4 |
| Voice data missing on fresh device | Medium | Silent failure | `getLanguages` check + install intent | M4 |
| Transparent window eats taps | Medium | WhatsApp feels broken | Size window to content | M5 |
| Gradle/AGP conflicts | Medium | 90 min | Resolve Friday | M0 |
| Foreground service killed | Low–Medium | Playback stops | Battery exemption prompt | M8 |

## Cut list, in order

If you're behind, cut from the top:

1. Half-peek off-screen animation (F7.3)
2. Pause/Resume — keep Play/Stop (F4.3)
3. Dashboard bar — bubble doubles as stop (F5.3)
4. Sanitizer — keep chunking (F3.1)
5. Auto clipboard grab — keep manual paste (F1.3)

Cutting all five still leaves a working app: bubble → paste → hear it. That's the entire value proposition. Everything above the line is refinement.

## Explicitly out of scope

- MediaSession, lock-screen controls, headphone buttons
- **AccessibilityService auto-read** — reads WhatsApp text directly, no copy step at all. This is the real v2 and it's the version people would actually keep installed. It's also a multi-week project with a Play Store policy review attached, so it does not belong in a weekend.
- Voice/engine picker, per-contact settings, history, iOS
