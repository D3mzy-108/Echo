# Echo — Phone Test Checklist

Everything below is what the **emulator could not prove**. The full loop
(grab → intercept → TTS → pause/resume/stop → collapse), release signing,
reboot survival, and the text pipeline are already verified on an API 36
emulator with the release APK. The phone answers the questions an emulator
can't: real WhatsApp focus rules, real speakers, real OEM skins.

Install: `flutter build apk --release` → `adb install -r
build/app/outputs/flutter-apk/app-release.apk` (or send the APK by any
channel and sideload).

## A. The one test that matters most (do this first)

- [ ] **WhatsApp-foreground grab.** Open WhatsApp, long-press a message →
      Copy, tap the bubble. The intercept must show the copied text.
      *Why unproven: on the emulator the grab ran with Echo's own activity
      foregrounded, so Android's clipboard focus check was friendly. With
      WhatsApp in front, the overlay's focus-flip has to do the work.
      This is Path A (bounded retry); if it drops reads, M2 Path B
      (vendored focus callback) is the known fix.*
- [ ] **Toast count.** Exactly one "Echo pasted from your clipboard"
      notice per grab. If it fires repeatedly, stop and revisit — that's
      the plan's tripwire.
- [ ] **Ten grabs in a row.** All ten should land. Count any misses.

## B. Audio (emulator had no ears)

- [ ] Voice sounds acceptable at rate 0.5; sanity-check a long message.
- [ ] Play music (Spotify/YouTube), then Read aloud → music should
      **duck**, not fight. Stop → music recovers.
- [ ] Pause mid-sentence, wait 30s, resume → continues from the start of
      the same sentence (by design).
- [ ] A ~5,000-character message reads to completion with the counter
      advancing ("n of m").
- [ ] Phone call arrives mid-read → TTS should stop or duck; app should
      not crash (error handler resets state).

## C. Overlay behaviour under real use

- [ ] Bubble drag + edge snap feels right; window never blocks WhatsApp
      taps around it.
- [ ] While the dashboard plays, WhatsApp scrolls normally underneath.
- [ ] Keyboard: tap the intercept text field → keyboard appears and manual
      paste works (this is the IME path — no toast, no focus games).
- [ ] Intercept auto-collapses to ghost after 45s idle; tapping Read aloud
      just before collapse doesn't wedge anything.
- [ ] **Watch-item:** in one emulator run, the overlay service stopped by
      itself right after an idle-collapse raced a tap
      (`am_foreground_service_stop … STOP_SERVICE` with no caller in our
      code). Never reproduced since. If the bubble ever vanishes on its
      own, grab `adb logcat -b events | grep am_foreground` and note what
      you were doing.
- [ ] Impeller: currently disabled for the emulator's sake. On the phone,
      optionally test a build with the `EnableImpeller` meta-data removed;
      if it's fine, we can re-enable for devices later. Not a blocker.

## D. OEM reality (the #1 tester-facing risk)

On each physical device model you can get:

- [ ] Fresh install → onboarding → both permissions → bubble appears
      **using only the on-screen instructions** (that's M8's "done when").
- [ ] Xiaomi/Redmi/Poco, Tecno/Infinix/itel especially: check the extra
      "display pop-up windows in background" toggle is actually needed and
      that our troubleshooting text names the right menu.
- [ ] Leave Echo running 30+ min with screen off, then copy → tap. Did the
      OEM kill the service? If yes, "Battery settings" button + exemption
      should fix it — verify.
- [ ] Reboot phone → permission retained, app relaunches, Start works
      (bubble does NOT auto-start after reboot; that's expected).

## E. Edge cases

- [ ] Copy an image in WhatsApp (no text) → tap bubble → placeholder
      "Nothing copied yet…" appears, no crash.
- [ ] Message that is only emoji → Read aloud shows the empty-state
      placeholder rather than playing silence.
- [ ] >8,000-character message → duration estimate becomes the prominent
      line before playing.
- [ ] Kill the app mid-read (swipe from recents), restart, copy the SAME
      message, Read aloud → resumes from the saved sentence (crash-resume
      cursor).
- [ ] TTS voice data: on a fresh/budget device without English voices, the
      dashboard should show "Install voices" instead of playing silence.

## F. M9 — Distribution (when A–D look good)

1. `flutter build apk --release --split-per-abi` → ship the
   `app-arm64-v8a-release.apk` (~half the size; covers modern phones).
2. Firebase console → new project → App Distribution → upload APK →
   tester group. Testers install the Firebase App Tester app, accept the
   invite, install Echo. App Distribution does NOT pre-grant the overlay
   permission — the onboarding screen carries that.
3. Release notes in the pitch's voice, not "Initial release".
4. Ask testers for exactly two things: **device model** and **did the
   bubble appear**.
5. Tag `v1.0.0` after the first three external installs.

⚠️ Before first distribution: confirm the applicationId
(`com.demilade.echo`) — unchangeable after testers install. And back up
`android/app/echo-release.jks` + `android/key.properties` somewhere
private; losing them breaks every future update.
