# After-measurement: second try and early sentences on the live engine

## What changed

The Tercüman engine at `tercuman.emdatra.org` now runs Turcuman `main` 736b81a (deployed 2026-12-22 15:47 UTC, mahfazapay 6553dc2, log d09755d). Against the previous deployment (b7a6008) it:

1. answers an empty recogniser commit that follows a non-empty partial with one "second try" on a new link (`STT_SECOND_TRY`, log line `stt_second_try {ms, bytes, result: text|empty|timeout|failed}`; when none is made, `stt_empty_commit {tried:false, reason: off|no_speech|still_running|already_tried}`);
2. keeps a number alone («250.») as speech, on the previous speaker's side, and treats the app's own number coming back as echo;
3. sends a finished sentence out as a final before the recogniser's commit ("early": `final` log line has `early:true`), when the sentence has two words after it and has been stable for 900 ms; it stops ("freezes") for the rest of the utterance chain when the running text stops agreeing with what went out; an utterance that opens while the app is speaking sends nothing early; at each endpoint where words had gone out, `early_reconciled {sent, removed, whole, frozen}`.

The spec paragraphs are in `/home/user/turcuman/docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§4 "Utterance boundaries", "Echo", and the ElevenLabs vendor note near the end). The measurement that motivated the change, with the method and the "before" numbers, is `/home/user/turcuman/docs/reports/2026-12-22-early-sentences-and-withdrawals.md`; the previous after-measurement (turns and echo) is `/home/user/turcuman/docs/reports/2026-12-22-turns-and-echo-after.md`. Read both before writing anything: they define the scenarios, the material and how each number was counted.

## Your job

Measure the same scenarios again on the live engine, as the app talks to it, and report before/after. Read-only: you change nothing on the server.

### How you run things on the server

Repository `/home/user/mahfazapay` (the owner's ops repository; read its `CLAUDE.md` first, it binds you). The one channel: edit `deploy/ops/task.sh`, commit, push to `main`; a self-hosted runner executes it on the server; the output comes back as a commit «سجل تشغيل الخادم (HH:MM UTC)» that rewrites `deploy/ops-log/latest.md` (pull to read it; the log is limited to about 200 kB). Pushing `task.sh` RUNS it on the server, so read every line of what you push.

The earlier measurement scripts are in that file's history; start from them, do not write a harness from nothing:
- `git show cca047b:deploy/ops/task.sh` and `git show 9f27868:deploy/ops/task.sh`: turns and echo after the change (S1 Turkish opener, S2 quick turns, S3 alternating turns, S4 the echo matrix with the app's own audio fed back; then E, the new scenarios: a long reply, speech going on during playback);
- `git show 3d45f75:deploy/ops/task.sh` and `git show 4c838f7:deploy/ops/task.sh`: the recogniser timelines (P), short replies through the live engine with a shadow recogniser on the same audio (W1), and the second try on what was lost (W3);
- `git show 6553dc2:deploy/ops/task.sh`: the deploy task (do NOT run it again; it is there to show how the engine's log lines are counted after a run, lines 700–735).

Rules that bind every script you push:
- Read-only: no file written outside a temporary directory you remove, no setting changed, no restart, no deploy step.
- Secrets arrive as environment variables (`TERCUMAN_*`). Never print one, not even shortened; no session ids, no addresses in the output.
- Only synthetic material made for the test (the sentences the earlier scripts use; generated voices). Nobody's real speech.
- End the script with `exit 0`; do not make HTTP 200 a success gate; read the effect, do not assume it.
- Keep the header comment of `task.sh` in Arabic, in the style of the earlier ones, saying what the run measures and that it touches nothing.
- One run at a time: wait for the log commit before pushing again. A run takes minutes; wait in stretches of a few minutes, never a tight loop.
- Money: the live services cost the owner. Keep this whole measurement under about 1.2 USD (speech generation, recognition minutes, translation), estimate each run before pushing it, and stop and report if you would pass it. Print in each run what it used (seconds of audio generated and recognised, sentences translated).

### What to measure

Each line names the "before" to compare with; find its exact method in the two reports and reuse it.

A. **Short replies through the engine** (W1 of the earlier report, conditions (i), (ii) and (iii): a short reply 0.3 s after playback, 2 s after playback, and with `speak:false`). Before: of 30 trials each, dropped as noise 8, 12 (+1 with no trace) and 5; «250.» was the word lost most (13 of 18). After: the same three conditions, 30 trials each if the budget allows, else 15: heard by the right speaker, dropped as noise, no trace; by word; and from the engine's log `stt_second_try` by result, the spread of its `ms`, and `stt_empty_commit` by reason.
B. **The deploy case** (W1's last two rows: the Turkish reply of the deploy task's first conversation, «Üçüncü kapıdan çıkın, durak sağ tarafta.», said by an Arabic voice and by native Turkish voices). Before: heard 0 of 6 and 2 of 5. After: the same, 6 and 6.
C. **One speaker talking on** (the monologues of P: several sentences with 0.3 s between them). Before: the first translation 14.9–19 s after the speech began. After: when the first translation text arrives, when the last one does, how many finals carried `early`, and whether any sentence is missing from the finals or said twice (compare the finals' text with what was said, word by word, as the earlier report did).
D. **Quick turns** (S2: turns with 0.3 s and 0.6 s between speakers). Before: 29 of 30 turns to the right side after plan 07; the first translation after 18–20 s. After: the same counts, plus turns missing from every final. In the deploy check one quick-turn conversation lost a one-word Arabic reply («تمام.» between two Turkish turns): find out, with the shadow recogniser on the same audio, whether the recogniser never wrote it or the engine removed it.
E. **The echo matrix** (S4: the app's own spoken translation fed back into the microphone). Before (after plan 07): merged 7, translated back 4, real turns lost 1, no loop, in 12 sessions. After: the same matrix, the same counts. Then three new shapes, 4 sessions each:
   - the translation the app speaks begins with a one- or two-word sentence («Merhaba.», «Tamam.», «Evet.») and has three sentences;
   - the same person goes on talking while the app speaks over them (the regime early sentences create);
   - a short word said just BEFORE the app starts speaking, with the echo then joining the same run.
   Count, from the engine's log and the client messages: finals in the language the app was speaking with `play:true`, utterances `dropped{echo}`, `echo_trimmed`, and anything translated back.
F. **A long monologue after a pause** (20 s of speech after 6 s of silence, 4 sessions): words said twice, words missing, `stt_second_try` lines with `bytes` at 256000.
G. **Numbers**: a bare «250.» as a reply to a question from the other side, in both directions, 6 times: is it a final, on which side, and is it spoken; and the app's own number fed back: is it dropped.
H. **Regression**: S1 (a Turkish opener, before 24 of 24) and S3 (alternating turns, before 22 of 24), a reduced run of 12 each is enough.

If the budget does not stretch to all of it, the order of importance is E, C, A, D, B, F, G, H; say what you cut.

### The report

Write `/home/user/turcuman-ios/docs/reports/2026-12-22-second-try-early-sentences-after.md` (English, the same shape as `2026-12-22-turns-and-echo-after.md`: a before/after table first, then what improved, what did not, what got worse, the new scenarios, what still leaks or is lost and why, the mahfazapay commits of each run with their log commits, the spend). Plain numbers with their denominators; say for each number how it was counted; when a result is one sample, say so. Do not commit in the Turcuman repository: the controller commits the report. In mahfazapay, your pushes to `main` are the runs themselves.

The controller will decide from section E whether early sentences stay on. State the facts that decision needs in one paragraph at the top: with early sentences, is the app translating its own voice more often than after plan 07, the same, or less; and in which shapes.

## Report back

Reply with ONLY, in under 20 lines: Status (DONE | DONE_WITH_CONCERNS | BLOCKED), the before/after numbers for A–H in one line each, the spend, anything you could not measure and why, and the report path.
