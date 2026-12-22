# Overlap Discipline Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The app stops talking over a person who is speaking, and stops translating short pieces of its own voice.

**Architecture:** Engine only, no wire-protocol change. (1) The echo guard also recognises a heard text of one or two words as the app's own voice when it is the last words of what the app said, or the first words heard soon after the app began. (2) The session does not start the audio of a translation while an utterance is open and its text is still changing; the translation's text goes out at once as today, and the audio starts when the speaker stops, when the open utterance goes stale, or after a bounded wait.

**Tech Stack:** Node 22, TypeScript, vitest. Engine only (`engine/`).

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 Engine behaviour: Speech, Echo, Phase, Limits). Evidence: the owner's first real session on the phone, 2026-12-22 16:17 UTC (74 s; numbers only, in `mahfazapay` `deploy/ops-log/latest.md` at commit 4341c4a), and `docs/reports/2026-12-22-turns-and-echo-after.md` §4.

## What the real session showed

One session, automatic mode, Turkish guest, the phone's loudspeaker on (the iPhone app records with the system's echo cancelling):

- Early sentences (turned off on the server the same day, `EARLY_SENTENCES=off`) cut one spoken thought into finals of 2, 1, 3 and 4 words; each was translated alone and its audio began while the owner was still talking.
- Three utterances that opened while the app was speaking ended as empty commits and were dropped as noise.
- A one-word Turkish utterance opened while the app was speaking a Turkish sentence and became final about 1 s after that audio ended. It was translated back into Arabic and spoken. The 2026-12-22 echo measurement had already named this class as what still leaks: "one- or two-word fragments of the start or end of a translation … too short or too partial to match".
- Of 11 finals, the median had 2 words.

## Global Constraints

- No change to the client/server messages (`engine/src/protocol.ts` stays as it is): the installed apps keep working unchanged.
- The engine never logs transcript text or audio. New log fields are counts, durations, booleans and codes only.
- No secrets in any file. No personal data.
- Each new behaviour has a setting that turns it off and gives today's behaviour back.
- A translation's text (`delta`, `translated`) is never delayed by this plan; only its audio is.
- The audio of a translation is never lost by waiting: every wait ends, and then the audio is spoken as today.
- Run before every commit, from `engine/`: `npx vitest run` and `npx tsc --noEmit -p .` Both clean.
- Every commit message ends with a `Co-Authored-By:` line as your own instructions give it and the line
  `Claude-Session: https://claude.ai/code/session_01HY7py4mvkRbaDb3wMWqvGH`
- Do not push. Do not touch `ios/`, `android/`, `design/` or `deploy/`.

## Review Focus

1. A real short reply must survive: «Merhaba!» said after the app finished saying «Merhaba, nasılsınız?» is the app's FIRST word heard late, not its last, and stays an utterance.
2. A wait for the floor must always end: an utterance that stays open with unchanging text, a session that ends, a pause, `speak` turned off, a cancelled job, each ends the wait without a leaked timer and without audio after the end.
3. Order: audio of utterance N still never interleaves with N+1, and the audio of N is still spoken before the audio of N+1 when N was held.
4. With `SPEAK_IN_GAPS=off` and `ECHO_FRAGMENTS=off` the existing tests pass unchanged.
5. A replay the person asked for (`speak`) is never held.

---

### Task 1: A short piece of the app's own voice is echo

**Files:**
- Modify: `engine/src/echo/guard.ts`, `engine/src/session/session.ts`, `engine/src/config.ts`, `engine/.env.example`
- Test: `engine/test/echo.test.ts`, `engine/test/session.test.ts`, `engine/test/config.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 Echo, Limits)

**Today:** `EchoGuard.echoIn` tests a heard run of fewer than `MIN_HEARD_WORDS` (3) words only against the WHOLE spoken text or its LAST SENTENCE (`wholeSimilarity`). The last word of a long sentence, or its first word, heard alone, is kept and translated back.

**The rule to build.** For a heard run of one or two words (the whole heard text, or a run of sentences at its start or end, exactly where `echoIn` is called today) and a spoken text `e` of the same language whose window the caller already selected, the run is ALSO echo when every heard word equals (by the guard's existing `wordsEqual`, in order, no word skipped) either:

- **the tail:** the last one or two words of `e.words` (as many as the run has), AND the app has finished speaking `e` (its end is known), AND the utterance opened no earlier than `EDGE_MS` (2500) before that end; or
- **the head:** the first one or two words of `e.words`, AND the utterance opened before the app finished speaking `e` (an unknown end counts as not finished), AND less than `EDGE_MS` after the window of `e` began.

"The app finished speaking `e`" is the end of `e`'s window without the tail: `playback ended` when it was reported; with a `playback started` report and no `ended` yet, or while audio is still being sent, the end is unknown; with no playback reports, `audio.start` plus the audio's duration, and at least `audio.end` (this is `window(e).end - tailMs`). "The window began" is `window(e).start`.

A run made only of digits keeps today's rule (never echo here). A spoken text with fewer words than the run is not matched by this rule. The existing whole-text and last-sentence tests stay. The `edges` condition of `echoIn` stays as it is.

**Interfaces:**
- Produces:
  ```ts
  // engine/src/echo/guard.ts — constructor options gain:
  /** Also treat one or two heard words as echo when they are the head or the tail of a spoken text (default true). */
  fragments?: boolean
  // engine/src/config.ts, on Config
  echoFragments: "on" | "off";   // ECHO_FRAGMENTS, default "on"
  ```
- `EDGE_MS = 2500` is a constant in `guard.ts`.
- `trim(lang, text, openedAt, opts)` and `isEcho` keep their signatures; `echoIn` needs `openedAt` passed down.
- Session log: the `dropped` line gains `words` (the number of words of the text that was dropped as echo; 0 for a noise drop), so short echo drops can be counted in real use.

- [ ] **Step 1: Write the failing tests** in `engine/test/echo.test.ts`, in a new `describe("fragments of a spoken text")`, with the file's own helpers (a guard with `threshold: 0.72`, `tailMs: 600`, a clock the test moves). Spoken text for the first group: «Yarın sabah saat onda sizi bekliyorum.» in `tr`, playback started at t=1000 and ended at t=4000 (so the window is 1000–4600); each heard text is tested after t=4000 unless the case says otherwise.
  - heard «Bekliyorum.» opened at 3900 → echo (tail, one word).
  - heard «Sizi bekliyorum.» opened at 4300 (inside the 600 ms tail) → echo (tail, two words).
  - heard «Yarın.» opened at 1600 → echo (head).
  - heard «Yarın sabah.» opened at 2000 → echo (head, two words).
  - heard «Yarın.» opened at 4200 → NOT echo (head words, heard after the app finished speaking).
  - heard «Yarın.» opened at 3700 → NOT echo (head words, 2700 ms after the window began).
  - heard «Bekliyorum.» opened at 1200 → NOT echo (tail word, 2800 ms before the end).
  - heard «Sabah.» opened at 2000 → NOT echo (a middle word).
  - heard «Tamam.» opened at 3900 → NOT echo.
  - heard «Bekliyorum.» opened at 4700 (after the window closed) → NOT echo.
  - heard «Bekliyorum.» opened at 3900, tested with the heard language `ar` → NOT echo.
  - end unknown: the same spoken text with `playback started` at 1000 and no `ended`; heard «Bekliyorum.» opened at 3900, tested at 4100 → NOT echo; heard «Yarın.» opened at 1600, tested at 2600 → echo.
  - no playback reports: `speaking` at 1000, `spoke` at 1400 with an audio of 3000 ms (the app finished at 4000); heard «Bekliyorum.» opened at 3900, tested at 4900 → echo.
  - Review Focus 1: spoken «Merhaba, nasılsınız?» started 1000, ended 2600; heard «Merhaba.» opened at 2900 → NOT echo; heard «Nasılsınız?» opened at 2900 → echo.
  - a text of several sentences: heard «Bekliyorum. Tamam, geliyorum.» opened at 3900 → `trim` cuts the first sentence and keeps «Tamam, geliyorum.».
  - with `fragments: false`: «Bekliyorum.» opened at 3900 → NOT echo (today's behaviour).
  - a heard «10.» against spoken «Saat 10.» → today's digit rule decides, unchanged (write the expectation the current code gives, and say so in a comment).
- [ ] **Step 2: Run them and see them fail.** Run: `cd engine && npx vitest run test/echo.test.ts`. Expected: the new echo cases fail, the "NOT echo" cases pass.
- [ ] **Step 3: Implement the rule in `guard.ts`** as written above: one small pure function for "head or tail of `e.words`", called from `echoIn` for runs shorter than `MIN_HEARD_WORDS` when `fragments !== false`.
- [ ] **Step 4: Config and session.** `ECHO_FRAGMENTS` (`on`|`off`, default `on`) in `config.ts` with a test in `config.test.ts`; the session passes `fragments: cfg.echoFragments === "on"` where it builds its `EchoGuard`; `dropped` log line gains `words`. One session test: the app speaks a Turkish translation, a one-word guest utterance equal to its last word opens during playback → `dropped{echo}`, no `final`, no translator call, and the log line has `code: "echo"`, `words: 1`. One line in `.env.example`.
- [ ] **Step 5: Spec.** In §4 Echo, after the sentence "one or two heard words must match the whole translation of X or its last sentence", add (re-wrapped at the file's width): "or be its last one or two words, when the utterance began no earlier than 2.5 s before the app finished speaking X; or be its first one or two words, when the utterance began before the app finished speaking X and less than 2.5 s after X's window opened (`ECHO_FRAGMENTS=off` removes these two)". In Limits (what is logged), add `words` to the `dropped` line.
- [ ] **Step 6: Run everything.** `cd engine && npx vitest run && npx tsc --noEmit -p .` Expected: all pass, `tsc` clean.
- [ ] **Step 7: Commit.** `git commit -m "engine: one or two heard words that are the head or the tail of what the app said are its echo"`

---

### Task 2: The app does not start speaking while someone is talking

**Files:**
- Modify: `engine/src/session/session.ts`, `engine/src/config.ts`, `engine/.env.example`
- Test: `engine/test/session.test.ts`, `engine/test/config.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 Speech, Limits)

**Today:** `Session.runUtt` translates and then calls `speak` at once. When the speaker goes on after a pause, or the other person starts to answer, the audio begins over their voice; on a phone's loudspeaker that also damages what the microphone hears of them.

**The rule to build.** An utterance job (`kind: "utt"`), after its `translated` message and before any speech is requested, waits while **the floor is taken**. The floor is taken when an utterance is open (`this.open !== null`) and its text changed less than `STALE_MS` (1500) ago. "Its text changed" means: it opened, or a `partial` event carried a text different from the previous one for that utterance. The wait ends, and the job goes on to `speak` exactly as today, at the first of:

- the floor is free (no open utterance, or the open one is stale);
- the wait has lasted `SPEAK_HOLD_MAX_MS` (6000);
- the job is cancelled or its speech is stopped, `speak` is off, or the session is done (then nothing is spoken, as today's code already decides right after).

Nothing else changes: `delta` and `translated` are sent before the wait; the job queue stays serial, so the next job starts only after this one's audio; a replay job never waits. When a wait of more than 0 ms ends in speech, the session logs `speech_held { id, ms, why: "free" | "stale" | "max" }`. With `SPEAK_IN_GAPS=off` there is no wait.

**Interfaces:**
- Produces:
  ```ts
  // engine/src/config.ts, on Config
  speakInGaps: "on" | "off";   // SPEAK_IN_GAPS, default "on"
  speakHoldMaxMs: number;      // SPEAK_HOLD_MAX_MS, default 6000, from 1000 to 30000
  ```
- `STALE_MS = 1500` is a constant in `session.ts`.
- The wait uses `deps.now()` for time and the timer functions the session already uses, so the tests' fake clock drives it. Every timer it sets is cleared when the wait ends, whatever ended it.

- [ ] **Step 1: Write the failing tests** in `engine/test/session.test.ts`, in a new `describe("speaking in the gaps")`, with the file's `Harness` (read how it feeds partials, finals, time and the fake translator and speech; reuse its helpers, add none that hide timing).
  - **held, then free:** utterance A becomes final; before its translation finishes, a partial opens utterance B and its text changes every 300 ms. The translation of A arrives: `translated` for A is sent, no `audio.start` yet. B becomes final → `audio.start` for A follows, then B is translated and spoken after A's audio. The log has `speech_held` for A with `why: "free"` and `ms` > 0.
  - **nothing open:** the same without B → `audio.start` right after `translated`, and no `speech_held` line.
  - **stale:** B opens and its text never changes again; 1500 ms after B's last change → `audio.start` for A, `why: "stale"`.
  - **max:** B's text keeps changing for 10 s → `audio.start` for A 6000 ms after the wait began, `why: "max"`.
  - **dropped:** B opens, then is dropped as noise → `audio.start` for A at once, `why: "free"`.
  - **cancelled while waiting:** `speak` is turned off (a `config` message) during the wait → no audio for A, no `speech_held`, and advancing the clock 10 s sends nothing more for A.
  - **session ends while waiting:** `bye` during the wait → the session closes as today, no audio, no error, no pending timer (assert with the fake timers' count if the harness exposes it, else by advancing the clock).
  - **a replay is not held:** a `speak` request while an utterance is open and changing → its `audio.start` is sent at once.
  - **push-to-talk:** a side is pressed and its utterance is open and changing when the other side's translation is ready → held until the release's final.
  - **off:** with `speakInGaps: "off"`, the first case gives `audio.start` for A right after `translated`.
- [ ] **Step 2: Run them and see them fail.** Run: `cd engine && npx vitest run test/session.test.ts -t "speaking in the gaps"`. Expected: the held, stale, max, dropped and push-to-talk cases fail.
- [ ] **Step 3: Implement** in `session.ts`: record the time of each open utterance's last text change in `onSegEvent`; one `private async floorFree(job: UttJob): Promise<void>` awaited in `runUtt` between `utt.options?.release()` / `job.stage = "speech"` and `this.speak(...)`, only when `this.speakOn` and `cfg.speakInGaps === "on"`; it re-checks when an utterance closes and at the stale and max deadlines.
- [ ] **Step 4: Config.** The two settings with their defaults and bounds, tests in `config.test.ts`, lines in `.env.example`.
- [ ] **Step 5: Existing tests.** A test that expected audio while another utterance was open and changing now sees it later: for each, decide whether its subject is something else (then give it `speakInGaps: "off"`) or the order of audio (then change the expectation), and list every one with its reason in the report.
- [ ] **Step 6: Spec.** In §4 Speech, after "Audio of utterance N never interleaves with N+1.", add (re-wrapped): "The audio of a translation does not start while someone is talking: when an utterance is open and its text changed less than 1.5 s ago, the audio waits until no utterance is open, or the open one has not changed for 1.5 s, or 6 s have passed (`SPEAK_HOLD_MAX_MS`); the translation's text is sent without waiting. A replay asked for with `speak` does not wait. `SPEAK_IN_GAPS=off` turns the wait off." In Limits (what is logged), add the `speech_held` line.
- [ ] **Step 7: Run everything.** `cd engine && npx vitest run && npx tsc --noEmit -p .` Expected: all pass, `tsc` clean.
- [ ] **Step 8: Commit.** `git commit -m "engine: the audio of a translation waits for a gap in the talk"`

---

## Rulings made while writing this plan

- Ruling: early sentences stay off on the server and are not part of this plan — the real session showed them cutting natural speech into pieces of one to four words — cost if wrong: the first translation of non-stop speech waits for the first 0.8 s pause, as before plan 08.
- Ruling: the head/tail rule replaces nothing and covers only one or two words — longer pieces are already matched as a run of the spoken text — cost if wrong: a middle word of the app's sentence heard alone is still translated back.
- Ruling: the head words count only near the start of the app's speech and the tail words only near its end (2.5 s each) — a person who answers a greeting with the same greeting says the app's first word after the app has finished; the app's own last word is heard at the end — cost if wrong: a person who says only the app's first one or two words in its first 2.5 s, or only its last one or two words in its last 2.5 s, is not translated.
- Ruling: the floor is judged by the open utterance, not by sound level — the recogniser's text is what the engine has; unchanging text for 1.5 s means noise or a stuck utterance — cost if wrong: steady background speech that the recogniser keeps writing delays each translation's audio by up to 6 s.
- Ruling: no extra quiet time after an utterance closes — in automatic mode a final already means 0.8 s of silence — cost if wrong: the app starts speaking in a short pause in the middle of a thought, as it does today.
- Ruling: the held audio is spoken in full, later, not dropped and not merged with the next translation — the listener may not be reading the screen — cost if wrong: an answer already given to the text is followed by the audio of the sentence it answered.
- Ruling: stopping audio that is already playing when a person starts to talk (barge-in) is not in this plan — it needs a message the installed apps do not have, or paced sending; decided after the owner's next real session.

## After the tasks

Final whole-branch review; merge; deploy through `mahfazapay` with the deploy check extended by one conversation (a speaker who goes on after a 1 s pause: no `audio.start` while speech is being sent) and counts of `speech_held` by `why` and of `dropped{echo}` by `words`; then the owner's next real session is read from the engine's log.
