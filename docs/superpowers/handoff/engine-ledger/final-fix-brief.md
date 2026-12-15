# Final-review fix wave — Plan 01 (engine), Tasks 1–11

Branch `claude/tercuman-01-engine`, HEAD `ef8414f`. Repo root `/home/user/turcuman`.
Spec (binding): `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md`.
Plan: `docs/superpowers/plans/2026-12-15-tercuman-01-engine.md` (read its header + Global Constraints only, lines 1–36).
Rulings files you may need: `.superpowers/sdd/2026-12-15-tercuman-01-engine/task-10-rulings.md`, `task-11-rulings.md`.

A whole-branch review found the items below. The controller has ruled on each one; the ruling is the requirement.
Where a ruling changes the spec or a plan, you edit those documents too (exact intent given; wording yours, in the
spec's plain style). Every behaviour change gets a test that fails before the change and passes after.

Commands: `pnpm --filter engine test`, `pnpm --filter engine typecheck`, `pnpm --filter design test`
(run from the repo root). Baseline: 419 engine tests + 4 design tests pass, typecheck clean.

---

## A. Important findings

**I1 — echo window tested against the wrong time** (`engine/src/echo/guard.ts:59-77`, called from
`engine/src/session/session.ts:374`). Today the guard checks the time the `final` arrives. A real echo's final
arrives after playback end + endpointing silence + network (often > 600 ms), so the window has closed and `prune()`
has deleted the entry; the echo is translated back (the reviewer confirmed: dropped at 599 ms, translated at 900 ms).
**Ruling R37:** test the time the utterance OPENED (when its first heard token arrived — the moment the session sends
its `state{hearing}` / opens it) against each window `[playback started, playback ended + 600 ms]` (and the no-report
window `[audio.start, audio.start + audio duration + 600 ms]`). Keep closed windows for 5 s past their end before
pruning. Add a session test where the echo's `final` arrives 1.5 s after `playback ended` (the utterance opened
during playback) → `dropped{echo}`; and one where an utterance opens 1 s after the window closed → translated.
Spec §4 **Echo**: say the utterance must have *begun* while X was playing (or within 600 ms after).
Fold in the Task 5 deferred minors in this area if they fall out naturally (late `started` orphan, the 5-minute magic
number → a named constant).

**I2 — one- or two-word translations can ping-pong forever** (`engine/src/echo/guard.ts:19,62`, `MIN_HEARD_WORDS = 3`).
"Evet", "Tamam", "نعم" are never echo, so a spoken "Evet" is heard, translated to "نعم", spoken, heard… each round billed.
**Ruling R38:** when the heard utterance has fewer than 3 words, it is echo only when it matches the WHOLE translation
of X or X's last sentence (same normalisation, similarity ≥ 0.72 over the whole text, not a contiguous sub-run).
Three words or more: unchanged. Tests: two-word echo equal to the whole translation → echo; one heard word that is
only part of a longer translation → not echo; one heard word equal to the last sentence → echo. Spec §4 Echo: add the rule.

**I3 — a withdrawn hypothesis leaves a ghost line and a stuck `hearing`** (`engine/src/stt/soniox.ts:103` does not
deliver empty token arrays — ruling R29; `engine/src/segment/segmenter.ts:64-68,178-181`).
**Ruling R39 (amends R29):** the Soniox adapter delivers empty token arrays to the listener. When an utterance is open,
has NO final tokens, and its non-final text becomes empty, the segmenter closes it as `dropped{noise}` (the session
then recomputes the phase as for any drop). An open utterance that already has final tokens is unaffected by an empty
array. Tests in `stt.test.ts` (empty array is delivered) and `segment.test.ts` / `session.test.ts` (non-final "hmm"
then `[]` → `dropped{noise}` and phase back to idle; finals + `[]` → nothing).

**I4 — a failed recogniser open discards buffered speech in auto mode** (`engine/src/session/recogniser.ts:113-121`).
**Ruling R40:** on a failed open, keep the bounded buffer in auto mode so the silent reopen sends it; discard only in
push-to-talk. Test: auto mode, first open fails, audio keeps coming, reopen succeeds → the buffered audio (bounded as
today) reaches the new stream first, in order.

**I5 — apps only know close codes, the server answers 401/429 at the HTTP upgrade** (`engine/src/server.ts:94,108,129-132`).
**Ruling R41 (amends R32 rule 3):** a bad/missing token → accept the upgrade, send `error{unauthorized}`, close 4401.
No daily minutes left → accept, send `error{limit_reached}`, close 4429. A missing or malformed `X-Install-Id`, a
wrong path, or a non-upgrade request keep their HTTP status (client bugs, not states). Nothing reaches the limiter
before the token passes, as today. Update `server.test.ts` accordingly. Spec §3 already lists 4401/4429; add one
sentence that they arrive as close codes after the upgrade.

**I6 — a 30-minute conversation ends with 4429, which tells the client never to reconnect**
(`engine/src/session/session.ts:577,585`; spec §4/§5).
**Ruling R42:** new close code **4408 "session over"**. Reaching `SESSION_MAX_S`, or `IDLE_S` without audio while not
paused, closes with 4408 and sends NO `error` message. 4429 with `error{limit_reached}` is only for the daily limit
(the per-install daily minutes running out, at connect or mid-session). A time cap (session max, or the daily
remainder if that is what bounds this session) does not cut a sentence: when the cap is reached the engine waits for
phase `idle` or `paused`, at most 30 s more, then closes. Tests: session max reached while idle → 4408 at once; while
hearing → 4408 after the utterance finishes, or at +30 s at the latest; idle limit → 4408; daily remainder reached →
`error{limit_reached}` + 4429; no `error` before a 4408.
Spec edits: §3 close codes add `4408 session over (time limit or idle; reconnect)`; §4 **Limits** rewritten to this
ruling; §5 **Connection**: after 4408 the client reconnects at once (no back-off), archiving the screen as on any
drop; 4400/4401/4409/4429 still end `offline`.
Plans 02 (`docs/superpowers/plans/2026-12-15-tercuman-02-android.md` ~line 317) and 03 (`…-03-ios.md` ~line 263):
add the test "close code 4408 reconnects at once (delay 0) and archives the screen" next to the existing no-retry test.

**I7 — two consecutive English words inside an Arabic sentence split it.** **Ruling R43:** no code change. Add it to
plan Task 12 (see section C).

**I8 — cost exposure for a holder of the app token.** **Ruling R44:** not in this wave; written into plan Task 13
(section C).

## B. Minors to fix in this wave (Ruling R45)

1. **M-a** `engine/src/main.ts:28`: Anthropic client `timeout: 8_000`, `maxRetries: 1` (was 20 s / 1). Comment: Task 12 tunes it.
2. **M-c** `engine/src/main.ts`: `process.on('unhandledRejection')` → log an error code (no text, no stack contents
   that could hold transcript text — the name/code only) and keep running; `process.on('uncaughtException')` → log the
   code and `process.exit(1)` so the host restarts it.
3. **M-f** `engine/src/server.ts:346`: daily usage charged = session time minus paused time (the session already knows
   when it is paused; expose what the server needs). Test: a session paused for 60 of 100 s charges 40 s.
   Spec §4 Limits: "paused time does not count".
4. **HTTP server `error` listener** (`engine/src/server.ts:138-140`): add one after `listen`; log the code; do not
   crash. Test if practical (emit an error on the server object → process keeps running, existing sessions intact).
5. **Replay id format**: `speak.id` must match `^r[\w-]{1,32}$` in the protocol schema (`engine/src/protocol.ts` or
   wherever `speak` is parsed); a non-matching id → the usual `bad_message` path. Spec §3 `speak` row: state the pattern.
   Tests: `r1`, `r-12_a` accepted; `x1`, `r`, 33-char tail, `r 1` rejected.
6. **M8 vendor status in logs**: `tts_failed` (session.ts ~505) and the STT stream close/failure (recogniser.ts:79)
   log the vendor's status/close code number (never text). Test via the existing log capture if there is one.
7. **Dev page push-to-talk** (`engine/src/devpage.html:453`): send microphone audio continuously in ptt mode, like
   the native apps (the press only sends `ptt` messages); otherwise the idle limit ends ptt sessions between presses.
   Also handle close 4408 on the dev page by showing it (no auto-reconnect needed).
8. **Real-timer test margins** (`engine/test/server.test.ts:327` ≥90 ms of a 100 ms timer, `:454-460` 40 ms ping,
   `:310` 300 ms connect): widen the margins or switch those tests to fake timers so a loaded CI machine cannot flake.
9. **Config checks** (`engine/src/config.ts`, Task 6 minor): integers where integers are meant (`PORT`, sizes, limits),
   ranges (`PORT` 1–65535, positive limits; `SESSION_MAX_S`/`IDLE_S`/`DAILY_MINUTES` > 0); a bad value fails at start
   with the variable's name in the message. Tests for `PORT=0.25`, `SESSION_MAX_S=0`, a negative size.
10. **Strings key rename**: `languages.mine.guest` → `languages.mine.guestHeading` in `design/strings.json` and anything
    that reads it (grep the repo, including plans and the design test).
11. **M-h** spec §5 Connection + Plans 02/03 transport tests: a close event from a socket the client has already
    abandoned (replaced by its own reconnect) is ignored — otherwise its own reconnect's 4409 reads as "stay offline".

## C. Plan edits (documents only)

Plan 01 `docs/superpowers/plans/2026-12-15-tercuman-01-engine.md`:
- **Task 12** (line ~737): add to the recorded set / bench: an echo with real endpoint delay (speakerphone, app voice
  picked up); a one-word echo ("Evet"/"نعم"); code-switched Arabic with two consecutive English words ("بدي أعمل check
  in بكرا الصبح") — if Soniox tags them `en` and the utterance splits, propose a longer run or a pause before
  switching (spec change with the owner); noise-only audio (withdrawn hypotheses must not leave lines); a time-from-
  end-of-speech figure (carry the recogniser's token end time in `SttToken` if the live service provides it, so
  `timing.endpointMs` is real — M-b); a Soniox liveness check (silent dead socket → error, not a deaf session — M-d);
  how long `phase` reads `translating` while the first sentence already plays (M-e); `max_tokens` at higher effort;
  quoted speech in the chunker; `error_code 0`; the dev page on a real phone; and: if first audio misses 1500 ms,
  synthesise sentence 1 as soon as the chunker emits it and hold the PCM until `translated` is sent (keeps fixture order).
- **Task 13** (line ~757): a new step before the Dockerfile, "Hardening (from the final review, required before any
  deployment)": inbound audio capped per session at about 1.5× real time; at most 3 queued replays (`speak`) per
  session, further ones refused with `bad_message`; a global concurrent-session cap (config); a per-IP connect limit;
  an outgoing back-pressure cap on `bufferedAmount` (close 1011 past it); each with a test.

## D. Constraints

- TDD: write the failing test, see it fail, fix, see it pass. Keep every existing test passing (update tests whose
  expectation a ruling changes — say which in the report).
- Logs never carry transcript text, audio, or client-chosen free text.
- Markers `⟦ ⟧` never reach a client (existing guard stays).
- Keep the spec's plain style; edit only the sentences these rulings touch.
- Commit in a few logical commits on the current branch (`git add` specific paths; never `git add -A`; never touch
  `.superpowers/` except your report file; never push). Commit messages end with:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01HY7py4iRunrRKad3YXFkne
  ```
- Do not spawn subagents. Do not ask for review; the controller schedules it.
- If a ruling turns out impossible or self-contradictory against the code, do the closest faithful thing and say so
  as a concern — do not stall.

## E. Report

Write the full report to `.superpowers/sdd/2026-12-15-tercuman-01-engine/final-fix-report.md`: per item (I1–I6, B1–B11,
C) what changed, which files, the covering tests, the commands run and their output summary (test counts), any test
whose expectation changed and why, and concerns. Then reply with ONLY (under 15 lines): status (DONE /
DONE_WITH_CONCERNS / BLOCKED), commit range, one-line test summary, concerns, and the report path.
