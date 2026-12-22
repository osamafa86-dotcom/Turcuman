# Turns and Echo Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In the engine's open-microphone mode, give each speaker's turn its own utterance in the right direction when the recogniser hands several turns over in one piece, stop the app's own spoken translation from being merged into a turn or translated back, and log enough (counts and codes only) to see what the owner's phone really sends.

**Architecture:** Three engine-only changes, no wire-protocol change, so the installed apps need no update. (1) The segmenter cuts a finished utterance into runs of sentences by language. (2) The echo guard compares digits loosely and removes echoed sentences from the start and end of a heard text; a cut-off piece is tested by its parent's open time. (3) The session logs language, speaker and playback overlap per final, and the level of the audio it received.

**Tech Stack:** Node 22, TypeScript, vitest. Engine only (`engine/`).

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 Engine behaviour: Speaker, Utterance boundaries, Echo, Limits). Evidence: `docs/reports/2026-12-22-language-overlap-diagnosis.md`.

## Global Constraints

- No change to the client/server messages (`engine/src/protocol.ts` stays as it is): the installed iPhone and Android apps must keep working unchanged.
- The engine never logs transcript text or audio. New log fields are counts, durations, booleans and codes (`ar`, `tr`, `me`, `guest`) only.
- No secrets in any file. No personal data.
- Push-to-talk behaviour does not change: a pressed side decides the speaker, and nothing is split.
- A one-sentence utterance, the common case, must come out exactly as today: same id, same text, same flags, no new field.
- Run before every commit, from `engine/`: `npx vitest run` and `npx tsc --noEmit -p .` Both clean.
- Every commit message ends with these two lines:
  `Co-Authored-By: Claude Fable 5.2 <noreply@anthropic.com>`
  `Claude-Session: https://claude.ai/code/session_01HY7py4mvkRbaDb3wMWqvGH`
- Do not push. Do not touch `ios/`, `android/`, `design/` or `deploy/`.

## Review Focus

1. A commit in which no sentence has a language (only «Alo», only digits): one utterance, decided as today (script majority, then the previous speaker).
2. A heard text that did not open inside any playback window: `trim` returns the whole range and does no sentence work.
3. A flag that points into a removed start or end is dropped; a flag in the kept part moves with it, and `fix` / `keep` still find it.
4. A piece whose parent is unknown to the session (never opened, or from an older segmenter): its open time is now; nothing throws.
5. An echoed sentence of one or two words at the start or end is removed only when it is the whole spoken text or its last sentence (the existing rule for short heard texts).

---

### Task 1: The segmenter gives each turn in a commit its own utterance

**Files:**
- Modify: `engine/src/segment/segmenter.ts`
- Test: `engine/test/segmenter.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 "Utterance boundaries")

**Interfaces:**
- Produces (Task 2 consumes it):
  ```ts
  export type SegEvent =
    | { kind: "partial"; id: string; who: Who; lang: Lang; text: string; splitFrom?: string }
    | { kind: "final"; id: string; who: Who; lang: Lang; text: string; flags: Flag[]; splitFrom?: string }
    | { kind: "dropped"; id: string; reason: "noise" };
  ```
  `splitFrom` is the segmenter id of the utterance this one was cut from: the remainder of a word-switch split, or a later group of a sentence-group split. When that utterance was itself cut from another, it is the first one's id. The key is absent (not `undefined`) on every other event.

**The rule (measured: one commit held up to nine turns; the word-switch split needs two consecutive words, so one-word turns stayed in the other language's utterance):**

When an utterance ends with final tokens and no speaker is forced:
1. Read its final tokens as sentences. A sentence ends at a final token whose text, trimmed at the end, ends in one of `. ? ! ؟ …`. Tokens after the last such token form a last sentence.
2. A sentence's language is the pair language carrying most of its characters (the existing `decide` over that sentence's tokens), or none on a tie or when nothing is tagged. A sentence whose words, by `normalizeForCompare`, are all `alo` or `الو` has none: Arabic «ألو» comes back written «Alo».
3. Group consecutive sentences. A sentence with no language joins the group before it; when it is first, it joins the group after it. A sentence whose language differs from its group's language starts a new group.
4. Each group is one `final`, in order. The first keeps the utterance's id. Each next one takes the next id (`u${++counter}`) and carries `splitFrom`. Speaker and language of a group: the existing `attribute` over the group's tokens. Flags: the existing `flags` over the group's tokens, positions in the group's own text. `prevWho` ends as the last group's speaker.
5. An utterance whose whole text has no letters is `dropped{noise}` as today. With one group, the output is exactly today's.

The remainder of a word-switch split (`switchIndex`) also carries `splitFrom` on its partials and its final.

- [ ] **Step 1: Write the failing tests** in `engine/test/segmenter.test.ts`. Add a helper that turns a sentence into final tokens: split on spaces, every word after the first with one leading space, language `"ar"` for a word with Arabic letters, `"tr"` for a word with Latin letters, and no language for a word with no letters (as the recogniser connector tags them).

  ```ts
  test("one commit with turns of both languages becomes one utterance per turn", …)
  // tokens of «Merhaba, ben ev sahibiyim. Yarın sabah daireye bakmaya gelebilir miyim? تمام. Tamam. شكرًا. Teşekkürler. نعم. Evet.» + endpoint
  // → finals, in order:
  //   u1 guest/tr «Merhaba, ben ev sahibiyim. Yarın sabah daireye bakmaya gelebilir miyim?»  (no splitFrom key)
  //   u2 me/ar «تمام.»  u3 guest/tr «Tamam.»  u4 me/ar «شكرًا.»  u5 guest/tr «Teşekkürler.»  u6 me/ar «نعم.»  u7 guest/tr «Evet.»
  //   u2…u7 each with splitFrom: "u1"

  test("sentences of one language stay one utterance, exactly as before", …)
  // «Kirayı her ayın beşinde ödemeniz lazım. Geç kalırsanız lütfen önceden haber verin.» → toEqual one final u1 guest/tr, whole text, flags [] — and `"splitFrom" in event` is false

  test("a sentence that is only «Alo» takes its neighbours' language", …)
  // «السلام عليكم. Alo. ما فهمت عليك منيح.» → one final me/ar with the whole text
  // «ألو. Merhaba, ben geldim.» → one final guest/tr with the whole text

  test("an utterance that is only «Alo» is decided by script, as before", …)
  // «Alo.» → one final guest/tr

  test("a sentence with no letters joins the one before it", …)
  // «Fiyatı şu. 250. تمام.» → u1 guest/tr «Fiyatı şu. 250.», u2 me/ar «تمام.»

  test("push-to-talk never splits", …)
  // forceWho("me"), then «تمام. Tamam. Evet.» → one final me/ar

  test("flags after a split are positions in the piece's own text", …)
  // «Merhaba. ممكن أشوفه اليوم؟» with confidence 0.3 on « أشوفه» (flagConfidence 0.6) → u2 me/ar text «ممكن أشوفه اليوم؟», flags [{ n: 0, start: 5, end: 10 }]

  test("the previous speaker is the last piece's", …)
  // «تمام. Evet.» then a second commit of one untagged word, `tok("Hmm.", undefined)` → the second commit's final is guest/tr

  test("the remainder of a word-switch split names the utterance it came from", …)
  // «مرحبا كيف حالك Merhaba nasılsın» pushed as finals with no endpoint: u1 final me/ar «مرحبا كيف حالك», then a partial for u2 with splitFrom "u1"; after the endpoint, u2's final has splitFrom "u1"
  ```

- [ ] **Step 2: Run them and see them fail**

  Run: `cd engine && npx vitest run test/segmenter.test.ts`
  Expected: the new tests fail (one final where several are expected; no `splitFrom`).

- [ ] **Step 3: Implement the rule in `engine/src/segment/segmenter.ts`.** `close` returns `SegEvent[]`; every caller spreads it. `Open` gains `from: string | null` (set by `openNew` for a word-switch remainder; `cut` keeps the parent's). Grouping runs only when `tail` is empty and `open.forced` is null. Import `normalizeForCompare` from `../text/normalize.js`.

- [ ] **Step 4: Run the whole suite**

  Run: `cd engine && npx vitest run && npx tsc --noEmit -p .`
  Expected: all pass. Existing segmenter and session tests change only where a word-switch remainder now carries `splitFrom`.

- [ ] **Step 5: Update the spec.** In §4 "Utterance boundaries", after the sentence that ends "…otherwise after the last final token).", add:

  > When an utterance ends this way in automatic mode, its final tokens are read as sentences (a sentence ends at a final token ending in `. ? ! ؟ …`). Each sentence has the language carrying most of its characters, or none; a sentence that is only the word «alo» (also written «ألو») has none. Consecutive sentences form groups: a sentence with no language joins the group before it (the one after it, when it is first), and a sentence in the other language starts a new group. Each group is its own utterance, in order: the first keeps the id and each next one takes the next id. A recogniser commit that holds several quick turns therefore gives one utterance per turn.

- [ ] **Step 6: Commit**

  ```bash
  git add engine/src/segment/segmenter.ts engine/test/segmenter.test.ts docs/superpowers/specs/2026-12-15-tercuman-v1-design.md
  git commit -m "engine: each turn inside one recogniser commit becomes its own utterance"
  ```

---

### Task 2: The echo guard cuts echoed sentences off a turn and reads digits loosely

**Files:**
- Modify: `engine/src/echo/guard.ts`, `engine/src/text/sentences.ts`, `engine/src/session/session.ts`, `engine/src/session/utterances.ts`
- Test: `engine/test/echo.test.ts`, `engine/test/text.test.ts`, `engine/test/session.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 "Echo")

**Interfaces:**
- Consumes: `SegEvent.splitFrom` from Task 1.
- Produces:
  ```ts
  // engine/src/text/sentences.ts
  /** Each sentence of `text` as `[start, end)` in UTF-16 units, without the whitespace between sentences. A sentence ends at `. ? ! ؟ …` followed by whitespace or the end of the text. */
  export function sentenceSpans(text: string): { start: number; end: number }[]

  // engine/src/echo/guard.ts, on EchoGuard
  /** The part of `text` that is not the app's own speech, as `[start, end)` in UTF-16 units; `start === end` when all of it is echo. */
  trim(lang: Lang, text: string, openedAt: number): { start: number; end: number }

  // engine/src/session/utterances.ts, on Utterances
  /** The session id already given to a segmenter id, or undefined. Never allocates. */
  known(segId: string): string | undefined
  ```
  `isEcho` stays, and must agree with `trim` (`isEcho` is true exactly when the range is empty).

**The rules (measured: 15 finals had echo merged into a real turn, 8 pure echoes were translated back, and three checks missed):**

1. **Digits.** After `normalizeForCompare`, a run of consecutive words made only of digits (`/^\p{N}+$/u`) becomes one word, on both the heard and the spoken side, and that word equals any one word of the other side. Measured miss: spoken «… saat onda sendeyim …», heard «… saat 10.00'da sendeyim …».
2. **Sentences at the edges.** `trim` first tests the whole text as `isEcho` does. If it is not echo, the text has more than one sentence, and `openedAt` is inside a window of an entry in `lang`: remove the longest run of sentences at the start that is echo, then the longest run at the end of what is left that is echo. A run is tested like a whole heard text, with the same window and the same short-text rule (one or two words: the whole spoken text or its last sentence). The kept range starts at the first kept sentence's first character and ends after the last kept sentence's last character.
3. **Pieces.** In `Session.onSegEvent`, a new utterance whose event has `splitFrom` takes the open time of that utterance when the session knows it (`utts.known` then `utts.get`), else now.
4. **In the session.** A final whose kept range is empty, or whose kept text has no letters, is `dropped{echo}` as today. Otherwise the kept text is the utterance's text: the `final` message, the translator and the conversation context get it. Flags inside the kept range move by `-start`; others are dropped. When something was removed, one log line `echo_trimmed` with `id`, `head` (characters removed at the start) and `tail`.

- [ ] **Step 1: Write the failing tests.**

  `engine/test/text.test.ts`:
  ```ts
  test("sentenceSpans gives each sentence's place in the text", …)
  // «Tamam. Yarın saat 10.00'da gel!  Olur mu?» → three spans whose slices are «Tamam.», «Yarın saat 10.00'da gel!», «Olur mu?»
  // «no end mark» → one span, the whole text; «» → []
  ```

  `engine/test/echo.test.ts` (use the file's existing helpers for a guard, `speaking`, `spoke`, `playback` and the clock):
  ```ts
  test("a time written in digits is still echo", …)
  // spoken tr «Tamam, yarın saat onda sendeyim inşallah.», heard inside the window «Tamam, yarın saat 10.00'da sendeyim inşallah.» → isEcho true
  test("digits do not make a different sentence echo", …)
  // same spoken text, heard «Yarın saat 10.00'da toplantım var, gelemem.» → isEcho false
  test("echo at the start is cut off and the reply stays", …)
  // heard «Tamam, yarın saat onda sendeyim inşallah. Faturayı bu hafta ödemeniz gerekiyor.» → text.slice(start, end) === «Faturayı bu hafta ödemeniz gerekiyor.»
  test("echo at the end is cut off", …)
  // heard «Faturayı bu hafta ödemeniz gerekiyor. Tamam, yarın saat onda sendeyim inşallah.» → slice === «Faturayı bu hafta ödemeniz gerekiyor.»
  test("only the end of the spoken text came back, then the reply", …)
  // spoken ar «حسناً، سأكون عندك غداً الساعة العاشرة إن شاء الله.», heard «عندك غداً الساعة العاشرة إن شاء الله. طيب، بستناك.» → slice === «طيب، بستناك.»
  test("a short sentence at the edge is cut only when it is the whole spoken text or its last sentence", …)
  // spoken «Tamam.», heard «Tamam. Peki, yarın görüşürüz.» → slice === «Peki, yarın görüşürüz.»
  // spoken «Tamam, yarın saat onda sendeyim.», heard «Tamam. Peki, yarın görüşürüz.» → the whole text is kept
  test("a text with no echo, and a text outside the window, are kept whole", …)
  // → { start: 0, end: text.length } in both cases
  test("all echo gives an empty range, and isEcho agrees", …)
  ```

  `engine/test/session.test.ts` (use the file's existing fakes and its way of driving tokens, playback reports and the clock):
  ```ts
  test("echo sentences at the start of a turn are removed before it is translated", …)
  // u1 (guest, tr) is translated to Arabic X and X is playing; a commit opens during playback:
  // «<X>. طيب، بستناك.» with confidence under the flag threshold on «بستناك»
  // → the `final` message text is «طيب، بستناك.», its flag positions fit that text, the translator is called with it,
  //   and the log has one `echo_trimmed` with head > 0 and tail 0
  test("a piece split from a turn is echo-tested by the turn's open time", …)
  // X (Arabic) is playing; an utterance opens during playback; the clock moves past the window's end plus the tail and its 5 s keep;
  // the commit is «Faturayı bu hafta ödemeniz gerekiyor. <X>.» → one `final` guest/tr for the Turkish sentence, and `dropped{echo}` for the Arabic piece
  ```
  If the 5 s keep makes the second test impossible to stage as written, move the clock past the window's end plus the tail but inside the keep, and assert the same outcome: the point is that the piece is tested by the parent's open time, which is inside the window, not by the time of the commit, which is outside it.

- [ ] **Step 2: Run them and see them fail**

  Run: `cd engine && npx vitest run test/echo.test.ts test/text.test.ts test/session.test.ts`
  Expected: the new tests fail (`trim` and `sentenceSpans` do not exist; the digits case is not echo; the merged turn is translated whole).

- [ ] **Step 3: Implement** `sentenceSpans`, the digit rule and `trim` in the guard, `Utterances.known`, and the session changes of rules 3 and 4.

- [ ] **Step 4: Run the whole suite**

  Run: `cd engine && npx vitest run && npx tsc --noEmit -p .`
  Expected: all pass.

- [ ] **Step 5: Update the spec.** In §4 "Echo", before the sentence "The apps additionally use the platform echo canceller.", add:

  > Digits are compared loosely: a run of words made only of digits counts as one word that matches any one word of the other text (a time spoken «onda» comes back written «10.00'da»). A heard text that is not echo as a whole, but began in X's window and has more than one sentence, loses the longest run of sentences at its start that is echo by the same rules, then the longest such run at its end; what is left is the utterance, and an utterance with nothing left is `dropped{echo}`. An utterance cut off another one (a language switch, or a group of sentences) is tested by the time the first one began.

- [ ] **Step 6: Commit**

  ```bash
  git add engine/src engine/test docs/superpowers/specs/2026-12-15-tercuman-v1-design.md
  git commit -m "engine: echo is cut off the start and end of a turn; digits compare loosely; split pieces keep their open time"
  ```

---

### Task 3: The log says who spoke, in which language, and what the phone sent

**Files:**
- Modify: `engine/src/session/session.ts`, `engine/src/echo/guard.ts`
- Test: `engine/test/session.test.ts`, `engine/test/echo.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 "Limits", the sentence about the log)

**Interfaces:**
- Consumes: the session and guard as Task 2 left them.
- Produces:
  ```ts
  // EchoGuard
  /** True when `at` is inside the window of any remembered spoken text, in any language. */
  playing(at: number): boolean
  ```

**The log lines (counts, durations, booleans and codes only; never text):**

| Event | Fields |
|---|---|
| `hello` | `guest` (`tr`/`en`), `mode` (`auto`/`ptt`), `speak` (boolean), `voice` (the voice kind), `rate` |
| `final` | as today, plus `lang`, `who`, `words` (count of whitespace-separated words of the utterance's text), `play` (the utterance opened while the app was speaking: `echo.playing(openedAt)`), `split` (its event had `splitFrom`) |
| `dropped` | as today, plus `play` and `ms` (now minus its open time; 0 when it never opened) |
| `audio_in` | once, when a greeted session ends, before `end`: `s` (seconds of valid audio received, one decimal), `activeS` (seconds of frames whose peak is at least −40 dBFS, i.e. an absolute sample value of 328 or more, one decimal), `peakDb` (the loudest sample in dBFS, a whole number, −96 when everything was zero) |

Audio is counted in `onAudio` for every frame that passes the frame checks, also while paused or between presses: the line says what the phone sent.

- [ ] **Step 1: Write the failing tests** in `engine/test/session.test.ts` and `engine/test/echo.test.ts`:

  ```ts
  test("playing is true inside any window, whatever the language", …)            // echo.test.ts
  test("hello logs the pair's guest language, the mode and the voice", …)
  // hello { guest: "tr", mode: "auto", speak: true, voice: "calm", rate: 1 } → log("hello", { guest: "tr", mode: "auto", speak: true, voice: "man-calm", rate: 1 })
  test("a final logs its language, speaker, word count and whether the app was speaking", …)
  // a guest final «Merhaba, ben geldim.» outside playback → log("final", objectContaining({ lang: "tr", who: "guest", words: 3, play: false, split: false }))
  // a final that opened during playback and is not echo → play: true
  test("a dropped utterance logs how long it was open and whether the app was speaking", …)
  test("the session's end logs the audio it received", …)
  // two 1280-byte frames of zeros and one 1280-byte frame whose samples are all 3277 (−20 dBFS) → log("audio_in", { s: 0.1, activeS: 0, peakDb: -20 }) before log("end", …)
  // (three frames are 0.12 s, logged as 0.1; the one loud frame is 0.04 s, logged as 0)
  test("no log line carries the utterance's text", …)
  // run a short exchange and assert that no logged field value contains any word of the heard or translated text
  ```

- [ ] **Step 2: Run them and see them fail**

  Run: `cd engine && npx vitest run test/session.test.ts test/echo.test.ts`
  Expected: the new tests fail (fields missing, no `audio_in`).

- [ ] **Step 3: Implement** `EchoGuard.playing`, the fields, and the audio counters.

- [ ] **Step 4: Run the whole suite**

  Run: `cd engine && npx vitest run && npx tsc --noEmit -p .`
  Expected: all pass.

- [ ] **Step 5: Update the spec.** In §4 "Limits", after "The engine stores nothing and never logs transcript text or audio.", add:

  > What it logs about an utterance is its id, sizes, times and codes: for a final its language, speaker and word count, whether it began while the app was speaking and whether it was cut off another utterance; for a dropped one the reason and how long it was open. When a session ends it logs how many seconds of audio it received, how many of them were above −40 dBFS, and the peak level.

- [ ] **Step 6: Commit**

  ```bash
  git add engine/src engine/test docs/superpowers/specs/2026-12-15-tercuman-v1-design.md
  git commit -m "engine: the log names each final's language and speaker and the level of the audio received"
  ```

---

## Rulings made while writing this plan (controller's calls, not the owner's words)

- **Only «alo» is neutral.** «Tamam» and «Merhaba» are decided by script. On a fresh connection both were written in the right script every time; only Arabic «ألو» came back as «Alo» (10 of 10). If wrong: inside a merged commit a Turkish «Merhaba» written in Arabic stays in the Arabic utterance (2 of 10 turns in the measured replay).
- **No commit of our own in the middle of speech.** The spec records that it damaged words in every run. So this plan does not shorten the wait for the first text when two people leave no 0.8 s pause; it only puts each turn in the right direction once the commit arrives. If wrong: nothing; the delay is a separate change (early sentences from stable partials), to be measured first.
- **Echo is cut by sentences, not by words.** The recogniser put a full stop between the echo and the reply in the measured cases. If wrong: an echo with no stop before the reply stays merged, as today.
- **A cut-off piece takes its parent's open time, not its own word's time.** The tokens carry no time. If wrong: a real reply in the translation's language that follows an echo inside one commit is tested inside the window; it is still kept unless its words match the spoken text.
- **No half-duplex and no stop at playback end in this plan.** Whether the owner's phone lets echo through, and how often people speak over the app, is what Task 3's log fields are for.

## After the tasks

1. Final whole-branch review, one fix wave, one scoped re-review.
2. Merge to `main`.
3. Deploy through the infrastructure repository's deployment task (`git show 1079b2d:deploy/ops/task.sh`, with a header line for this run and the `listening` check pattern corrected).
4. Run the measurement's scenarios again on the live engine (quick turns at 0.3 s and 0.6 s, echo at −20 and −12 dB, alternating turns) and compare with `docs/reports/2026-12-22-language-overlap-diagnosis.md`: turns in the right direction, echo merged, echo translated back.
5. Tell the owner in Arabic what changed, and ask for one short scripted test on the phone so the new log fields can be read.
