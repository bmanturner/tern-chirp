![Chirp, a plugin for Tern: a tiny robot voice that tells you when your coding agent needs you. Signed Nicholas DiMoro.](.github/assets/banner.jpg)

# Chirp

[![Test](https://github.com/Noctivoro/tern-chirp/actions/workflows/test.yml/badge.svg)](https://github.com/Noctivoro/tern-chirp/actions/workflows/test.yml)

Chirp gives [Tern](https://stencil.so/tern) a small droid voice. When an agent finishes its turn or stops to wait for you, Chirp sings a short, soft phrase made from the agent's own words, like an astromech droid: one beep, swoop or burble per word. The phrase says what happened in the mood's intonation, then, if the agent wants something, asks for it with a rise at the end. A question rises, a win arcs up with a sparkle, and trouble droops.

[Jev](https://typesafe.ai) decides how each turn feels. It reads the end of the agent's last message and answers seven typed questions: mood, voice, pitch, pace, energy, what the agent wants from you, and which sound effect (a whistle, a gasp, a giggle) fits. It returns probabilities, not prose. Chirp turns those numbers into sound with a small synthesizer written in Luau, so the same message always sounds the same and two different messages rarely do.

The idea comes from Yohei Nakajima's [Beep Jev](https://beepjev.replit.app/), which gave Jev sound and colour parameters to choose from instead of words.

![Spectrograms of ten Chirp sounds: one per mood, then two-part sounds that report what happened and ask for something](.github/assets/sounds.jpg)

Listen to the samples in [`samples/`](samples). Each lasts between half a second and a second and a half. The same ten turns in babble mode are in [`samples/babble/`](samples/babble).

Tested with Tern 0.6.1 on macOS. MIT licensed.

## Install

```sh
tern plugin install github.com/bmanturner/tern-chirp
```

`tern plugin list` should show `chirp … ready`. Chirp runs in the window half of the plugin. If your window was open before you installed it, run the palette's **Reload plugins** once.

### The judge

Chirp asks omp's `judge` model role through `omp auth-gateway stdio`, on omp's own credentials and role settings. It needs `omp` on Tern's PATH and no key of its own.

When omp or the judge is unavailable, Chirp still speaks, using a local reading. It sounds curious when the agent is waiting for you or its message ends in `?`, and calm otherwise.

## What you hear

| Jev's answer | What it changes |
| --- | --- |
| Mood: curious, eager, proud, excited, calm, worried or sheepish | The intonation of the report. Curious rises, eager lifts quickly, proud arcs, excited leaps, calm settles, worried droops, and sheepish goes up and then slides away. A second mood at 25% or more bends the end of the phrase toward its own shape. |
| Voice: chirp, blip, bubble, robot, chatter or whisper | The timbre (see the two modes below). A runner-up voice above 20% sings the request. |
| Pitch, 0–4 | The base note, from about 700 to 1,570 Hz (230 to 580 Hz in babble mode) |
| Pace, 0–4 | How long each word lasts |
| Energy, 0–4 | How far each word strays from the line, vibrato speed and how much echo |
| Request: none, answer, approval or help | Whether a second part asks for something, sung from the message's last question. Every request ends high: an answer rises, approval lifts, and help dips before it pleads. |
| Gesture: none, whistle, giggle, hum, gasp, stutter or scream | A sound effect at 30% or more. A gasp, stutter or scream opens the phrase; the rest comment after the report. |

The report is the message's first statement and the request its last question. The longest word is stressed, and the report sings at most five words, spread across the sentence. Jev's confidence in the mood controls the vibrato, so an unsure reading makes the voice wobble.

Chirp is meant to nudge you, not startle you. Each sound peaks at half of full scale, fades in over at least 12 ms except for short clicks, and plays at 20% volume by default.

### Astromech mode (default)

Each word becomes a pure tone between about 700 Hz and 4.8 kHz:

- Words starting with a hard consonant (p, t, k, b, d, g) beep, twice for a long word.
- Words starting with s, f, h, sh or ch burble: quick random pitch jumps.
- Words starting with m, n, l, r or w swoop, and words starting with a vowel whoop up or down.
- Words of seven letters or more warble fast. The last word slides the way the phrase ends, so a request still ends high.

Jev's voice picks the droid's tone: chirp whistles up, blip is a triangle, bubble bloops down, robot is gritty FM, chatter burbles every word, and whisper is soft and slow. The gestures become droid versions: a wolf whistle, a burble, a low warbling hum, a fast upward sweep, three quick beeps, and the long falling scream. A 9 kHz low-pass keeps the whistles bright.

### Babble mode

**Chirp: Switch between astromech and babble mode** makes Chirp babble instead. Each word becomes one beep: its first and last vowels set the tone colour, and its first consonant a click, a hiss or a scoop. Jev's voice picks the timbre: an FM tweet, a square beep with vowels, a sine bloop, a ring-modulated buzz with vowels, a warbling triangle, or breathy noise. Babble mode uses a 4.5 kHz low-pass.

## When it speaks

- When an agent goes from working to idle (turn done), or to waiting for input.
- Not for turns under 12 seconds in the pane you have focused, because you were watching. A turn that was already running when Chirp loaded or reloaded always counts as long.
- Once per turn, even with several Tern windows open.

Tern has no event for agent state changes, so Chirp reads the agent list from Tern's memory every 700 ms. It plays sound with `afplay` on macOS and `paplay` on Linux.

## Commands

All of these are in the palette.

| Command | What it does |
| --- | --- |
| **Chirp: Mute or unmute the voice** | Turns Chirp off and on |
| **Chirp: Say the focused agent's last turn** | Sends the focused agent's last message through Jev and plays it, or a sample sentence when no agent has focus |
| **Chirp: Replay the last chirp** | Plays the last sound again |
| **Chirp: What did that chirp mean?** | Shows Jev's reading: mood, voice, gesture, what the agent wants, pitch, pace, energy, confidence and source |
| **Chirp: Switch between astromech and babble mode** | Changes how Chirp sings and plays the last sound in the new mode |
| **Chirp: Louder** / **Chirp: Softer** | Changes the volume in 15% steps and plays the last sound at the new level |

## Privacy

Each spoken turn sends up to about 900 characters of the agent's last message (its start and its end) to whatever model omp's `judge` role resolves to. Chirp holds no credential.

## Develop

```sh
brew install luau      # standalone Luau runtime for the checks
npm test               # type-checks lib/ and runs test/run.luau
npm run audition       # renders every preset, astromech then babble, and plays it at the default volume
```

`node bin/audition.mjs --out DIR` writes the presets to `DIR` without playing them. The files in `samples/` come from this command.

| Path | What |
| --- | --- |
| `window.luau` | Watches agents, calls Jev, plays sound, registers the palette commands |
| `lib/director.luau` | Builds the Jev request and parses its answer, or makes the local reading |
| `lib/voice.luau` | Turns a reading and a message into an astromech or babbled phrase |
| `lib/synth.luau` | Renders notes to a 16-bit WAV: oscillators, glides, random pitch steps, formants, filters, echo |
| `test/run.luau` | Checks for parsing, phrase picking, composition, gestures and rendering |
| `test/presets.luau`, `bin/audition.mjs` | The audition presets and their renderer |

After you change `window.luau`, run the palette's **Reload plugins**.

## Also by me

[Margin](https://github.com/Noctivoro/tern-margin) lets you review Markdown files in Tern and leave comments that agents can read.

---

Made by [Nicholas DiMoro](https://nickdimoro.com).
