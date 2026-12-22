# Final-review fix wave (one commit on top of the branch head)

Branch `claude/tercuman-09-overlap-discipline`, engine only, no protocol change. The head is 632c27b (82b24b7 plus one docs-only commit). Test-first where there is behaviour. Full suite and `tsc --noEmit -p .` clean before the commit (943 tests pass at head). Do not push. Touch nothing under `ios/`, `android/`, `design/`, `deploy/`, and not `engine/src/protocol.ts`.

## I1. Waiting audio must not start in the very pause that released it

Found by the whole-branch review: "A final means only 0.8 s of silence. `closeOpen()` releases the oldest parked audio before that final's own job is pushed, and `speakParked` judges the floor one microtask later. After every commit the recogniser adapter also opens a new link, so a speaker who resumes is not seen for some hundreds of milliseconds. He pauses a second and goes on; the app starts the earlier sentence just as he resumes. The overlap moves one sentence later and is no smaller." (three pieces: 2.2–3.0 s of overlap with the setting off, 1.7–2.1 s with it on.)

Rule: when an utterance becomes FINAL, parked audio is not released before that final's own job is queued; `releaseParked()` runs after `jobs.push(...)` of that job, so the waiting audio goes behind that sentence's translation (as `pushBehind` already places it behind every other sentence waiting to be translated), and the floor is judged again when its turn comes. When an utterance is DROPPED (noise or echo) the release happens at once, as now. This replaces the earlier ruling "at the end of a turn the oldest parked audio starts first".

Tests (`engine/test/session.test.ts`; the reviewer says four existing tests change: the ones near lines 1745, 1931, 2003, 2019; update their expectations to the new order and say so in the report):
- A speaker in three pieces with pauses of about 1 s (each piece becomes final in its pause; the next piece opens before the previous translation is done), with a fake translator and a fake voice that take time: no `audio.start` between the first piece's opening and the last piece's final; then the audio of the three in order.
- The end of a turn that had parked audio: A parked, B becomes final and nobody speaks again → `translated` of B comes before `audio.start` of A; then A's audio, then B's.
- A parked, B becomes final, and a new utterance opens while B is being translated → A stays parked (no `audio.start`) until that utterance closes.
- A parked, and the open utterance is dropped as noise → `audio.start` of A at once (unchanged).

## M1. Digits are not a fragment

In the fragment rule only (`engine/src/echo/guard.ts`, the head-or-tail function): a heard run that contains a word made only of digits is never matched by it (heard digits equal any spoken word elsewhere in the guard; here that would make «1000 lira.» the tail of «…kira kaç lira?»). The other echo rules keep their digit handling. Tests: spoken «Bu dairenin kirası kaç lira?», heard «1000 lira.» opened inside the last 2.5 s → not echo; heard «Kaç lira?» there → echo.

## M2. What the next real session must show

Counts, durations and codes only, never text:
- the `final` log line gains `ms`: how long the utterance was open (now minus its open time);
- a line `playback { id, state }` for each playback report of an utterance or a replay that the session accepts (state `started` or `ended`);
- a line `speech_dropped { id, why }` when parked audio is discarded without being spoken; `why` is `fix`, `speak_off`, `pause` or `end`.
One test for each line. Add the three to the spec's Limits paragraph where the log lines are listed.

## M3. Spec wording

`docs/superpowers/specs/2026-12-15-tercuman-v1-design.md`, §4, re-wrapped at the file's width:
- Speech: the waiting audio "becomes due" when no utterance is open, or the open one has not changed for 1.5 s, or it has waited 6 s; audio that is due is spoken after the sentences that are waiting to be translated, so it can start later than that; when an utterance becomes final, audio that was waiting is spoken after that utterance's own translation, not before it.
- The fix paragraph ("before anything else in the queue"): the re-translation runs first; its audio goes behind audio that is already waiting.
- Phase: a job that only speaks waited audio also reads `translating`.

## M4. Tests the review asked for

- The two tasks together: the app speaks N; its last word comes back as a one-word utterance that opens during playback while N+1's audio is parked behind it → `dropped{echo, words: 1}`, then `audio.start` of N+1 with `speech_held{why: free}`, no extra translation.
- A speech failure on released audio: one `tts_failed` for it, its `timing`, and the next parked audio is still spoken.
- `words: 0` on a noise drop.
- Release by the maximum while the third utterance is still changing (the case the round-2 test did not cover).

## M5. Early sentences are off by default

`EARLY_SENTENCES` defaults to `off` in `engine/src/config.ts`; `.env.example` says so; the spec sentence that introduces early sentences in "Utterance boundaries" begins "When `EARLY_SENTENCES=on` (the default is `off`), in automatic mode with the ElevenLabs recogniser a sentence does not wait…", and its closing sentence "`EARLY_SENTENCES=off` turns this off" becomes "It is off unless `EARLY_SENTENCES=on`". Tests that relied on the default (the reviewer counted 13: the early-sentence block of `session.test.ts`, four in `stt-elevenlabs.test.ts`, two in `config.test.ts`) set it explicitly or change their default expectation; nothing else about early sentences changes.

## Out of scope

g1, g3, h1, h2, h3-as-a-rule, h4, h5 (triaged: deferred or accepted); a quiet time in the floor rule; barge-in; anything in `deploy/`.

## Commit

One commit on top of the head: `engine: waiting audio is spoken after the sentence that ended the wait; digits are not an echo fragment; early sentences off by default; session log lines`, ending with a `Co-Authored-By:` line as your own instructions give it and the line `Claude-Session: https://claude.ai/code/session_01HY7py4mvkRbaDb3wMWqvGH`.

## Report

Write `fix-wave-report.md` in this directory: what changed per item (I1, M1–M5), every existing test whose expectation changed and why, the tests added, the commands and their output, anything left out and why. Then reply with ONLY, in under 15 lines: Status (DONE | DONE_WITH_CONCERNS | BLOCKED | NEEDS_CONTEXT), the commit, a one-line test summary, your concerns, the report path.
