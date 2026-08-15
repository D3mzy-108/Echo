# Release notes — 1.2.0 (versionCode 4)

Covers everything after versionCode 3 (`ac3f97e`). The voice picker, the
launcher icon and the rename shipped in 3 and are deliberately not
repeated here. Neural voices are not mentioned at all — they exist only in
the `hd` flavour, which is not what goes to Play.

---

## Play Console "What's new" (paste this)

Play allows 500 characters per language. This is ~400.

```
Listen with your phone in your pocket — long messages now keep playing when the screen turns off.

Pause, resume or stop from the lock screen, the notification, or your headphone button. Calls now pause the reading instead of being talked over.

A caption beside the bubble shows the sentence being read. Tap it to open the full message and jump to any line.

Pasted formatted text reads as clean prose.
```

---

## Shorter variant, if you want it tighter

```
Long messages now keep playing with the screen off, so you can pocket your phone and keep listening.

Control it from the lock screen, the notification or your headphone button. A caption beside the bubble shows the current sentence — tap it to see the whole message and jump to any line.

Formatted text now reads as clean prose.
```

---

## For the tester group (email / chat, no length limit)

> **Echo 1.2.0 is up.**
>
> The big one: long messages keep playing when the screen goes off. You can
> start a read, put the phone in your pocket and keep walking. Pause,
> resume or stop from the lock screen, the notification, or the button on
> your headphones — you never have to take it out.
>
> The bar that used to sit across your screen while reading is gone. The
> bubble comes back instead, with a small caption beside it showing the
> sentence being read. Tap the bubble to open the full message, follow
> along line by line, and tap any line to jump back to it if you missed
> something.
>
> Text copied from an AI assistant now reads properly — no more hearing
> "asterisk asterisk important asterisk asterisk".
>
> **What I need from you:** whether playback survives a real walk with the
> screen off for a few minutes, and your phone model if it does not. Some
> manufacturers kill background apps aggressively; if it stops, check the
> "bubble isn't showing?" section in the app for the battery setting.

---

## Notes to self

- The app deliberately avoids naming another messaging app in store text
  and artwork; using someone else's trademark in a listing invites a
  takedown regardless of intent.
- Ship the `standard` app bundle:
  `flutter build appbundle --release --flavor standard`
- Push to Internal testing first — no review, live in minutes — and
  confirm the target-API warning clears before promoting.
