# Second Try and Early Sentences Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stop losing speech that the recogniser heard correctly and then answered with an empty commit, and bring each finished sentence out about 1.5 s after it was said instead of only at the next 0.8 s pause.

**Architecture:** Engine only, no wire-protocol change. (1) The ElevenLabs stream answers an empty commit that follows a real partial by sending the same speech once more on a fresh link, and the session logs it. (2) The segmenter keeps an utterance made only of digits. (3) The segmenter sends out a complete sentence of the partial hypothesis as a final once two more words follow it and it has not changed for 900 ms, and later strips those words from the head of the vendor's commit. (4) Settings, wiring, log field and spec for (3).

**Tech Stack:** Node 22, TypeScript, vitest, `ws`. Engine only (`engine/`).

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 Engine behaviour; the ElevenLabs vendor note near the end). Evidence: `docs/reports/2026-12-22-early-sentences-and-withdrawals.md`. Recorded recogniser timelines: `engine/test/fixtures/stt-timelines/*.json` (32 files).

## Global Constraints

- No change to the client/server messages (`engine/src/protocol.ts` stays as it is): the installed apps keep working unchanged.
- The engine never sends a commit of its own in the middle of speech (it damaged words in every measured run).
- The engine never logs transcript text or audio. New log fields are counts, durations, booleans and codes only.
- No secrets in any file. No personal data. The fixture files hold synthetic test sentences only.
- Push-to-talk keeps its meaning: a pressed side decides the speaker, and no sentence goes out before the release.
- Each new behaviour has a setting that turns it off and gives today's behaviour back.
- Run before every commit, from `engine/`: `npx vitest run` and `npx tsc --noEmit -p .` Both clean.
- Every commit message ends with a `Co-Authored-By:` line as your own instructions give it and the line
  `Claude-Session: https://claude.ai/code/session_01HY7py4mvkRbaDb3wMWqvGH`
- Do not push. Do not touch `ios/`, `android/`, `design/` or `deploy/`.

## Review Focus

1. A second try must never end the session: a retry link that fails, times out or answers empty gives the endpoint that today's code gives, and nothing else.
2. Order: speech that arrives while a second try is under way must come out after the recovered utterance, never before it and never twice.
3. An early sentence must never be said twice: when the commit arrives, the words already sent are removed from its head even when the commit changed, dropped or added a word.
4. A partial that shrinks, swings between a long and a short version, or loses its head after a sentence went out early must not produce a `dropped{noise}` for the rest, nor a new utterance per swing.
5. With every new setting off, the token-for-token behaviour of the stream and the segmenter is today's (the existing tests pass unchanged).

---

### Task 1: A second try for speech the recogniser answered with an empty commit

**Files:**
- Create: `engine/src/stt/speech-span.ts`
- Modify: `engine/src/stt/elevenlabs.ts`, `engine/src/stt/types.ts`, `engine/src/session/recogniser.ts`, `engine/src/session/session.ts`, `engine/src/config.ts`, `engine/.env.example`
- Test: `engine/test/speech-span.test.ts` (new), `engine/test/stt-elevenlabs.test.ts`, `engine/test/config.test.ts`, `engine/test/session.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (the ElevenLabs vendor note)

**Measured:** the vendor shows a correct partial and then sends an EMPTY commit; the engine drops the utterance as noise. Through the live engine this lost 8 of 30, 13 of 30 and 5 of 30 short replies and a whole sentence 9 of 11 times. The same audio on a new link returned the right words in 148 of 148 tries (recogniser alone) and 87 of 88 (spans of 1.9–5.3 s from the engine), in about 0.5 s. Spans of 6.6–10 s that were mostly silence before the words returned text in only 5 of 28: the span must start close to the speech.

**Interfaces:**
- Produces:
  ```ts
  // engine/src/stt/speech-span.ts
  /**
   * The part of `pcm` (16 kHz, 16-bit little-endian, mono) to hear again: from 1.5 s before the last stretch of
   * speech to the end of `pcm`. Null when `pcm` holds no speech.
   */
  export function speechSpan(pcm: Buffer): Buffer | null

  // engine/src/stt/types.ts, on SttStream (optional, so other vendors need no change)
  /** Things worth a log line that are not errors: an event name and counts or codes, never text. */
  onNote?(cb: (event: string, fields: Record<string, string | number | boolean>) => void): void;

  // engine/src/config.ts, on Config
  sttSecondTry: "on" | "off";   // STT_SECOND_TRY, default "on", parsed with oneOf
  ```

**`speechSpan` rule:** frames of 20 ms (640 bytes; a shorter last frame is ignored). A frame's level is its largest absolute sample. `top` is the largest level. No speech when `top` < 328 (−40 dBFS). A frame is voiced when its level ≥ max(328, 0.1 × `top`). Take the last voiced frame and walk back: a voiced frame moves the start to itself; 700 ms of unvoiced frames in a row end the walk. No speech when that stretch holds fewer than 5 voiced frames. The result starts 48 000 bytes (1.5 s) before the stretch's start, or at the start of `pcm`, and runs to the end of `pcm`.

**Stream rule** (`ElevenLabsStream`):
1. A link's ring keeps its last 256 000 bytes (8 s) instead of 64 000. `Link` gets a method that returns the ring's bytes in order.
2. A slot remembers whether its link showed a non-empty partial since that link's last commit (`spoke`).
3. When a commit is EMPTY, the setting is `on`, the slot `spoke`, and the slot has not had a second try: take `speechSpan` of the link's ring. If it is null, do as today. Otherwise do not deliver the commit, and:
   - the slot keeps its place in `slots` and is marked as owing a commit, so newer links' tokens are held as they are for a retiring link;
   - its old link is finished; a new link is opened for the slot; when it opens it is sent the span plus 32 000 bytes (1 s) of zero PCM, in messages of at most `MAX_MESSAGE_BYTES`, and nothing more;
   - when the slot was the current link (automatic mode), a fresh current link is opened for the microphone at once, as `finalize()` does; the pending queue starts empty;
   - a timer of 4 000 ms starts.
4. The retry link's partials are delivered for the slot as usual. Its first commit, empty or not, is delivered and ends it (the existing branch for a slot that owes a commit), and held tokens drain.
5. If the retry link fails, or the timer fires first, the slot gets the endpoint token alone (what an empty commit delivers today), the link is terminated, and held tokens drain. The stream does NOT fail.
6. One note per second try: `stt_second_try` with `ms` (from the decision to its end), `bytes` (the span's length) and `result`: `text`, `empty`, `timeout` or `failed`.
7. The same applies to a retiring link (push-to-talk): its empty commit after a `spoke` gets one second try; no new current link is opened, since `finalize()` already opened one.
8. With `STT_SECOND_TRY=off` nothing of this happens.

**Session:** `Recogniser` registers `onNote` on a stream that has it and passes notes to a new hook; `Session` logs them with `this.log(event, fields)`.

- [ ] **Step 1: Write the failing tests.**

  `engine/test/speech-span.test.ts` (build PCM with a helper: silence = zeros, speech = a 300 Hz sine at amplitude 8000):
  ```ts
  test("silence has no speech", …)                       // 3 s of zeros → null; 3 s of a sine at amplitude 100 → null
  test("the span starts 1.5 s before the speech and runs to the end", …)
  // 4 s silence + 1 s speech + 1 s silence → length 112 000 bytes (3.5 s), equal to the buffer's last 112 000 bytes
  test("a short pause inside the speech stays inside the span", …)
  // 3 s silence + 0.5 s speech + 0.4 s silence + 0.5 s speech + 1 s silence → starts 1.5 s before the FIRST speech
  test("an earlier stretch more than 700 ms before is left out", …)
  // 0.5 s speech + 3 s silence + 0.5 s speech + 1 s silence → starts 1.5 s before the SECOND speech
  test("speech near the start of the buffer starts at the buffer's start", …)
  test("a click is not speech", …)                        // 3 s zeros with 40 ms of loud samples → null
  ```

  `engine/test/stt-elevenlabs.test.ts` (use the file's local vendor server and helpers; the fake vendor must be able to tell links apart by order of connection):
  ```ts
  test("an empty commit after a partial is tried once more on a new link, and the words come out", …)
  // link 1: audio with a speech burst (as in the helper above), a partial «Tamam.», then an empty commit
  // → a third connection (link 1 → the microphone's new link → the retry link, in whatever order the adapter opens them) receives audio whose total length is the span + 32 000 bytes;
  //   the retry link answers with a commit «Tamam.» → the stream delivers final tokens «Tamam.» and the endpoint, once; one note stt_second_try { result: "text" }
  test("audio that arrives during the second try comes out after the recovered words", …)
  // while the retry is open, the microphone's new link commits «Evet.» first → the listener gets «Tamam.» + endpoint, then «Evet.» + endpoint
  test("an empty answer, a failure and a timeout of the second try each give the endpoint alone and keep the stream alive", …)
  // three cases; in each: the listener gets exactly one endpoint for the utterance, onError is never called, later audio still flows; notes say empty / failed / timeout
  test("no second try without a partial, without speech in the ring, or twice for one utterance", …)
  test("a retiring link's empty commit after a partial gets its second try too", …)   // finalize(), then as above
  test("with the setting off an empty commit is delivered as before", …)
  ```
  `engine/test/config.test.ts`: `STT_SECOND_TRY` default `on`, `off`, and an invalid value.
  `engine/test/session.test.ts`: a stream whose `onNote` callback is called with `("stt_second_try", { ms: 480, bytes: 96000, result: "text" })` gives that log line.

- [ ] **Step 2: Run them and see them fail**

  Run: `cd engine && npx vitest run test/speech-span.test.ts test/stt-elevenlabs.test.ts test/config.test.ts test/session.test.ts`
  Expected: the new tests fail (no module, no setting, the empty commit is delivered at once).

- [ ] **Step 3: Implement** `speechSpan`, the ring size and reader, the slot's `spoke` and second-try state, the stream rule, `onNote`, the recogniser hook and the session's log line, the setting, and `.env.example` (one comment line and `STT_SECOND_TRY=on`).

- [ ] **Step 4: Run the whole suite**

  Run: `cd engine && npx vitest run && npx tsc --noEmit -p .`
  Expected: all pass.

- [ ] **Step 5: Update the spec.** In the ElevenLabs vendor note, after the sentence that ends "…so the engine never sends one.", add:

  > Measured 2026-12-22: the vendor can show a correct partial and then send an empty commit (8–13 of 30 short replies through the engine, most often on a link that heard more than about 5 s of silence first); the same audio on a new link returned the words in 148 of 148 tries, in about 0.5 s. So an empty commit that follows a non-empty partial is answered once by a second try: the speech in the link's last 8 s of audio, from 1.5 s before it began (found by level: frames of 20 ms, voiced at −40 dBFS and a tenth of the loudest, a gap of 700 ms ends the stretch), goes to a new link with 1 s of silence after it; that link's first commit, empty or not, is the utterance's, and tokens of newer links wait for it. A second try that fails or takes more than 4 s gives the empty commit it replaced. `STT_SECOND_TRY=off` turns it off. One log line `stt_second_try` (duration, bytes, result) is written for each.

- [ ] **Step 6: Commit**

  ```bash
  git add engine/src engine/test engine/.env.example docs/superpowers/specs/2026-12-15-tercuman-v1-design.md
  git commit -m "engine: speech answered with an empty commit is tried once more on a new link"
  ```

---

### Task 2: A number alone is speech

**Files:**
- Modify: `engine/src/text/normalize.ts`, `engine/src/segment/segmenter.ts`, `engine/src/session/session.ts`
- Test: `engine/test/text.test.ts`, `engine/test/segmenter.test.ts`, `engine/test/session.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 "Speaker" and "Utterance boundaries")

**Measured:** a correct commit «250.» is dropped as noise because it has no letter.

**Interfaces:**
- Produces: `export function hasSpeech(text: string): boolean` in `engine/src/text/normalize.ts`: true when the text has a letter or a digit in any script (`/[\p{L}\p{N}]/u`). `hasLetters` stays for its other callers.

**Rule:**
- The segmenter drops an utterance as noise only when its text has no letter and no digit.
- An utterance with digits and no letters has no language of its own. Its speaker is the one who did not speak last (`guest` when the previous speaker was `me`, `me` when it was `guest` or when nobody has spoken), because a number alone is an answer. Push-to-talk is unchanged: the pressed side decides.
- In the session, a final whose kept text (after the echo guard's cut) has no letter and no digit is `dropped{echo}`; a kept text of digits is kept.

- [ ] **Step 1: Write the failing tests.**
  ```ts
  // text.test.ts
  test("hasSpeech: letters or digits in any script", …)   // «250.» true, «٢٥٠» true, «Tamam» true, «…» false, «» false
  // segmenter.test.ts
  test("a number alone is an utterance of the other speaker", …)
  // «قديش الإيجار؟» + endpoint (me/ar), then «250.» + endpoint → final guest/tr «250.»
  // «Kira ne kadar?» + endpoint (guest/tr), then «250.» + endpoint → final me/ar «250.»
  // first utterance of a session «250.» → final me/ar
  test("punctuation alone is still noise", …)             // «…» → dropped{noise}
  test("push-to-talk gives a number to the pressed side", …)
  // session.test.ts
  test("a number alone is translated and spoken", …)      // the final «250.» reaches the translator
  ```

- [ ] **Step 2: Run them and see them fail** — `cd engine && npx vitest run test/text.test.ts test/segmenter.test.ts test/session.test.ts`; expected: «250.» is dropped as noise.

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run the whole suite** — `cd engine && npx vitest run && npx tsc --noEmit -p .`; all pass.

- [ ] **Step 5: Update the spec.** In "Utterance boundaries" replace "Text with no letters is `dropped{noise}`." with "Text with no letter and no digit is `dropped{noise}`." In "Speaker", after "…or `me` if there is none.", add: "An utterance of digits only goes to the speaker who did not speak last (`me` when nobody has spoken): a number alone is an answer."

- [ ] **Step 6: Commit**

  ```bash
  git add engine/src engine/test docs/superpowers/specs/2026-12-15-tercuman-v1-design.md
  git commit -m "engine: a number alone is speech, given to the speaker who did not speak last"
  ```

---

### Task 3: The segmenter sends a finished sentence out before the commit

**Files:**
- Modify: `engine/src/segment/segmenter.ts`, `engine/src/stt/elevenlabs.ts` (export two existing helpers only)
- Test: `engine/test/segmenter.test.ts`, `engine/test/segmenter-timelines.test.ts` (new)

**Measured** (rule: two words after, unchanged for 900 ms): 157 of 190 non-last sentences came out early, a median of 1.5 s after their last word; the first one 2.9 s after the first word, against 14.9 s (quick turns) and 19.0 s (one person talking on) today. 9 of 162 early sentences differed from the commit (4 that matter, all one-word turns). A full stop at the very end of a partial is a guess (261 of 432 were not sentence ends), so words must follow it. Partials are re-decoded, shrink in 13 % of steps, and swing between a long and a short version in quick turns.

**Interfaces:**
- Consumes: `SegEvent.splitFrom` and the sentence grouping of plan 07 (`close` returns one final per language group).
- Produces:
  ```ts
  // Segmenter options gain:
  early?: { afterWords: number; stableMs: number };      // absent: nothing goes out early (today's behaviour)
  // SegEvent final gains an optional key, absent unless true:
  early?: true;                                           // this final went out before the vendor's commit
  // engine/src/stt/elevenlabs.ts exports, unchanged in behaviour, for the timeline tests:
  export function textTokens(text: unknown, isFinal: boolean, languages: [Lang, Lang]): SttToken[]
  export function parseCommit(msg: Record<string, unknown>, languages: [Lang, Lang]): { tokens: SttToken[]; empty: boolean; lastWordEnd?: number }
  ```

**The rule.** It applies only when `early` is set and no speaker is forced.

*What has gone out.* The segmenter keeps `sent`: the words that went out early since the last endpoint, as comparison keys. A word is a run of tokens up to the next token with leading whitespace; its key is its `normalizeForCompare` pieces joined (use one language for every key, the guest's); a word whose key is empty (punctuation alone) has no key and travels with the word before it.

*Removing what has gone out.* Before anything else in `push`, when `sent` is not empty: from the leading run of non-endpoint tokens of this push (the final tokens of a commit, or the non-final tokens of a partial), remove the head that matches `sent`. The head is the prefix of words whose edit distance to `sent` is smallest, on keys: an insert or a delete costs 1; a substitute costs 0 for equal keys, 0.5 for two keys that begin with the same three characters (the recogniser revised the word: «sahibi» / «sahibiyim», «جاي» / «جاية»), and 1 otherwise. Among equal distances take the prefix whose last word's key equals the last key of `sent`; if none does, the shortest. The rest is processed as today.

*When a sentence goes out.* After the tail of a partial is known (and `open` has no final tokens), split the tail into sentences as `close` does. For each sentence that ends in `. ? ! ؟ …` remember since when the keys of the tail up to its end have been the same, from the partial that first showed them (a change resets it to now). A sentence is COMPLETE when at least `afterWords` words follow it in the tail. The last complete sentence whose keys have been the same for `stableMs` or more is READY. When one is ready: every sentence up to it goes out now as `final` events through the same grouping as `close` (language groups, `splitFrom` for the groups after the first), each with `early: true` and no flags; their keys are appended to `sent`; the tokens after them stay as the tail of a NEW open utterance (next id, no `splitFrom`: it begins now), which gets its `partial` in the same push.

*At the endpoint.* After the head is removed, the commit is closed as today. If nothing is left and an utterance is open, it is `dropped{noise}`. Then `sent` and the remembered times are cleared.

*While something has gone out,* the rule "no final tokens and the non-final text is gone: dropped as noise" does not apply: a partial that shrinks to nothing after an early sentence leaves the open utterance open until the endpoint.

- [ ] **Step 1: Write the failing tests** in `engine/test/segmenter.test.ts` (clock-driven; `early: { afterWords: 2, stableMs: 900 }`; partials are pushed as non-final tokens, one push per partial):
  ```ts
  test("a sentence goes out once two words follow it and it has not changed for 900 ms", …)
  // t=0 «Merhaba, ben ev sahibiyim.» → partial u1 only (its words are first seen now)
  // t=400 «Merhaba, ben ev sahibiyim. Yarın sabah» → partial u1 (complete now; the same for 400 ms)
  // t=800 «… Yarın sabah daireye» → partial u1 (the same for 800 ms)
  // t=1000 «… Yarın sabah daireye bakmaya» → final u1 guest/tr «Merhaba, ben ev sahibiyim.» with early: true and flags [], then partial u2 «Yarın sabah daireye bakmaya» (no splitFrom)
  test("a full stop at the end of the partial is not a sentence end yet", …)
  // «Tamam.» alone for 3 s of partials → no final
  test("a sentence that changes starts its 900 ms again", …)
  // «Kirayı ödeyin. Geç kal» (t=0), «Kirayı ödemeniz lazım. Geç kalırsanız» (t=600), same at t=1000 and t=1400 → nothing yet; same at t=1500 → final «Kirayı ödemeniz lazım.»
  test("the commit loses the words that went out", …)
  // after the first test: commit «Merhaba, ben ev sahibiyim. Yarın sabah daireye bakmaya gelebilir miyim?» + endpoint → exactly one more final, u2 «Yarın sabah daireye bakmaya gelebilir miyim?»; no key `early` on it
  test("a commit that changed, dropped or added a word in the part that went out still loses exactly that part", …)
  // sent «Merhaba, ben ev sahibiyim.»; commits whose head is «Merhaba, ben ev sahibi.» (changed), «Merhaba, ev sahibiyim.» (dropped), «Merhaba, ben bu ev sahibiyim.» (added), «مرحبًا، ben ev sahibiyim.» (other script), each followed by «Yarın gelirim.» → the remaining final is «Yarın gelirim.» every time
  test("sentences of two speakers go out as two utterances", …)
  // tail «مرحبا، أنا جاي بخصوص الشقة. Merhaba, ben ev sahibiyim. تمام يعني» stable → finals me/ar and guest/tr (the second with splitFrom of the first), then partial for «تمام يعني»
  test("a partial that shrinks after a sentence went out drops nothing", …)
  // after a sentence went out and u2 is open with «Yarın sabah»: a partial with only the sent words, then a partial with them and «Yarın sabah daireye» → no dropped event, the same u2 throughout
  test("a commit with nothing left drops the open rest", …)
  // sent «Merhaba, ben ev sahibiyim.», u2 open; commit «Merhaba, ben ev sahibiyim.» + endpoint → dropped{noise} for u2, nothing else
  test("the next utterance after an endpoint starts clean", …)     // `sent` is cleared: a new partial with the same first words is not eaten
  test("push-to-talk and a segmenter without `early` send nothing early", …)
  ```

  `engine/test/segmenter-timelines.test.ts`: replay every file in `engine/test/fixtures/stt-timelines/` through a `Segmenter` (`mine: "ar"`, `guest: "tr"`, `early: { afterWords: 2, stableMs: 900 }`, a clock set to each message's `t`): a `partial_transcript` becomes `textTokens(text, false, ["ar","tr"])`, a `committed_transcript_with_timestamps` becomes `parseCommit(msg, ["ar","tr"]).tokens`, `committed_transcript` is skipped. For each file compare the keys of all `final` texts, in order, with the keys of the commit's text:
  ```ts
  test("every recorded commit comes out whole: nothing twice, at most the measured differences", …)
  // per file: edit distance between the finals' keys and the commit's keys ≤ 2; and it is 0 in at least 24 of the 32 files
  test("sentences come out long before the commit", …)
  // over the files of group P1 and P2: the median time of the first `final` is at most 4 000 ms after the first partial, and at least 5 000 ms before the commit
  // over all files: at least 100 finals have early: true (the measurement counted 157 early sentences; sentences that become ready together share a final)
  test("with `early` absent every file gives exactly what the commit gives", …)
  // the finals equal those of a segmenter fed the commit alone
  ```
  If a bound cannot be met, do not loosen it silently: report the measured value and stop.

- [ ] **Step 2: Run them and see them fail** — `cd engine && npx vitest run test/segmenter.test.ts test/segmenter-timelines.test.ts`; expected: no early finals.

- [ ] **Step 3: Implement** the rule in `segmenter.ts` and export the two helpers from `stt/elevenlabs.ts`.

- [ ] **Step 4: Run the whole suite** — `cd engine && npx vitest run && npx tsc --noEmit -p .`; all pass (no session uses `early` yet).

- [ ] **Step 5: Commit**

  ```bash
  git add engine/src engine/test
  git commit -m "engine: the segmenter can send a finished sentence out before the recogniser's commit"
  ```

---

### Task 4: Early sentences are on, with their settings, log field and spec

**Files:**
- Modify: `engine/src/config.ts`, `engine/.env.example`, `engine/src/session/session.ts`
- Test: `engine/test/config.test.ts`, `engine/test/session.test.ts`, `engine/test/stt-elevenlabs.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 "Utterance boundaries", "Uncertain word", "Limits"; the vendor note's known limits (b) and (c))

**Interfaces:**
- Consumes: `Segmenter` option `early` and `SegEvent.early` from Task 3.
- Produces on `Config`: `earlySentences: "on" | "off"` (`EARLY_SENTENCES`, default `on`), `earlyAfterWords: number` (`EARLY_AFTER_WORDS`, default 2, 1–5), `earlyStableMs: number` (`EARLY_STABLE_MS`, default 900, 300–3000).

**Rule:** the session builds its segmenter with `early: { afterWords, stableMs }` when the setting is `on`, and without it when `off`. The `final` log line gains `early` (boolean). Nothing else in the session changes: an early final is a final.

- [ ] **Step 1: Write the failing tests.**
  ```ts
  // config.test.ts: the three settings' defaults, bounds and an invalid value each
  // session.test.ts
  test("a sentence is translated before the recogniser's commit when the speaker goes on", …)
  // partial tokens as in Task 3's first test, on the session's clock → `final` then `translated` for the first sentence BEFORE any endpoint;
  //   after the commit, one more `final` for the rest; the translator was called twice, once per sentence; log final has early: true then early: false
  test("with EARLY_SENTENCES=off the same partials give one final at the commit", …)
  test("in push-to-talk nothing is final before the release", …)
  // stt-elevenlabs.test.ts, in the block "a Session through the adapter"
  test("automatic: a sentence goes out from the partials, and the commit completes it without repeating it", …)
  ```

- [ ] **Step 2: Run them and see them fail** — `cd engine && npx vitest run test/config.test.ts test/session.test.ts test/stt-elevenlabs.test.ts`.

- [ ] **Step 3: Implement,** and add the three settings to `engine/.env.example` with one comment line each.

- [ ] **Step 4: Run the whole suite** — `cd engine && npx vitest run && npx tsc --noEmit -p .`; all pass.

- [ ] **Step 5: Update the spec** (re-wrap what you touch at the file's width).
  - "Utterance boundaries", add at the end of the paragraph: "In automatic mode a sentence does not wait for the endpoint: once a sentence of the recogniser's running text (ending in `. ? ! ؟ …`) has at least two words after it and its words have not changed for 900 ms, it and the sentences before it become final utterances at once, grouped by language as above, and the text after them goes on as a new utterance. When the endpoint comes, the words that already went out are taken off the head of its text (the closest head by words, whatever the recogniser changed since), and an utterance with nothing left is `dropped{noise}`. `EARLY_SENTENCES=off` turns this off; `EARLY_AFTER_WORDS` and `EARLY_STABLE_MS` set the two numbers."
  - "Uncertain word", add: "A sentence that went out before the endpoint has no confidence values, so it is never flagged."
  - "Limits", in the sentence about what a final logs, add "whether it went out before the endpoint".
  - Vendor note, known limits: (b) becomes "speech with no 0.8 s pause gives its sentences as they complete (about 1.5 s after each, measured 2026-12-22); only its last sentence waits for the pause, or for ~35 s when the vendor commits by itself"; (c) becomes "a reply that starts less than 0.8 s after the other speaker stays on the same connection and the same commit; its sentences still come out one by one, each to its speaker, but in quick one-word turns the running text can hide later turns until the commit (26 of 65 turns in the measurement)".

- [ ] **Step 6: Commit**

  ```bash
  git add engine/src engine/test engine/.env.example docs/superpowers/specs/2026-12-15-tercuman-v1-design.md
  git commit -m "engine: sentences are translated as they finish, before the pause; settings, log field and spec"
  ```

---

## Rulings made while writing this plan (controller's calls, not the owner's words)

- **The second try is found by level, not by the time of the first partial.** The measurement's failures were spans that began at a phantom partial seconds before the words. If wrong: a second try that starts too late or too early returns nothing, and the utterance is dropped as today.
- **No fallback to the last partial when the second try is empty.** It was right in 32 of 37 cases, but it would also turn phantom «نعم.» partials into speech. If wrong: the rare speech that fails twice is lost, as today, and `stt_second_try { result: "empty" }` counts it.
- **No refreshing of idle links to prevent empty commits.** Silence on the link is the clearest trigger, but the tests of prevention were too small to choose a rule. If wrong: more second tries than needed (about 0.5 s each).
- **Early sentences use the measured rule (2 words, 900 ms) with no minimum wait.** A wait added delay and removed no error. If wrong: ordinary two-sentence speech is translated in two pieces instead of one; `EARLY_SENTENCES=off` restores today.
- **One-word turns are not held back.** Holding them 2–3 s did not cure the measured error (a guest's «Merhaba» written «مرحبًا» in the running text, 3 times). If wrong: a greeting goes the wrong way now and then, as measured.
- **The rest after an early sentence opens now, not at the first utterance's time.** Its words are being heard now; this keeps the echo test's window honest for long speech. If wrong: an echo that began earlier in the same speech is tested at the later time.
- **A number alone goes to the speaker who did not speak last.** A bare number is an answer. If wrong: the number is spoken in its own speaker's language; its digits are on the screen either way.

## After the tasks

1. Final whole-branch review, one fix wave, one scoped re-review.
2. Merge to `main`.
3. Deploy through the infrastructure repository's deployment task (`git show 0afc4d1:deploy/ops/task.sh`, with a header line for this run). After the live test, count `stt_second_try` by result and finals with `early: true`.
4. Measure again on the live engine, with the same material as the earlier runs: short replies through the engine (lost 8, 13 and 5 of 30), the deploy-check sentence (lost 9 of 11), quick turns and one person talking on (first translation after 15–19 s), and the echo matrix and the alternating turns as a regression check.
5. Tell the owner in Arabic what changed and what to try.
