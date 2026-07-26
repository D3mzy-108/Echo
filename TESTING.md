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

## B2. Getting it installed (hit on the first real phone)

Sideloaded, self-signed APKs trip two separate walls. Both are expected;
both are tester-facing.

- [ ] **Play Protect** blocks install/launch → Play Store → profile →
      Play Protect → find Echo → More details → **Install anyway**. If it
      still refuses, temporarily disable "Scan apps with Play Protect",
      install, re-enable. Nigeria is inside Google's enhanced
      fraud-protection programme, so this is more aggressive here than on
      a US/EU phone.
- [ ] **"Display over other apps" greyed out** = Android 13+ Restricted
      Settings, applied because the APK came from a file manager /
      messaging app. Fix: Settings → Apps → Echo → **⋮ (top-right) →
      Allow restricted settings** → confirm with PIN. On some skins the
      menu item only appears after you tap the greyed toggle once.
- [ ] Confirm the above is unnecessary via `adb install` (shell is a
      trusted installer) and via Firebase App Distribution — if App
      Distribution still trips Restricted Settings, the onboarding screen
      needs this text too.

## B3. Voices

Device voices (both flavours):

- [ ] Voice page lists your phone's voices grouped by locale. Preview each
      and pick the best — the default Android picks is often not it.
- [ ] Try the voices badged **"needs internet"**: those are Google's neural
      network voices, free and much more natural than the local ones. If
      one of these is good enough, the HD build may be unnecessary.
- [ ] Selection survives an app restart, and the overlay actually uses it
      (`adb logcat | grep "ECHO voice="` prints the chosen voice).
- [ ] Speed slider changes playback rate.

Neural voices (**HD build only** — `--flavor hd --dart-define=ECHO_HD=true`):

- [ ] Tap a voice → ~64MB download with a live progress bar → "Unpacking"
      → becomes selected and previews automatically.
      *Verified on the emulator against a local model server (the emulator
      had no internet of its own): download, native extraction, sherpa
      load, synthesis and playback all ran, in both the launcher and the
      overlay engine. Not yet verified against the real GitHub URL over a
      real mobile connection.*
- [ ] Watch memory during unpacking. It streams natively rather than
      buffering, but this is the step most likely to fail on a 2GB phone.
- [ ] **Measure the speed.** On the x86 emulator with a debug build,
      synthesis ran at roughly 0.6× real time — each sentence took longer
      to generate than to speak, so pipelining could not fully hide it and
      there were gaps between sentences. A release build on real arm64
      hardware should be substantially faster, but if your phone is also
      slower than real time, the neural voice is not usable for long
      messages and the device voices are the better choice.
- [ ] First-sentence delay: the model takes a moment to load on the first
      read after the overlay starts (~3.5s on the emulator). Subsequent
      reads reuse the loaded model.
- [ ] Compare it against the best device voice on the same message. Is the
      quality difference worth 64MB and the battery to you?
- [ ] Time the gap before the first sentence, and listen for gaps *between*
      sentences — synthesis is pipelined against playback, so mid-message
      gaps mean the phone can't generate faster than it speaks.
- [ ] Pause / resume / stop behave the same as with a device voice.
- [ ] Music ducks while a neural voice reads (separate code path from the
      system engine's ducking).
- [ ] Turn off wifi and mobile data → a neural voice still works; a
      "needs internet" device voice does not.
- [ ] Delete a voice (trash icon) → falls back to a device voice, and the
      storage is actually reclaimed.
- [ ] Kill the app mid-download → no half-installed voice is left claiming
      to be usable.

## C. Overlay behaviour under real use

### C1. Panel placement and dismissal (reworked — verify on device)

- [ ] Drag the bubble hard against the **top** edge, tap it: panel is
      centered and fully on-screen (was overflowing off the top).
- [ ] Same against the **bottom** edge, and both side edges.
- [ ] **Swipe the panel** in any direction → it fades out and the bubble
      returns, dimmed, to where it was parked.
- [ ] Short swipe (under ~96px) → panel springs back, nothing dismissed.
- [ ] **Tap outside the panel** (anywhere on the dimmed area) → dismisses.
- [ ] **Back gesture/button** while the panel is open → dismisses, and
      does NOT close WhatsApp underneath.
- [ ] Tap the field → keyboard opens → panel rides above it, Read aloud
      still reachable.
- [ ] While the panel is open the whole screen is modal (WhatsApp doesn't
      receive taps). Confirm that feels right rather than alarming — this
      is the one deliberate trade of the fullscreen-window approach.
- [ ] After playback starts, the dashboard bar appears near where the
      bubble was, fully on-screen, and WhatsApp scrolls underneath again.
- [ ] **Dismiss then immediately re-tap**, several times fast, from a few
      different bubble positions. The panel must land centred every time.
      (This was a race: transitions now run through a queue. 18 cycles at
      50–250ms gaps pass on the emulator — confirm on hardware, which is
      slower and may widen the window.)
- [ ] Double-tap the bubble, and tap it while the panel is already fading
      out — neither should leave a stranded or mis-sized window.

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
