# Tercüman (ترجمان) v1 — Design Spec

Date: 2026-12-15. Status: approved concept and approved Figma design, written down so the three
implementation plans can argue from one document.

- Figma file: `https://www.figma.com/design/DW6QHLGLveHhkE9dSR0JeE` (fileKey `DW6QHLGLveHhkE9dSR0JeE`)
- Plans: `docs/superpowers/plans/2026-12-15-tercuman-01-engine.md`, `-02-android.md`, `-03-ios.md`

## 1. Product

A phone lies between two people. The owner speaks Arabic, the guest speaks Turkish or English.
The app listens continuously, works out who is speaking from the language, shows what it heard,
shows the translation word by word, and speaks each translated sentence aloud. Both people read
their own half of the screen in their own language.

v1 behaviour:

1. Continuous listening, speaker decided by language. No button per turn.
2. Split face-to-face screen. Guest half is rotated 180° and light (Porcelain). Owner half is dark (Ink).
3. Heard text appears while the person speaks. Translation text appears word by word. Voice follows sentence by sentence.
4. A word the recogniser was unsure of is marked (saffron + underline) on both halves. Tapping it opens a
   half-sheet in the owner's half with two alternatives, "type it myself", and "the word is correct".
   Choosing re-translates and re-speaks immediately.
5. Push-to-talk fallback for noisy places: each half has a hold-to-talk button; the button decides the speaker.
6. Handheld mode: single orientation, owner holds the phone; each exchange shows Arabic with the other language under it.
7. Pause and resume from the seam.
8. Replay the voice of any sentence.
9. Conversations are saved on the device only: list, search, open, replay, delete one, delete all, and a switch to stop saving.
10. Settings: speak translation on/off, voice (two women and two men, each native in the language spoken), speech rate (slow / normal / fast), listening mode (auto / push-to-talk).

Language pairs in v1: `mine = ar`, `guest ∈ {tr, en}`. The pickers list these languages only and end with one line saying that more are coming (`languages.more`).

Not in v1: accounts, subscriptions, payments, offline translation, phone-call or remote translation,
personal glossary and tone, store publishing, tablet layouts.

## 2. Architecture

Three codebases in one repository:

```
<repository root>/
  docs/        this spec and the implementation plans
  design/      tokens.json, strings.json, icons/, brand/, reference/   (exported from Figma, source of truth for both apps)
  protocol/    fixtures/*.jsonl + *.expected.json                      (shared conformance fixtures)
  engine/      Node 22 + TypeScript conversation engine (server)
  android/     Kotlin + Jetpack Compose app
  ios/         Swift + SwiftUI app
```

The engine runs the whole pipeline: streaming speech-to-text with language identification →
segmentation into utterances → translation (streamed; Gemini by default, Claude selectable with
`TRANSLATION_VENDOR`, R80) → ElevenLabs speech. API keys exist only
on the engine. Each app opens one WebSocket to the engine, sends microphone audio, receives events and
audio. Both apps implement the same reducer over the same events, and both must reproduce the same
snapshots from `protocol/fixtures`.

Every vendor sits behind an interface (`SttStream`, `Translator`, `AlternativesProvider`, `Tts`) with a
scripted fake, so the engine is fully testable without keys and a stage can be replaced later.

## 3. Wire protocol v1

`GET wss://<host>/v1/session` with headers `Authorization: Bearer <APP_TOKEN>` and `X-Install-Id: <uuid v4>`.
`GET /healthz` → `200 {"ok":true}`.

Text frames are JSON objects with a `type`. Binary frames are audio.

- Client → server binary: microphone PCM, signed 16-bit little-endian, mono, 16 000 Hz, 40 ms per frame (1280 bytes).
  The server accepts any even length up to 6400 bytes.
- Server → client binary: speech PCM, signed 16-bit little-endian, mono, 24 000 Hz, only between `audio.start` and `audio.end`.

Types: `Lang = "ar" | "tr" | "en"`, `Who = "me" | "guest"`,
`Flag = { n: number, start: number, end: number }` where `start`/`end` are UTF-16 code-unit offsets, `end` exclusive,
and equal `n` links a flagged source word to its flagged translation.

### Client → server

| type | fields | meaning |
|---|---|---|
| `hello` | `v:1, mine:Lang, guest:Lang, mode:"auto"\|"ptt", speak:boolean, voice:"woman-calm"\|"woman-clear"\|"man-calm"\|"man-clear"` (`"calm"` and `"clear"` are accepted and mean `man-calm` and `woman-clear`)`, rate:0.85\|1\|1.15` | must be the first frame, within 5 s |
| `config` | any of `guest, mode, speak, voice, rate` | change mid-session |
| `ptt` | `who:Who, down:boolean` | push-to-talk press / release |
| `pause` / `resume` | — | |
| `playback` | `id, state:"started"\|"ended"` | the client's speaker really started / finished utterance `id` |
| `fix` | `id, flag:number, replacement:string` | replace the flagged source word and re-translate; `replacement` up to 200 characters |
| `keep` | `id, flag:number` | the flagged word was correct |
| `speak` | `id, text, lang:Lang` | replay: synthesise `text`; `text` up to 2000 characters; `id` is client-chosen and matches `^r[\w-]{1,32}$` |
| `bye` | — | |

### Server → client

| type | fields | meaning |
|---|---|---|
| `ready` | `v:1, session:string, maxSeconds:1800` | reply to `hello` |
| `state` | `phase:"idle"\|"hearing"\|"translating"\|"speaking"\|"paused", who?:Who` | sent only when it changes; `who` is the speaker being heard / translated / voiced |
| `partial` | `id, who, lang, text` | heard so far; replaces earlier partial text of `id` |
| `final` | `id, who, lang, text, flags:Flag[]` | heard text is final |
| `delta` | `id, text` | append to the translation of `id` |
| `translated` | `id, lang, text, flags:Flag[]` | full translation, authoritative |
| `options` | `id, flag, options:string[2]` | two alternatives for the flagged word, in the source language |
| `revised` | `id, text, flags:Flag[]` | source text after `fix`; translation restarts (`delta` … `translated`) |
| `unflagged` | `id` | after `keep`: clear flags and options of `id` on both sides |
| `audio.start` | `id, sampleRate:24000` | binary frames that follow belong to `id` |
| `audio.end` | `id` | |
| `dropped` | `id, reason:"echo"\|"noise"` | remove utterance `id` |
| `error` | `code, message, id?, fatal:boolean` | |
| `timing` | `id, endpointMs, finalMs, firstTextMs, firstAudioMs?` | milliseconds since session start, for measurement |

Utterance ids are `u1`, `u2`, … in order of first appearance.

Error codes: `unauthorized`, `unsupported_pair`, `bad_message`, `limit_reached`, `stt_unavailable`,
`translation_failed`, `translation_declined`, `tts_failed`, `internal`.
Close codes: 4400 bad or missing `hello`, 4401 unauthorized, 4408 session over (time limit or idle; reconnect),
4409 replaced by a newer connection of the same install, 4429 limit reached, 1011 internal / STT unavailable.
A bad token (4401) and a used-up day (4429) arrive as close codes after the upgrade, each after its fatal `error`; a
wrong path (404), a missing or malformed `X-Install-Id` (400) and a request that is not an upgrade keep their HTTP status.
Clients ignore unknown message types and unknown fields.

### Example (fixture `fix-a-word`)

```
C hello      {"v":1,"mine":"ar","guest":"tr","mode":"auto","speak":true,"voice":"calm","rate":1}
S ready      {"v":1,"session":"s-test","maxSeconds":1800}
S state      {"phase":"idle"}
S state      {"phase":"hearing","who":"me"}
S partial    {"id":"u1","who":"me","lang":"ar","text":"ممكن أشوفه"}
S final      {"id":"u1","who":"me","lang":"ar","text":"ممكن أشوفه اليوم بعد القصر؟","flags":[{"n":0,"start":21,"end":26}]}
S state      {"phase":"translating","who":"me"}
S delta      {"id":"u1","text":"Bugün "}
S delta      {"id":"u1","text":"saraydan sonra görebilir miyim?"}
S translated {"id":"u1","lang":"tr","text":"Bugün saraydan sonra görebilir miyim?","flags":[{"n":0,"start":6,"end":14}]}
S options    {"id":"u1","flag":0,"options":["العصر","الظهر"]}
S audio.start{"id":"u1","sampleRate":24000}        (binary frames)
S audio.end  {"id":"u1"}
S state      {"phase":"idle"}
C fix        {"id":"u1","flag":0,"replacement":"العصر"}
S revised    {"id":"u1","text":"ممكن أشوفه اليوم بعد العصر؟","flags":[]}
S state      {"phase":"translating","who":"me"}
S delta      {"id":"u1","text":"Bugün ikindiden sonra görebilir miyim?"}
S translated {"id":"u1","lang":"tr","text":"Bugün ikindiden sonra görebilir miyim?","flags":[]}
S audio.start{"id":"u1","sampleRate":24000}        (binary frames)
S audio.end  {"id":"u1"}
S state      {"phase":"idle"}
```

### Fixtures

Each fixture is `protocol/fixtures/<name>.jsonl` (one object per line: `{"dir":"c2s"|"s2c","msg":{…}}` or
`{"dir":"s2c","binary":<byteCount>}`) plus `<name>.expected.json` (the reducer snapshot of §5 after the last line).
Fixtures record no microphone audio and no `timing` messages; a test that compares engine output with a fixture
ignores `timing`. Each fixture follows the phase rules of §4 exactly.

| name | content |
|---|---|
| `rent-dialogue` | the four-line Figma dialogue, `ar`↔`tr`, alternating `me`/`guest`, with audio for each |
| `fix-a-word` | the example above |
| `keep-a-word` | same start as `fix-a-word`, then `keep` → `unflagged` |
| `ptt` | `mode:"ptt"`; `ptt{me,down}` … `ptt{me,up}` → `final` u1 → translation; then the guest side |
| `pause-resume` | `partial` u1, `pause` → `dropped{u1,noise}` + `state{paused}`; `resume` → `state{idle}`; then a full utterance u2 |
| `echo-and-noise` | u1 translated and voiced; u2 `partial` then `dropped{echo}`; u3 `partial` then `dropped{noise}` |
| `failures` | u1 `final` then `error{translation_failed,id:u1,fatal:false}`; u2 translated, `error{tts_failed,id:u2,fatal:false}`; u3 fully succeeds |

The Figma dialogue (source → translation):

1. me: `مرحبا، البيت لسّا للإيجار؟` → `Merhaba, ev hâlâ kiralık mı?`
2. guest: `Evet, hâlâ kiralık. Aylık yirmi beş bin lira.` → `نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.`
3. me: `ممكن أشوفه اليوم بعد العصر؟` → `Bugün ikindiden sonra görebilir miyim?`
4. guest: `Tabii, beşte olur mu?` → `طبعاً، هل الساعة الخامسة مناسبة لك؟`

## 4. Engine behaviour

**Speaker.** Auto mode: an utterance belongs to `me` when its language is `mine`, otherwise to `guest`. A final
utterance has the language its sentences were grouped by (see Utterance boundaries): the language of most of its
words. When its words tie or none has a language, and for every partial, the language is the one carrying the most
characters among its tokens; tokens with no language or a third language count towards the language of the token
before them. A partial can therefore show another speaker than its final (an Arabic sentence with one long Latin
word). When nothing decides, the utterance goes to the previous speaker, or `me` if there is none. An utterance of
digits only has no language of its own, so it goes to the previous speaker, like any utterance nothing decides.
Push-to-talk: the pressed side decides; audio outside a press is not sent to the recogniser; release finalises
immediately.

**Utterance boundaries.** An utterance ends at the recogniser's endpoint, or when the language switches for two
consecutive final words (a word is the run of final tokens up to the next one with leading whitespace), or by force
after 12 000 ms of final tokens without an endpoint (cut after the last `. ? ! ؟ …` in the last 6 000 ms, otherwise
after the last final token). When an utterance ends this way in automatic mode, its final tokens are read as sentences
(a sentence ends at a final token ending in `. ? ! ؟ …`). Each sentence has the language of most of its words, or none;
the word «alo» (also written «ألو») has no language, in a sentence and for the two-word switch alike. Consecutive
sentences form groups: a sentence with no language joins the group before it (the one after it, when it is first), and
a sentence in the other language starts a new group. Each group is its own utterance, in order: the first keeps the id
and each next one takes the next id. A recogniser commit that holds several quick turns therefore gives one utterance
per turn. Text with no letter and no digit is `dropped{noise}`. When `EARLY_SENTENCES=on` (the default is `off`), in
automatic mode with the ElevenLabs recogniser a sentence does not wait for the endpoint: once a sentence of the
recogniser's running text (ending in `. ? ! ؟ …`; a number followed by a full stop, as in «3. katta», is not a
sentence end here) has at least two words after it and its words have not changed for 900 ms, it and the sentences
before it become final utterances at once, grouped by language as above, and the text after them goes on as a new
utterance. When an utterance begins while the app is speaking (the window described under Echo) and no sentence has
gone out since the last endpoint, it sends nothing early: all of it waits for the endpoint, because the echo test
needs the whole run. Early sending goes on only while the running text agrees with what went out: a later text agrees
when it either holds all that went out at its head and begins with the first word that went out, or lies inside what
went out, with at most a quarter of the compared words differing; the first text that does not agree ends early
sending until the endpoint. When the endpoint comes, the words that went out are taken off the head of its text when
fewer than half of them differ, except a whole sentence of that head in which no word went out, which is kept. When
the head is not found, the beginning of the text that matches the END of what went out (three words or more, at most a
quarter of them differing, ending in the last word that went out) is taken off in the same way: that is how the text
of a second try, which heard only the last seconds, is joined to what went out. Otherwise the text is kept whole (a
repeat is preferred to a loss). Known limit: when the head is not found, a new sentence at the beginning of the text
that repeats the last sentence that went out, or differs from it by at most a quarter of its words, is taken for that
sentence and is not said a second time. An utterance with nothing left is `dropped{noise}`.
It is off unless `EARLY_SENTENCES=on`; `EARLY_AFTER_WORDS` and `EARLY_STABLE_MS` set the two numbers.

**Uncertain word.** A word of two letters or more whose lowest token confidence is below 0.60 is flagged; at most one
per utterance (the lowest). The translator receives it wrapped as `⟦word⟧` (U+27E6, U+27E7) and wraps the matching
translated words the same way; the engine strips the markers and reports offsets. Markers never reach a client. If the
model returns unbalanced or no markers, the translation has no flags and the source flag stays. A sentence that went
out before the endpoint has no confidence values, so it is never flagged.

**Phase.** After each event the engine sends the messages the event produces, then works out the phase and sends
`state` if `phase` or `who` changed. Opening an utterance is an event of its own, so its `state{hearing}` comes before
its first `partial`. The phase is the first that applies:
1. `paused` while paused (no `who`);
2. `hearing` while an utterance is open (heard text, not final), `who` = its speaker;
3. `translating` while a translation job is queued or running, including a re-translation after `fix` and a job that
   only speaks audio that waited, `who` = the speaker of the oldest such job;
4. `speaking` between the client's `playback started` and `playback ended` for an utterance id, `who` = its speaker;
5. `idle`.
Replays (`speak`) do not change the phase. `audio.start` is sent when the first audio chunk of an utterance is ready,
so speech that fails before any audio sends neither `audio.start` nor `audio.end`. The alternatives for a flagged word
are requested as soon as the utterance is final; `options` is sent right after `translated` if they are ready by
then, otherwise as soon as they arrive.

**Translation.** One streamed request per utterance, with up to the last 6 exchanges as context. Rules given to the
model: translate meaning in natural spoken register; Arabic input may be dialect (Levantine, Gulf, Egyptian, Iraqi);
output into Arabic is clear, everyday spoken Modern Standard Arabic, the whole message, in natural Arabic order; one person is addressed in the singular, masculine unless shown otherwise; clock times are said as Arabic speakers say them; from Turkish, "siz" is respect and titles and places take their Arabic forms; keep numbers as the speaker said them; keep names; output the
translation only. A model refusal → `translation_declined`; any other failure → `translation_failed`. The utterance
stays on screen with its source text. On Gemini a second, fast model (`TRANSLATION_FALLBACK_MODEL`, default
`gemini-3.5-flash-lite` at `minimal`) takes the utterance over when the main model has produced no text after 2500 ms
(`TRANSLATION_FIRST_TEXT_MS`) or has failed before any text; a refusal before the switch is not retried (one that arrives after 2500 ms comes after the switch to the fast model), and the engine logs
`translation_fallback` with `reason` `slow` or `failed`, never any text.

**Speech.** When `speak` is on, the translation is cut at sentence ends (`. ? ! ؟ …` and newline); pieces shorter than
12 characters join the next piece; pieces are synthesised in order. Audio of utterance N never interleaves with N+1.
The audio of a translation does not start while someone is talking: when an utterance is open and its text changed
less than 1.5 s ago, or earlier audio is still waiting, the audio waits; it becomes due, in order, when no utterance
is open, or the open one has not changed for 1.5 s, or it has waited 6 s (`SPEAK_HOLD_MAX_MS`). Audio that becomes
due waits for at most one sentence that is still to be translated, and a sentence that is still to be translated waits
for at most one audio. Each time an utterance becomes final, audio that is waiting and has not waited 6 s is put after
the next sentence still to be translated (that utterance's own, when nothing else is waiting). Audio whose 6 s end
while it is already in the queue stays where it is: behind the translation that is running and at most the next
sentence. Before the 6 s are over, waiting audio is spoken at its turn only if no one is talking by then. The text of a translation whose audio waits is sent without waiting, and
the text of the ones after it waits for neither the floor nor the audio that is waiting, only, as always, for audio
that is being sent. A replay asked for with `speak` does not wait. `SPEAK_IN_GAPS=off` turns the wait off. The
speaker's own words are never voiced. A speech failure → `tts_failed`; the text stays.
The speech request asks the vendor to read numbers, times and amounts as words (`apply_text_normalization`, set by `TTS_TEXT_NORMALIZATION`, `on` by default or `off`); without it, digits were misread (09:30 → 3:00, 250 → 150), as the diagnosis report shows.
The voice of a sentence is the session's voice kind in the language being spoken. The engine holds one voice per kind and language and tries them in this order, each id once and unset ones skipped: the kind's own; the other kind of the same sex; the two kinds of the other sex (the one with the same word, calm or clear, first); the last resort of the kind's word (`VOICE_CALM_ID` for a calm kind, `VOICE_CLEAR_ID` for a clear kind); the other last resort. When the vendor answers 404 or 403 for a voice, the engine takes the next one for that request; any other status is a speech failure at once. If every voice is refused, the speech fails with the last status. One log line `tts_voice_fallback` (kind, language, the first refusal's status, the number of voices tried) is written for a request that needed a replacement.

**Echo.** A recognised utterance is `dropped{echo}` when it *began* while utterance X was playing on the client or
within 600 ms after (from `playback started` until 600 ms after `playback ended`; without playback reports: from
`audio.start` until the audio's own duration, and at least `audio.end`, plus 600 ms), it is in X's translation language,
and its words match X's translation with similarity ≥ 0.72. An utterance begins when its first heard token arrives; its
final comes later, so a window is remembered for 45 s after it closes. Three heard words or more match a contiguous run
of X's translation; one or two heard words must match the whole translation of X or its last sentence, or be its last
one or two words, when the utterance began no earlier than 2.5 s before the app finished speaking X; or be its first one
or two words, when the utterance began before the app finished speaking X and less than 2.5 s after X's window opened
(both apply only to an utterance that began inside X's window; `ECHO_FRAGMENTS=off` removes these two). Digits are
compared loosely: a heard run of words made only of digits counts as one word that matches any one word of X's
translation (a time spoken «onda» comes back written «10.00'da»), but digits in X's translation match only digits heard.
A heard text made only of digits is echo, in the window of any language, only when it is any one number of X's
translation or of the utterance that X translates (a number is a run of digits, with a point or a comma between two
digits inside it), or all the digits of either joined. A heard text that is not echo as a whole, but began in X's window
and has more than one sentence, loses the longest run of sentences at its start that is echo by the same rules, then the
longest such run at its end; what is left is the utterance, and an utterance with nothing left is `dropped{echo}`. An
utterance cut off another one (a language switch, or a group of sentences) is tested by the time the first one began.
The text after a sentence that went out before the endpoint is not cut off in this sense: it is an utterance that begins
when that sentence goes out. A sentence of digits at the edge of a longer text is never cut. A run of sentences counts
as echo only when its first and its last sentence each match X's translation on their own, so a short real sentence
beside an echo run stays. The run at the end of a text, and an utterance cut off another one, are tested against the
windows that overlap the time from the utterance's beginning to its final, since a turn can begin before the app speaks.
A kept text with no letter and no digit is `dropped{echo}`. `ECHO_TRIM=off` turns the cutting of sentences off.
The apps additionally use the platform echo canceller.

**Pause.** Aborts work in progress, sends `audio.end` if audio was open, drops any partial as `noise`, closes the
recogniser, `state{paused}`. Resume → `state{idle}`; the recogniser reopens on the next audio.

**Fix.** Replaces the flagged range, sends `revised`, aborts any speech of that utterance, re-translates it before
anything else in the queue and speaks it again; its audio goes behind audio that is already waiting.

**Limits.** One session per install id at a time, enforced by replacing the older connection: it is closed with 4409. A
session ends after 1800 s, or after 120 s without audio while not paused, with close 4408 and no `error`. Each install
id has 120 minutes a day; paused time does not count. When they run out, at connect or mid-session, the engine sends
`error{limit_reached}` and closes with 4429. A time cap (the 1800 s, or the day's remainder when that comes first) does
not cut a sentence: once it is reached the engine waits for phase `idle` or `paused`, at most 30 s more, then closes.
The engine stores nothing and never logs transcript text or audio. What it logs about an utterance is its id, sizes,
times and codes: for a final its language, speaker and word count, whether it began while the app was speaking,
whether it was cut off another utterance, whether it went out before the endpoint and how long it was open (`ms`); for
a dropped one the reason, how long it was open and `words` (the number of words of the text dropped as echo; 0 for
noise). At an endpoint at which words had gone out early it logs `early_reconciled`: how many words had gone out, how
many of the endpoint's words were taken off for them, whether its text was kept whole, and whether early sending had
stopped by then. For an empty commit that follows a partial and gets no second try (see the ElevenLabs note) it logs
`stt_empty_commit` with the reason. For audio that waited for a gap in the talk it logs `speech_held`: the utterance's
id, how long the audio waited and what ended the wait (`free`, `stale` or `max`), and `speech_dropped` with the id and
`fix`, `speak_off`, `pause` or `end` when such audio is discarded without being spoken; `timing.firstAudioMs` includes
that wait, `speech_held.ms` is the wait alone. For each playback report it accepts, of an utterance or a replay, it
logs `playback` with the id and the state (`started` or `ended`). When a session ends it logs how many seconds of
audio it received, how many of them were above −40 dBFS, and the peak level.
The server also bounds abuse without changing the protocol: inbound audio above 1.5× real time is dropped, at most 3
replays wait at once (a further `speak` gets a non-fatal `bad_message`), and connections past the server-wide or
per-address caps are refused before the upgrade with HTTP 503 or 429.

## 5. Client behaviour (shared by Android and iOS)

### Reducer snapshot

```json
{
  "connection": "online",
  "phase": "idle",
  "who": null,
  "playing": null,
  "utterances": [
    { "id": "u1", "who": "me",
      "sourceLang": "ar", "source": "…", "sourceFlags": [], "final": true,
      "targetLang": "tr", "target": "…", "targetFlags": [], "translated": true,
      "options": {}, "failed": null }
  ]
}
```

`connection` is `connecting | online | reconnecting | offline`. `targetLang` is the other language of the pair.
In `*.expected.json`, object keys are sorted and `connection` is `online`.

### Reducer rules

| message | effect |
|---|---|
| `ready` | `connection = online` |
| `state` | set `phase`, `who` (`null` when absent) |
| `partial` | create utterance `id` at the end if new; set `who`, `sourceLang`, `source`; `final = false` |
| `final` | as `partial`, plus `sourceFlags`, `final = true` |
| `delta` | append `text` to `target` |
| `translated` | `target`, `targetFlags`, `translated = true` |
| `options` | `options[flag] = options` |
| `revised` | `source`, `sourceFlags`; clear `target`, `targetFlags`, `options`; `translated = false`; `failed = null`; if `playing == id`, stop the player |
| `unflagged` | clear `sourceFlags`, `targetFlags`, `options` |
| `dropped` | remove the utterance |
| `audio.start` / `audio.end` | `playing = id` / `playing = null` |
| `error` with `id` | `failed = code` on that utterance |
| `error` with `fatal` | `connection = offline` |
| anything else | ignored |

### What each half shows

- Owner half (Arabic, right-to-left, Ink): for an utterance of `me` the source with `sourceFlags`; for `guest` the target with `targetFlags`.
- Guest half (guest language, left-to-right, Porcelain, rotated 180°): for `guest` the source; for `me` the target.
- Lines with empty text are not shown. Newest line is **Live**, the two before it **Recent**, older ones **Old**
  (Figma component set `Utterance`, node `6:142`). Lines are bottom-aligned towards the reader.
- A flagged range is saffron and underlined on both halves. Tapping it on the owner half opens the fix sheet.
- A number written in groups (a phone number, a date with hyphens, an amount with a space) is drawn as one
  left-to-right unit that is never broken across lines, on both halves and in saved conversations: the client
  wraps it in U+2066 … U+2069 for
  drawing only and moves the flag ranges with it. Stored text, copied text and `speak` keep the original.
  The rule and its cases are `design/number-display.json`; both clients test against that file.

### Controls

- **Seam** (`Seam`, node `6:308`): the whole band is the pause / resume control. States: Idle; Me and Guest follow
  `who` while the phase is hearing, translating or speaking; Paused; Off in push-to-talk mode and whenever the
  connection is not online. A tap on a running session pauses it; a tap on a paused session resumes it, whatever
  paused it (the user, an audio interruption, or a microphone that could not start). While the connection is not
  online and has not ended, a tap does nothing. When the connection has ended (see Connection), a tap on the seam
  starts a new session.
- **Owner half, controls row:** the language chip (`العربية`) at the leading edge; at the trailing edge three plain
  icon buttons, in reading order `history`, `layout-facing`, `settings`. The layout button switches to handheld mode,
  where its icon is `layout-handheld` and it switches back.
- **Guest half, controls row:** the guest language chip at the leading edge (it opens the guest language sheet inside
  that half) and one plain `speaker` button at the trailing edge, which replays the latest translation that was
  spoken to the guest. It is disabled while there is none.
- **Replay:** `speak` with a client id `r1`, `r2`, …, the translation text and its language. Offered by the guest's
  speaker button, by every `Exchange` block in handheld mode, and by every line of a saved conversation.
  Replay is offered for the latest translated utterance whether or not it was voiced. Replay controls are disabled while the session is paused, while the connection is not online, and for a text longer than 2000 characters.
- **Settings, voice:** four rows, as the voices design says: `settings.voice.womanCalm`, `settings.voice.womanClear`,
  `settings.voice.manCalm`, `settings.voice.manClear`, in Arabic only. Choosing one writes the voice, keeps the list
  open, and plays `settings.voice.sample` in the guest's language and then in Arabic, through the replay's kind of
  session. Leaving the screen, or choosing again, stops it.
- **Push-to-talk:** each half shows a talk button (`Button/Talk`, node `9:103`) with `ptt.hold` under it and
  `ptt.release` while it is held. A press on a talk button while the session is paused by an audio interruption or
  a missing microphone first resumes the session; if that works the press counts as a press.
- **Handheld:** one Ink screen: a controls row (the three tools, then both language chips), a list of `Exchange`
  blocks (node `11:146`), and one listen button (`Button/Listen`, node `9:128`) that pauses and resumes.
  Both language chips open the owner's language sheet; the guest's own sheet exists only in the facing layout, inside
  the guest half.

### Status caption per half (in that half's language)

| phase, who | owner half | guest half |
|---|---|---|
| idle | `idle.title` + `idle.body` | `idle.title` + `idle.body` |
| hearing, me | `status.listening` | `status.translating` |
| hearing, guest | `status.translating` | `status.listening` |
| translating | `status.translating` | `status.translating` |
| speaking, me (voice in guest language) | `status.reading` | — |
| speaking, guest (voice in Arabic) | — | `status.reading` |
| paused | `status.paused` | `status.paused` |
| connection reconnecting, or offline and still retrying | `status.offline` | `status.offline` |
| connection ended (no retry) | `status.ended`, or `status.limit` after 4429 | the same |

### Connection

Reconnect with delays 0.5, 1, 2, 4, 8, 8 … seconds, each ±20 % jitter; send `hello` again. The sequence starts
again from 0.5 s only after a connection has stayed online for 10 s after `ready`. After close code 4408
(session over) the client reconnects at once, with no back-off, archiving the screen as on any drop. After close
code 4400, 4401, 4409 or 4429 (bad `hello`, unauthorized, replaced by a newer connection, limit reached) the
client does not reconnect and the connection has ended; the same holds for close codes 1002, 1003, 1007, 1008,
1009 and 1010 and for an upgrade refused with HTTP 400, 401, 403, 404 or 426, which mean a fault in the client
or its build. Every other end is a drop and is retried with the back-off: a network failure, an upgrade refused
with HTTP 503 or 429, close code 1011, and any close code not named here. The close code or HTTP status
decides, not a fatal `error` message that came before it. A close event from a socket the client has already
abandoned (replaced by its own reconnect) is ignored.

When the connection has ended, `connection` is `offline`, both halves show `status.ended` (`status.limit` after
4429) instead of `status.offline`, and a tap on the seam, on the listen button in handheld mode, or on that
caption archives the screen and starts a new session.

A new session numbers its utterances from `u1` again, so when the socket drops the client **archives** what is on
screen before it reconnects: an utterance that is not `final` is removed; every other utterance keeps its texts and
gets the id `<n>/<id>` (`n` = 1 for the first connection, 2 for the next, …) with `sourceFlags`, `targetFlags` and
`options` cleared, because the new session cannot fix them; `playing = null`, `phase = idle`, `who = null`, and the
player stops. Archived lines are shown like any other line.

### Recording

The microphone runs only while the conversation screen is visible and not paused. Leaving the screen, locking
the phone, or an audio interruption (call, another app taking audio) pauses the session: the client sends
`pause`, stops the microphone and the player, and keeps the connection. When the screen is visible again, or the
interruption ends, the client sends `resume`, unless the user had paused. While the screen is not visible a
dropped connection is archived but not reconnected; the client reconnects at once when the screen is visible
again. The screen stays awake during a conversation.

### History

A conversation is saved when it has at least one translated utterance and saving is on: start time, language pair,
and each utterance's `who`, source and target. Title = the first source line. Search matches source and target text,
ignoring case (Turkish rules, and the difference between dotted and dotless i), Arabic diacritics, tatweel and the
alef forms `أ إ آ ٱ`.
Replay uses `speak` with the stored translation text and language. A row of the list is deleted by swiping it to its
trailing edge (the same action is offered to the screen reader). Deleting a saved conversation that is still on the
conversation screen clears that screen. On a saved conversation, `saved.copy` puts the whole
text on the clipboard (for each exchange: the source line, the translation line, an empty line) and `saved.continue`
opens the conversation screen with the saved pair and the saved lines above the new ones (ids `h/1`, `h/2`, …);
what follows is saved into the same conversation. The share button offers the same text to the system's share sheet.

A conversation is what is on the conversation screen. The screen starts empty when the app starts. It is
cleared, and a new conversation begins, when the guest language changes (a new guest must not read the
last guest's conversation), when a saved conversation is continued, and when the screen is shown again
30 minutes or more after it was hidden. The conversation that ends is saved first.

There is one session per install. The saved-conversation screen opens its own session for replay at the first
replay, in push-to-talk mode, after the conversation's session has been ended with `bye`; it sends `bye` when
the screen closes, and the conversation screen starts a new session when it is shown again. It closes that session
with `bye` 60 seconds after its last playback ended and opens it again at the next replay. The engine's idle rule
(§4) counts only microphone audio and a replay session sends none, so the app never sends a replay on a session whose
`hello` is older than 30 seconds: it ends that session with `bye` and opens a fresh one; a replay longer than about
90 seconds may still be cut.

## 6. Design tokens

Font: **Readex Pro** (SIL Open Font License), bundled in both apps, for Arabic and Latin. Western digits.

| style | weight | size / line |
|---|---|---|
| Display/Hero | SemiBold | 40 / 54 |
| Display/Live | Medium | 28 / 44 |
| Title/L | SemiBold | 24 / 36 |
| Title/M | SemiBold | 20 / 32 |
| Body/L | Regular | 18 / 30 |
| Body/M | Regular | 16 / 26 |
| Body/M Strong | Medium | 16 / 26 |
| Label/L | Medium | 15 / 22 |
| Label/M | Medium | 13 / 18 |
| Caption | Regular | 12 / 18 |

Spacing `2 4 8 12 16 20 24 32 40 48`. Radius `8 12 16 20 28 full(999)`.

| token | Porcelain | Ink |
|---|---|---|
| surface/base | `#F4F1E9` | `#0B1423` |
| surface/raised | `#FFFFFF` | `#142038` |
| surface/sunken | `#E9E4D8` | `#070D18` |
| surface/inverse | `#0B1423` | `#F4F1E9` |
| text/primary | `#0B1423` | `#F4F1E9` |
| text/secondary | `#4B576E` | `#A5AFC2` |
| text/tertiary | `#7E8798` | `#647089` |
| text/on-inverse | `#F4F1E9` | `#0B1423` |
| text/on-accent | `#FFFFFF` | `#0B1423` |
| border/subtle | `#DCD6C8` | `#1E2B45` |
| border/strong | `#0B1423` | `#F4F1E9` |
| me/solid | `#E4472B` | `#FF6A4D` |
| me/text | `#C2371E` | `#FF8A72` |
| me/soft | `#FADFD8` | `#3B1C19` |
| guest/solid | `#0FA596` | `#2FD0BD` |
| guest/text | `#0A7A70` | `#5CDCCB` |
| guest/soft | `#D5EEEA` | `#0E2E33` |
| flag/solid | `#D8901F` | `#F2B54E` |
| flag/text | `#8F5C07` | `#F5C674` |
| flag/soft | `#F8E9CC` | `#3A2B0D` |

Owner = coral diamond, guest = turquoise circle; shape and colour always together. Inside a conversation the owner
half is always Ink and the guest half always Porcelain. Screens outside the conversation follow the system light/dark
setting (light = Porcelain, dark = Ink); the Welcome screen is always Ink. Sheets inside the conversation are drawn
inside their half and use that half's mode.

Reference frames: iOS 402×874 (status bar 62, home indicator 34, seam centred at y 437, seam band 112 high);
Android 412×915 (status bar 48, gesture bar 24, seam centred at y 458). Real devices: the seam is the vertical
centre of the safe area and the band keeps its 112 height.

## 7. Copy

Strings known today. `{guestLanguage}` is the guest language name in Arabic (`التركية`, `الإنجليزية`).
Everything not listed is exported verbatim from the Figma screens into `design/strings.json`
(Plan 01, Task 2). Turkish and English lines marked † were written for this spec and need a native review.

| key | ar | tr | en |
|---|---|---|---|
| `app.name` | ترجمان | | |
| `status.listening` | أسمعك… | Dinliyorum… | Listening… |
| `status.translating` | أترجم… | Çeviriyorum… | Translating… |
| `status.reading` | أقرأ الترجمة… | Çeviriyi okuyorum…† | Reading the translation…† |
| `status.paused` | متوقف مؤقتاً | Duraklatıldı† | Paused† |
| `status.offline` | لا يوجد اتصال. أحاول من جديد… | Bağlantı yok. Yeniden deniyorum…† | No connection. Trying again…† |
| `idle.title` | تكلّم متى شئت | İstediğiniz zaman konuşun | Speak whenever you like† |
| `idle.body` | أترجم كلامك إلى {guestLanguage} فور سماعه. | Söylediklerinizi anında Arapçaya çeviririm. | I translate what you say into Arabic as you speak.† |
| `ptt.hold` | اضغط مطوّلاً وتكلّم | Basılı tutup konuşun | Hold to talk† |
| `ptt.release` | ارفع إصبعك لأترجم | Çevirmem için bırakın† | Release to translate† |
| `welcome.title` | حديث واحد بلغتين | | |
| `welcome.body` | ضع الهاتف بينكما وتكلّما. أترجم لكلٍّ منكما كلام الآخر، صوتاً ونصاً، فور سماعه. | | |
| `welcome.start` | ابدأ | | |
| `mic.title` | اسمح لي بسماعكما | | |
| `mic.body` | أحتاج إلى الميكروفون لأسمع الحديث وأترجمه. يُحفظ نصّ المحادثة على هاتفك، ويمكنك حذفه متى شئت. | | |
| `mic.allow` | السماح بالميكروفون | | |
| `mic.later` | ليس الآن | | |
| `fix.own` | أكتبها بنفسي | | |
| `fix.correct` | الكلمة صحيحة | | |
| `fix.caption` | أعيد الترجمة فور اختيارك. | | |
| `history.title` | المحادثات | | |
| `history.search` | ابحث في المحادثات | | |
| `saved.copy` | نسخ النص | | |
| `saved.continue` | متابعة المحادثة | | |
| `settings.voice` | الصوت | | |
| `settings.speak` | نطق الترجمة بصوت | | |
| `settings.voiceKind` | صوت الترجمة | | |
| `settings.voice.calm` | هادئ (Android only until its voices stage 2) | | |
| `settings.voice.womanCalm` | امرأة هادئة | | |
| `settings.voice.womanClear` | امرأة واضحة | | |
| `settings.voice.manCalm` | رجل هادئ | | |
| `settings.voice.manClear` | رجل واضح | | |
| `settings.voice.sample` | مرحباً، ستسمع الترجمة بهذا الصوت. | Merhaba, çeviriyi bu sesle duyacaksınız. | Hello, you will hear the translation in this voice. |
| `settings.rate` | سرعة النطق | | |
| `settings.rate.normal` | عادية | | |
| `settings.listening` | الاستماع | | |
| `settings.mode` | طريقة الاستماع | | |
| `settings.mode.auto` | تلقائي | | |
| `settings.mode.ptt` | بالضغط | | |
| `settings.conversations` | المحادثات | | |
| `settings.save` | حفظ المحادثات على هذا الهاتف | | |
| `settings.deleteAll` | حذف كل المحادثات | | |
| `status.ended` | انقطع الاتصال. المس للمحاولة من جديد. | Bağlantı kesildi. Yeniden denemek için dokunun.† | Disconnected. Tap to try again.† |
| `status.limit` | انتهى وقت الترجمة المتاح لهذا اليوم. | Bugünkü çeviri süresi doldu.† | Today's translation time is used up.† |
| `settings.voice.clear` | واضح (Android only until its voices stage 2) | | |
| `settings.rate.slow` | بطيئة | | |
| `settings.rate.fast` | سريعة | | |
| `settings.deleteAll.title` | حذف كل المحادثات؟ | | |
| `settings.deleteAll.body` | تُحذف كل المحادثات المحفوظة على هذا الهاتف، ولا يمكن استرجاعها. | | |
| `settings.deleteAll.confirm` | حذف | | |
| `settings.deleteAll.cancel` | إلغاء | | |
| `mic.openSettings` | فتح الإعدادات | | |
| `a11y.pause` | إيقاف مؤقت | | |
| `a11y.resume` | متابعة الاستماع | | |
| `a11y.layout.toHandheld` | التبديل إلى وضع الهاتف في اليد | | |
| `a11y.layout.toFacing` | التبديل إلى وضع المواجهة | | |
| `a11y.replay` | إعادة نطق الترجمة | Çeviriyi yeniden dinle† | Play the translation again† |
| `a11y.delete` | حذف المحادثة | | |
| `a11y.share` | مشاركة النص | | |
| `a11y.back` | رجوع | | |
| `a11y.close` | إغلاق | | |
| `a11y.speaker.me` | أنا | | |
| `a11y.speaker.guest` | الضيف | | |
| `a11y.fix` | تصحيح كلمة غير مؤكَّدة | | |
| `a11y.fix.confirm` | تأكيد الكلمة | | |
| `languages.guest.title` | | Konuştuğunuz dil | The language you speak† |
| `languages.more` | لغات أخرى تُضاف قريباً. | Yakında başka diller de eklenecek. | More languages are coming soon.† |

## 8. Figma node index

Pages: Cover `0:1`, Foundations `2:2`, Components `2:3`, iOS · Screens `2:4`, Android · Screens `2:5`.
Variable collection `Theme` `VariableCollectionId:2:6` with modes Porcelain `2:0` and Ink `2:1`; collection `Scale`.

iOS screens (402×874): 01 Welcome `14:870`, 02 Microphone `14:942`, 03 Conversation · Ready `10:2`,
04 Conversation · I speak `10:125`, 05 Conversation · Guest replies `10:292`, 06 Fix a word `12:335`,
07 Languages · mine `12:474`, 08 Languages · guest `12:623`, 09 Push to talk `13:634`, 10 Handheld `13:784`,
11 History `14:977`, 12 Saved conversation `14:1080`, 13 Settings `14:1195`.

Android screens (412×915): A1 Conversation · I speak `15:2`, A2 Fix a word `15:171`, A3 History `15:307`.
Android screens that were not drawn follow the iOS screen of the same name with the Android status bar
(`9:221`), gesture bar (`9:224`) and system back behaviour.

Components: Wordmark Arabic `3:3`, Wordmark Latin `3:7`, Symbol `3:15`, App Icon `3:16`; 25 icons `Icon/<name>`
on board `5:13` (mic, pause, play, speaker, speaker-off, chevron-down, chevron-left, chevron-right, history, settings,
close, search, copy, share, check, edit, replay, trash, plus, more, layout-facing, layout-handheld, press, lock,
wifi-off); Marker `5:137`; Chip/Language `6:25`; Button/Icon `6:38`; Button `6:48`; Toggle `6:51` / `6:54`;
Segmented `6:68`; Utterance `6:142`; Seam `6:308` (Idle, Me, Guest, Paused, Off); Status `9:72`;
Button/Talk `9:103`; Button/Listen `9:128`; Chip/Choice `9:135`; Sheet/Handle `9:137`; Row/Session `9:147`;
Row/Setting `9:163`; Row/Language `9:184`; Field/Search `9:192`; Nav/Bar `9:211`; Exchange `11:146`;
Row/Language Native `11:156`.

## 9. Measured targets

On a good connection, median, measured by the engine's `timing` events (not yet measured — these are targets):
heard text no more than 500 ms behind speech; first translated text within 1000 ms of the end of speech;
first audio within 1500 ms of the end of speech.

## 10. Vendor facts checked on 2026-12-15

Translation and word alternatives default to Gemini; Claude stays selectable with `TRANSLATION_VENDOR=claude`.
Speech-to-text defaults to ElevenLabs; Soniox stays selectable with `STT_VENDOR=soniox`.

- Soniox real-time (official examples repository `soniox/soniox_examples`): `wss://stt-rt.soniox.com/transcribe-websocket`,
  `Authorization: Bearer <key>`, first frame a JSON config (`model`, `audio_format:"pcm_s16le"`, `sample_rate`,
  `num_channels`, `language_hints`, `enable_language_identification`, `enable_endpoint_detection`), then binary audio,
  empty text frame to end; responses carry `tokens[{text,is_final,language,…}]`, an `<end>` token at an endpoint,
  `finished`, `error_code`/`error_message`; `{"type":"keepalive"}` keeps an idle stream open. The examples use model
  `stt-rt-v5`. Not confirmed first-hand: the per-token `confidence` field and the manual `{"type":"finalize"}` message
  (Plan 01, Task 12 checks both against the live service).
- ElevenLabs (official docs): `POST https://api.elevenlabs.io/v1/text-to-speech/{voice_id}/stream?output_format=pcm_24000`,
  header `xi-api-key`, body `text`, `model_id`, `language_code`, `voice_settings.speed`, `previous_text`. Their docs say
  the HTTP stream is the better choice than the WebSocket when the whole text is known, which is our case (one sentence
  at a time). Low-latency models listed: `eleven_v4_turbo` (90+ languages) and `eleven_flash_v2_5` (32 languages,
  including `ar` and `tr`).
- Claude: `@anthropic-ai/sdk`, streamed Messages API. Default model `claude-opus-5-5` at `effort: "low"`; thinking
  cannot be switched off on that model, so the latency of the first word is measured in Plan 01, Task 12 before the
  model is fixed.
- Gemini (vendor change, 2026-12-15; measured with the owner's key from the owner's server): `@google/genai`, newest
  stable 3.9.0 (Node ≥ 22). `gemini-3.5-flash-lite` accepts `thinkingConfig: { thinkingLevel: "MINIMAL" }` (0 thought
  tokens) and `"LOW"`, and refuses `thinkingBudget: 0` with HTTP 400; `gemini-3.8-flash` refuses `MINIMAL`, so the level
  is a setting and no thinking budget is ever sent. `BLOCK_NONE` on harassment, hate speech, sexually explicit and
  dangerous content, and `responseMimeType: "application/json"` with a plain JSON Schema in `responseJsonSchema`, were
  accepted by `gemini-3.1-flash-lite` and `gemini-3.5-flash-lite` (the JSON parsed). With our system prompt and one
  earlier exchange the lite models sometimes put `⟦ ⟧` around a word the source did not mark; they kept the pair
  correctly when the source had one. Streaming (`:streamGenerateContent`) gives text in `candidates[0].content.parts[]`;
  a part with `thought: true` is not translation text; the last chunk carries `finishReason` and `usageMetadata`; a
  blocked prompt comes back with `promptFeedback.blockReason` and no candidates. Errors: 429 `RESOURCE_EXHAUSTED` (rate
  limit), 503 `UNAVAILABLE` (model overloaded), 400 `INVALID_ARGUMENT`, 404 `NOT_FOUND`. The SDK's `abortSignal` is
  client-side only: an aborted request is still billed. The SDK's `automaticContinuation` (default on) resends a request
  that ends with finish reason `CONTINUATION`, each time with its own timeout, retry and bill; the engine turns it off,
  so one utterance is one request and `CONTINUATION` counts as a failure.
- Gemini, deployed model (2026-12-17, measured with the owner's paid key; `docs/reports/2026-12-17-tr-ar-diagnosis.md`):
  `gemini-3.8-flash` at `low`. It gave 0 broken words in 36 outputs against 9 in 54 for flash-lite, first text in 1.68 s
  median and 2.39 s at the 90th percentile, and 2 of 36 requests stalled 8.6 s and 13.1 s, which the 2500 ms fallback
  caps. The word alternatives stay on the fast model.
- ElevenLabs realtime speech-to-text (vendor change, measured 2026-12-15 with the owner's key from the owner's server,
  six probes): `wss://api.elevenlabs.io/v1/speech-to-text/realtime`, header `xi-api-key`, everything else in the query
  string (`model_id`, default `scribe_v3_live`). TLS and upgrade take 185–290 ms; the server then sends `session_started`
  at once. Audio goes up as JSON text frames `{"message_type":"input_audio_chunk","audio_base_64":…,"commit":false,
  "sample_rate":16000}` of PCM s16le 16 kHz mono; 40 ms frames work, and buffered audio sent with no pacing works (56
  messages back to back; one message of 7.7 s). `partial_transcript` carries the whole uncommitted hypothesis every
  ~0.2–0.6 s, revised freely, with no language and no confidence; a spurious first partial is common and is withdrawn
  later. With `include_timestamps=true` every commit arrives twice, 0–20 ms apart, in either order:
  `committed_transcript` and `committed_transcript_with_timestamps`, whose `words` items (`type` `word` or `spacing`,
  `start`, `end`, `logprob`, …) concatenate to its `text`; `start`/`end` are seconds of that connection's audio. With
  `commit_strategy=vad` and `vad_silence_threshold_secs=0.8` a commit arrives once 1.1–1.3 s of audio have been sent
  past the last word's end; with no pause the vendor commits by itself at ~35 s of uncommitted audio, at a word
  boundary; with no speech it sends an empty commit every ~35 s. `"commit":true` is answered in ~0.15–0.25 s, but with
  less than 0.3 s of uncommitted audio the vendor answers `commit_throttled` and closes the session; one message of
  0.4 s of zero PCM with `"commit":true` was always safe, answered by a commit (an empty one when there was nothing to
  commit). Our own commit in the middle of speech damaged words in every run, so the engine never sends one.
  Measured 2026-12-22: the vendor can show a correct partial and then send an empty commit (8–13 of 30 short replies
  through the engine, most often on a link that heard more than about 5 s of silence first); the same audio on a new
  link returned the words in 148 of 148 tries, in about 0.5 s. So an empty commit that follows a non-empty partial is
  answered once by a second try: the speech in the link's last 8 s of audio, from 1.5 s before it began (found by
  level: frames of 20 ms, voiced at −40 dBFS and a tenth of the loudest, a gap of 700 ms ends the stretch, fewer than 5
  voiced frames are a click), goes to a new link with silence after it, 0.6 s more than `STT_SILENCE_MS` and 1 s at
  least (1.4 s by default); when speech has started again before the empty commit arrives (less than 700 ms without
  speech at the end), the stretch before it is the one retried, up to 300 ms before the newer speech, and that newer
  speech (its last 5 s at most) goes to the microphone's new link; when no stretch ended before it, the speech is still
  running and there is no second try (after a push-to-talk release the last stretch is always the one retried); the
  retry link's first commit, empty or not, is the utterance's, its empty partials are not passed on, and tokens of
  newer links wait for it. A second try that fails or takes more than 4 s gives the empty commit it replaced. Words
  spoken before the link's last 8 s that had not gone out as early sentences are lost with an empty commit, as they
  were before. In push-to-talk an utterance whose tokens wait behind a second try takes the side that is pressed when
  they are delivered (a known limit). `STT_SECOND_TRY=off` turns it off. One log line `stt_second_try` (duration,
  bytes, result) is written for each, and one line `stt_empty_commit` (reason `off`, `no_speech`, `still_running` or
  `already_tried`) for an empty commit after a partial that gets none. A connection that receives nothing is closed
  after ~15 s (close 1000); 100 ms of zero PCM every 10 s keeps it open, and 150 s of silence or room noise invents no
  speech. A refused key still upgrades (101), then sends `auth_error` and closes 1000; an unknown model sends
  `invalid_request` and closes 1008; every error is `{"message_type":<type>,"error":<text>}` (also `quota_exceeded`,
  `commit_throttled`, `unaccepted_terms`, `rate_limited`, `chunk_size_exceeded`, `insufficient_audio_activity`,
  `transcriber_error`, `input_error`, `session_time_limit_exceeded`). On one continuous connection a short Turkish
  sentence after an Arabic one was mangled (10 of 12 runs); on a new connection per sentence it was right every time
  (60 of 60), so the engine opens a new connection per utterance; billing follows audio seconds only, and 70
  connections in 2 minutes were accepted. A new connection that starts from the audio right after the last committed
  word (replayed as one burst) lost, added and changed no word over a 75 s Arabic text on 4 connections. `exp(logprob)`
  is 0.35–0.76 for correct words and 0.01–0.25 for garbled ones (hence `FLAG_CONFIDENCE` 0.3 for this vendor). Arabic
  comes back in Arabic script, Turkish and English in Latin script; the per-commit `language_code` is null or wrong, so
  the engine takes each word's language from its script. Known limits: (a) in automatic mode the commit alone takes
  ~0.8 s of silence, so the first translated text comes ~0.3–0.5 s later than the 1000 ms target; push-to-talk meets
  it; (b) speech with no 0.8 s pause gives its sentences as they complete (about 1.5 s after each, measured
  2026-12-22); only its last sentence waits for the pause, or for ~35 s when the vendor commits by itself, and speech
  that began while the app was speaking waits for it whole; (c) a reply that starts less than 0.8 s after the other
  speaker stays on the same connection and the same commit; its sentences still come out one by one, each to its
  speaker, while the running text keeps agreeing with what went out; in quick one-word turns it often stops agreeing (a
  greeting whose script flips), and the rest of the exchange then waits for the commit (6 of 32 recorded timelines,
  7–10 s); (d) a commit that arrives between a release and the answer to its finalize ends that link, so speech that
  restarted in that fraction of a second is lost.
