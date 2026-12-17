# SDD ledger — plan: docs/superpowers/plans/2026-12-17-tercuman-05-voices-ios.md

Spec: docs/superpowers/specs/2026-12-17-tercuman-voices-design.md (stage 2), amending the v1 spec §5/§7.
Branch: claude/tercuman-05-voices-ios (main checkout /home/user/turcuman), from main 265d5e6; plan commit ac77a71.
Owner's go-ahead 2026-12-17: «ابدأ باختيار الصوت» (design approved earlier: «ابدأ بالأصوات», one voice choice).

## Pre-flight scan

| Rows | Produces / consumes | Found |
|---|---|---|
| T1 ↔ T2 | T1 writes VoiceSampleTests/ReplayControllerTests with `.calm/.clear`; T2 renames every `.calm/.clear` in tests | consistent: T2 step 2 names "the other tests" |
| T1 ↔ T3 | T1 `VoiceSample(guest:mineText:guestText:newSession:slot:player:route:settings:scheduler:)`, `play()`, `shutDown()`; T3 `PushedScreens.voiceSample(strings:)` builds it | consistent |
| T2 ↔ T3 | both edit SettingsScreen.swift: T2 the list of four and `voiceKey` (setVoice still closes the sheet, existing "sheet closed" assertion stays); T3 flips setVoice to keep the sheet open and adds `playSample` | consistent; T3 owns the flip of that assertion |
| T2 ↔ T3 snapshots | T2 re-records settings.* and settings_voice (+ new xxxLarge); T3 changes no look | consistent |
| T1 alone | tests vs rules: replacement stop reports `ended` with `current == nil` (no advance); close/interruption empty the queue before `stopAll` (FakePlayer reports `ended` on stopAll) | agrees |
| T2 alone | copy counts 75→80 in design, iOS core and Android core tests; strings stay for Android | agrees |
| T3 alone | tests need a session-factory fake in hosted tests (ConversationFakes exist) | agrees |

Rubric conflicts: none.

## Tasks
- Task 1: dispatched (sonnet), BASE ac77a71, implementer agent afdcf12b7ff42a168.
- Task 1: implementer DONE, commit 93262f7 (BASE ac77a71); core 450 tests pass per report. Swift 6.2 at /opt/swift (implementer replaced a broken older install there; 6.3.3 also at /opt/swift-6.3.3). Review package review-ac77a71..93262f7.diff.
- Task 1: review (sonnet) ✅ spec, Approved, 0 Critical/Important. Deferred minors: (m1) shutDownMidListSendsNothingMore does not discriminate the queue clear in close() (interruption test is the discriminating one); (m2) VoiceSampleTests `stop || stopAlls` weak, and the second session's first speak (r2, "T") not asserted; (m3) rig copied into VoiceSampleTests (plan-allowed, ~60 lines, slimmed); (m4) idle re-armed between lines (cancelled at start, harmless).
Task 1: complete (commits ac77a71..93262f7, review clean)
- Task 2: dispatched (sonnet), BASE 93262f7, implementer agent a7f80a56f0b580a79.
- Note: main moved to a00f274 (V8 closed, docs only) while Task 2 runs; the branch takes it at merge time.
- Task 2: implementer DONE at 3ad64f0 (shots run 50073738600 attempt 5: 211 pass, 41 record-mode only; 5 PNGs copied); reviewer dispatched (sonnet) on review-93262f7..3ad64f0.diff, agent ae8390ace166651d9.
Task 2: complete (commits 93262f7..3ad64f0, review clean)
- Deferred minors (Task 2 review): m5 focus line 4 tested at the store only, not through to the next `hello` (the hello takes settings.current, covered elsewhere); m6 spec §7 "Android only" notes sit in the copy column; m7 WireProtocolTests re-encode maps old names by string replace (fixtures must stay untouched).
- Ruling: the reviewer's trailer finding (expected "Sonnet") is dismissed — the session's attribution names Opus 5.5 for every commit, which 3ad64f0 carries — cost if wrong: one trailer line.
- Task 3: dispatched (sonnet), BASE 3ad64f0, implementer agent a87e1c99b1711dfd6 (dispatch carried the plan's rulings, which the brief lacks).
- Task 3: implementer DONE at 3ca3373 (CI 50105670952: 216 pass, no build errors/warnings, settings PNGs byte-identical; one addition beyond brief: no sample kept while settings is off the path, tested).
- Task 3: reviewer dispatched (sonnet) on review-3ad64f0..3ca3373.diff, agent ae452f052a8401ebf.
Task 3: complete (commits 3ad64f0..3ca3373, review clean)
- Deferred minors (Task 3 review): m8 a tap on the voice list while settings animates out makes an unkept VoiceSample that runs to the 60 s idle stop (narrow race; a play() guard would close it); m9 no hosted test drives a voice-row tap through AppNavigation's playSample closure end to end; m10 quick successive choices tested at core only (Task 1).
- Final whole-branch review dispatched (fable) on review-265d5e6..3ca3373.diff, agent a27c6c5b9aabdbc13.
- Final review (fable): Ready to merge: Yes. No Critical; one Important (plan-level), six minors.
- Ruling: final-review Important 1 (no sign of a waiting sample; a second tap restarts it) is not fixed before the build — the owner's own phone test is the device measurement the reviewer asks for, and a second tap plays the chosen voice from its start, which is acceptable — cost if wrong: up to a second or two of silence after a tap and a repeated tap; a waiting mark on the chosen row (ReplayUi.waiting) follows if the owner finds it noticeable.
- Ruling: no fix wave — the review's verdict is merge-ready and items 2–7 are minors, kept deferred: m8 race guard (route playSample through PushedScreens), throwaway VoiceSample per re-evaluation, untested age-rule queue carry, a finished sample holding its session for the 60 s idle stop (counts against daily minutes), silent choice when offline or at the daily limit (stated in the Arabic report), closing the list does not stop the sample — cost if wrong: a very unlikely race leaves the conversation offline until hidden and shown again; comparisons spend a few minutes of the daily allowance.
- Arabic report 6afd47b; branch rebased onto main a00f274 → head 6afd47b, pushed -f; core 451 pass on the rebased tree; CI on the branch head pending.
- 18:01 engine redeployed with the owner's paid Gemini key (mahfazapay 4852dbb, log cf79c9c: live check passed, tts fallback 0). Paid-key model comparison handed to the diagnosis agent.
- Merged: main fast-forwarded a00f274 → 6afd47b and pushed (CI on 6afd47b: ios, engine, android success). TestFlight triggered: appstore-release run 50126597019.
