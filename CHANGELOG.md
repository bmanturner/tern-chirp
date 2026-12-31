# Changelog

## Unreleased

- Babbles the agent's own words instead of one or two syllables: one beep per word, with vowels as formants and consonants as clicks and hisses. The mood sets the intonation of the whole phrase. The master low-pass rises from 2.5 to 4.5 kHz so the consonants come through.
- Splits each sound into what happened and what the agent wants. Jev now answers a `request` question (none, answer, approval, help) in place of `asks`, and a `gesture` question that adds a whistle, giggle, hum, gasp, stutter or scream.
- Sings as an astromech droid by default: each word a pure-tone beep, swoop, whoop or burble. **Chirp: Switch between astromech and babble mode** switches to babbling the words with vowels and consonants instead.
- Speaks a focused agent's turn that was already running when Chirp loaded. Tern reloads the plugin whenever a file in its folder changes, and the turn used to be timed from the reload, so it looked short and stayed quiet.
- Asks omp's `@judge` model role through `omp auth-gateway stdio`, on omp's credentials, instead of calling TypeSafe with a key of Chirp's own. The `TYPESAFE_API_KEY` and Keychain key are no longer read.

## 0.1.0

First release.

- Watches agent blocks and speaks when one finishes a turn or stops to wait for input. It stays quiet for short turns in the focused pane, and with several windows open it speaks each turn once.
- Jev reads each turn with six typed questions: mood, voice, pitch, pace, energy, and whether you are asked something. All six go in one TypeSafe request, with one retry when TypeSafe is overloaded. Without Jev, a local reading uses the agent state and closing punctuation.
- One soft syllable per turn, or two when feelings are mixed. Pitch shape comes from the mood and timbre from the voice. Mixed moods, unsure readings and questions change the sound too.
- Pure-Luau synthesizer (24 kHz mono WAV, FM, polyBLEP square/saw, ring modulation, filtered noise, short echo, master low-pass), played with `afplay` or `paplay`.
- Palette commands: mute, say the focused agent's turn, replay, explain the last chirp, louder, softer.
