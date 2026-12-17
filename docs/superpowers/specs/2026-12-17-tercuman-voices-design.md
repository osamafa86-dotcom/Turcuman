# Tercüman — voices that are native in each language, and a choice of four

**Date:** 2026-12-17 · **Status:** approved by the owner in conversation (the approach and the design below, in
Arabic; "one voice choice for both directions"). Amends `2026-12-15-tercuman-v1-design.md` (§1 item 10, §3, §4,
§5 "Controls", §7).

## Intent and why

The owner tried the iPhone app (TestFlight builds 2–4) and said: the Turkish speaker "is clearly not Turkish";
there should be more than one speaker to choose from, men and women, each fully fluent in its language.

Why it sounds foreign today: the engine has two voices only (`VOICE_CALM_ID`, `VOICE_CLEAR_ID`, placeholders "until
the owner chooses them"), and the same two serve every language. Both are recordings of Arabic speakers (a man and a
woman), so Arabic sounds right and Turkish and English are spoken with an Arabic accent. The guest must hear natural
speech he trusts; that is the purpose.

## Goals

1. Every translation is spoken by a voice whose speaker is native in the language being spoken (Arabic, Turkish,
   English).
2. The owner chooses among four voices: two women and two men.
3. The first improvement reaches the owner's phone without a new app build.

## Non-goals

- A separate voice for each direction ("my voice at the guest's" and "the guest's voice at mine"). The owner chose
  one choice for both; the design leaves room to add the second later without redoing this work.
- A different speech vendor, a different speech model, cloned voices, or voices chosen freely from the vendor's
  whole library inside the app.
- Arabic dialect voices: translations are Modern Standard Arabic, and the default Arabic voices are MSA speakers.

## Anti-goals

- A voice that reads a language it is not native in, in any combination of settings.
- Silence when a chosen voice stops existing at the vendor: speech must fall back, not fail.
- An app build that an engine already deployed would refuse, or the reverse (builds 1–4 are on the owner's phone and
  send `calm` / `clear`).

## Approaches considered

1. **One voice table on the engine, keyed by language and by a voice kind the app sends (chosen).** The app's
   setting stays one value; the engine picks the native voice of that kind for the language it is about to speak.
   Apps hold no voice ids. Changing a voice is a change of the engine's settings file, no app release.
2. **The app sends vendor voice ids.** Lets the app offer any voice, but puts vendor ids and their upkeep in two
   apps, makes every voice change an app release, and lets a client choose arbitrary voices on the owner's account.
   Rejected.
3. **Two voices only, made native per language, no wider choice.** Fixes the accent, not "more than one speaker,
   men and women". It is exactly stage 1 below, kept as the first step, not the end.

## The design

### Voice kinds

Four kinds: `woman-calm`, `woman-clear`, `man-calm`, `man-clear`. "Calm" and "clear" keep the two words the app
already shows; within one sex they are two different speakers.

### Wire protocol (spec §3)

`hello.voice` and `config.voice` accept `"calm" | "clear" | "woman-calm" | "woman-clear" | "man-calm" | "man-clear"`.
The two old values stay valid for good and mean `calm` = `man-calm`, `clear` = `woman-clear`: the two voices the installed apps already play (the Arabic calm man and clear woman). The protocol version
stays 1: an old app against a new engine is unchanged; a new app must not be released before the engine that accepts
the four values is deployed (it is deployed first, in stage 1).

### Engine (spec §4)

- Settings: one voice id per kind and language, twelve optional variables
  `VOICE_<KIND>_<LANG>` — `KIND` in `WOMAN_CALM`, `WOMAN_CLEAR`, `MAN_CALM`, `MAN_CLEAR`; `LANG` in `AR`, `TR`, `EN`
  (for example `VOICE_WOMAN_CALM_TR`). `VOICE_CALM_ID` and `VOICE_CLEAR_ID` stay required and are the last resort
  for every language. Voice ids are public, not secrets: they live in the versioned `deploy/vps/engine.env`.
- Choosing the voices for a sentence, given the session's kind and the language being spoken — an ordered list, each
  id once, unset variables skipped: (1) the variable of that kind and language; (2) the other kind of the same sex in
  that language; (3) the two kinds of the other sex in that language, the one with the same word (`-calm` / `-clear`)
  first; (4) the last resort of the kind's word — `VOICE_CALM_ID` for a `-calm` kind, `VOICE_CLEAR_ID` for a `-clear`
  kind; (5) the other last resort. The list is never empty.
- A voice that the vendor refuses: the speech request goes to the first voice of the list; when it is answered 404 or
  403, that response is cancelled and the next voice is requested, to the end of the list. Audio comes only from the
  first response that is OK. Any other status ends the request at once as `tts_failed` does today; if every voice is
  refused, the failure carries the last status. A request that needed a replacement writes one log line
  `tts_voice_fallback` with the kind, the language, the first refusal's status and the number of voices tried (never
  text, never the response body, never when the caller aborted).
- Nothing else of the session changes: `voice` is stored per session, changed by `config`, used by translations and
  by `speak` (replays).

### Default voices (the engine's settings file; the owner may swap any of them by naming it)

Chosen by the controller from the vendor's list for native speakers with a conversational delivery; the Turkish and
Arabic ones are from the vendor's own curated collection, the English ones are the vendor's standard voices.

| | woman-calm | woman-clear | man-calm | man-clear |
|---|---|---|---|---|
| Turkish (Istanbul) | Deniz `DOeQSfH26xEHKDVw9sJ9` | Ayse `3TVN4XRI2DCgooGeRXCC` | Murat `exRx32NL158PW5v9XGp1` | Cem `XGmF8ef40uAmGiSNFK6y` |
| Arabic (Modern Standard) | Nadia `neuupZMh7HITtzzrdJ0N` | Layla `RaelJk8tltOJ5KMrKjDu` | Fahad `FOyke8LaC5kHLkRFE8oG` | Omar `apsZFlSToM2vmFpwz5jX` |
| English (American) | Sarah `EXAVITQu4vr4xnSDxMaL` | Bella `hpp4J3VqNfWAUOO0d1Us` | Eric `cjVigY5qzO86Huf0OWal` | Chris `iP95p4xoKVk53GoZ742B` |

Layla and Fahad are the two voices in use today. `VOICE_CALM_ID` stays Fahad's and `VOICE_CLEAR_ID` Layla's, so the
last resort is the Arabic calm man and clear woman, and the old wire values keep them (`calm` = `man-calm`,
`clear` = `woman-clear`): Arabic does not change at all for the installed apps, only the foreign accent in Turkish and
English does. Before the settings are deployed, each of the twelve ids is
proved against the vendor with the engine's own key and model (one short request each, from the server).

### Apps (spec §5 "Controls", §7) — stage 2

- Settings, row "صوت الترجمة" (`settings.voiceKind`): a list of four —
  `settings.voice.womanCalm` «امرأة هادئة», `settings.voice.womanClear` «امرأة واضحة»,
  `settings.voice.manCalm` «رجل هادئ», `settings.voice.manClear` «رجل واضح» (Arabic only: the screen is the
  owner's). The keys `settings.voice.calm` and `settings.voice.clear` are no longer shown.
- A stored `calm` is read as `man-calm`, a stored `clear` as `woman-clear`; the app sends only the four new values.
- Choosing a voice plays a short sample in it: one fixed sentence (`settings.voice.sample`, in Arabic, Turkish and
  English), spoken first in the guest's language as set, then in Arabic — through the same short-lived session the
  saved conversation's replay uses (`speak`; no microphone; the rules of that session, its age limit included).
  Leaving the screen, or choosing another voice, stops the sample.
- iPhone first; Android takes the same after its Task 13 and 14 are merged.

## Stages

1. **Engine (now):** the protocol's six values, the voice table with its fall-backs, the settings file with the
   twelve defaults, the spec's sentences; deployed to the owner's server. Effect on builds 1–4 at once: «هادئ» is a
   native man and «واضح» a native woman in each language (in Arabic, the same two voices as before).
2. **Apps:** the list of four with its sample, iPhone then Android; shared strings and the spec's §5/§7.

## Left to the builder

The shape of the table inside `Config`; where the 404 fall-back sits (the speech adapter or the session's speech
step); test names; the settings sample's controller on each platform (reuse of the replay logic or a sibling of it).

## Controller's calls (not the owner's words)

The four kinds' names on the wire; the fall-back order; the 404 rule; the default voices; the sample's two
languages and its order; that old values are kept for good; that the protocol version stays 1.
