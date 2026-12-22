# Released Audio Order Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** After a quick exchange, the app starts speaking after at most one more translation, not after all of them.

**Architecture:** Engine only, no wire-protocol change. One change to where the session puts audio that waited for a gap (plan 09) when it is released into the serial job queue.

**Tech Stack:** Node 22, TypeScript, vitest. Engine only (`engine/`).

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 Speech). Evidence: `docs/reports/2026-12-22-overlap-discipline-after.md` (run R3 on the live engine at 899f910).

## What the measurement showed

Quick turns, 10 sessions on the live engine: the first audio came 2.6–3.8 s after the last word in 6 sessions and 5.1, 9.8, 13.5 and 14.7 s after it in 4. In those four the recogniser showed a phantom «Evet.» on silence after a commit that carried several turns. The phantom utterance took the floor, the first translation's audio was parked, and when it was released it was queued behind EVERY sentence still waiting to be translated (`pushBehind` in `Session.releaseParked`), so nothing was spoken until all were translated. The whole-branch re-review of plan 09 had already named the other half (its minor k1): a new final's job passes released audio without limit (`pushAhead`), so with a final every second and a half and a slow translator the audio is never spoken while the talk goes on.

## Global Constraints

- No change to the client/server messages (`engine/src/protocol.ts` stays as it is).
- The engine never logs transcript text or audio.
- Audio of utterance N never interleaves with N+1, and audio is spoken in the order it was parked.
- Plan 09's rule for a final stands: audio that waited is not spoken before the translation of the sentence whose final ended the wait.
- Run before every commit, from `engine/`: `npx vitest run` and `npx tsc --noEmit -p .` Both clean.
- Every commit message ends with a `Co-Authored-By:` line as your own instructions give it and the line
  `Claude-Session: https://claude.ai/code/session_01HY7py4mvkRbaDb3wMWqvGH`
- Do not push. Do not touch `ios/`, `android/`, `design/` or `deploy/`.

## Review Focus

1. Starvation: released audio must be spoken while people keep finishing sentences; a slow translator must not keep it out until the talk ends.
2. Text: a sentence waiting to be translated waits for at most one audio that is being sent, as before.
3. Plan 09's three-piece talker must still hear nothing until he stops.

---

### Task 1: Released audio waits for at most one translation

**Files:**
- Modify: `engine/src/session/session.ts`, `engine/src/session/jobs.ts`
- Test: `engine/test/session.test.ts`
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 Speech)

**The rule to build.** It replaces the two placements in `Session` (`pushBehind(job, translate-stage)` in `releaseParked`, and `pushAhead(job, released)` at a final):

1. **When parked audio is released other than at a final** (an utterance was dropped, the stale or the maximum timer fired, a job finished): its job goes right behind the FIRST utterance job that is still to be translated, looking at the running job and then at the first waiting job only. So: when the running job is an utterance job in stage `translate`, the released job becomes the first waiting job; otherwise, when the first waiting job is an utterance job in stage `translate`, it goes right behind that one; otherwise it becomes the first waiting job.
2. **At a final** (the path that queues the final's own job and then releases): the released job goes right behind that final's own job, wherever that job is (running or waiting).
3. **A new final's job passes released audio that is waiting in the queue only while that audio has not waited its maximum** (`released.expired` is false). Audio that has waited its maximum is not passed: the new job goes behind it (as a plain `push` does).

Everything else of plan 09 stands: at most one released job queued or running; a job that reaches its speech stage while audio is parked or released parks behind it; the floor is judged again when the released job runs.

- [ ] **Step 1: Write the failing tests** in `engine/test/session.test.ts`, "speaking in the gaps", with the fake translator and voice that take time (the helpers the earlier rounds added):
  - **a burst:** six finals queued in one tick (one after another), a 900 ms translation, 300 ms a voice piece; right after, an utterance opens and its text never changes (a phantom), so the first job's audio parks. Assert: the first `audio.start` comes before the third `translated`; all six are spoken, in order; no `translated` waits for more than one audio.
  - **alternation:** with three audios parked and three sentences waiting to be translated when the floor frees: between two `audio.start`s there is at most one `translated`, and between two `translated`s at most one audio.
  - **a slow translator:** finals every 1.5 s for 30 s, each utterance open and changing until its final, a 1650 ms translation: the first `audio.start` comes within 6000 ms plus two translations of the first parking, not after the talk.
  - **expired audio is not passed:** A parked; its maximum passes while an utterance keeps changing, so A is released and waits behind a running translation; another final arrives → its job is queued behind A (A's `audio.start` comes before that final's `translated`).
  - **plan 09's cases stay:** the three-piece talker (no `audio.start` before the last final), "A parked, B final, nobody speaks → `translated` of B before `audio.start` of A", and "a new utterance opens while B is being translated → A stays parked" pass unchanged.
- [ ] **Step 2: Run them and see the first four fail.** Run: `cd engine && npx vitest run test/session.test.ts -t "speaking in the gaps"`.
- [ ] **Step 3: Implement** the three placements. `JobQueue` may gain or change a small insert method; keep its other behaviour.
- [ ] **Step 4: Spec.** In §4 Speech, the sentence that says audio that is due "is spoken after the sentences that are waiting to be translated" becomes (re-wrapped): "audio that is due waits for at most one sentence that is still to be translated, and a sentence that is still to be translated waits for at most one audio; when an utterance becomes final, audio that was waiting is spoken after that utterance's own translation, unless it has already waited 6 s."
- [ ] **Step 5: Run everything.** `cd engine && npx vitest run && npx tsc --noEmit -p .` Expected: all pass, `tsc` clean.
- [ ] **Step 6: Commit.** `git commit -m "engine: audio that waited is spoken after at most one more translation"`

## Rulings made while writing this plan

- Ruling: alternate, do not drain — released audio one translation later, a translation one audio later — draining the audio first delayed text by the whole backlog (plan 09, round 1), and translating everything first delayed the voice by the whole backlog (run R3) — cost if wrong: in a burst each audio comes one translation later than the strict old order.
- Ruling: the phantom words the recogniser shows on silence are not treated in this plan — they need their own measurement — cost if wrong: after a commit a phantom still parks the first audio for up to 1.5 s.
- Ruling: the first second of a talker, which the engine cannot see before the recogniser's first partial (run R3: spoken over in 3 of 4 early answers), is not treated in this plan — it needs the sound level of the incoming audio as a second signal for the floor — cost if wrong: a person who starts within a second before the audio is due is still spoken over.
