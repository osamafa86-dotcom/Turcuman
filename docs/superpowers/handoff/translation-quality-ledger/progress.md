# SDD ledger — plan: docs/superpowers/plans/2026-12-17-tercuman-06-translation-quality.md

Spec: docs/superpowers/specs/2026-12-15-tercuman-v1-design.md (Translation, Speech, Gemini notes); evidence docs/reports/2026-12-17-tr-ar-diagnosis.md. Owner chose "الجودة الأعلى" 2026-12-17.
Branch claude/tercuman-06-translation-quality from main 6afd47b; plan commit 26c3931.

## Pre-flight
| Check | Finding |
|---|---|
| GeminiTranslator/Alternatives take cfg per instance (gemini.ts:74,133) | a cfg copy for the fast model works |
| LogFn lives in src/server.ts:27 | type-only import into translate/index.ts is fine |
| Existing `translationFallbacks` (Claude server-side fallback) | different setting; new names say Model/ThinkingLevel/FirstTextMs |
| tts.test.ts:108 asserts the whole body with toEqual | Task 1 must add the field there |
| translate.test.ts:204,216 assert "Modern Standard Arabic" | Task 1 replaces them |
- Ruling: plan rulings (env-set model, alternatives on fast model, sequential fallback, masculine default, Turkish-only lines) stand as written in the plan — cost if wrong: listed there.
- Task 1: dispatched (sonnet), BASE 26c3931, implementer agent a7ab0e7122e86a5c4.
- Task 1: implementer DONE at 4bdae1a (688 engine tests, tsc clean).
- Task 1: reviewer dispatched (sonnet), agent acfdaed921396d36e.
Task 1: complete (commits 26c3931..4bdae1a, review clean)
- Deferred minors (Task 1 review): n1 prompt test constants are hand copies of the source lines; n2 the "every spec rule" prompt test no longer checks the Arabic-output wording (covered by the tr→ar test).
- Ruling: the reviewer's trailer finding (expected "Sonnet") is dismissed — the session attribution names Opus 5.5 — cost if wrong: one trailer line.
- Task 2: dispatched (sonnet), BASE 4bdae1a, implementer agent a8b7c9076edada056.
- Task 2: implementer DONE at 908cc7e (702 engine tests, tsc clean; TRANSLATION_FALLBACK_MODEL read raw so "" disables, as the brief requires).
- Task 2: reviewer dispatched (opus, async logic), agent a74da1da168489749.
Task 2: complete (commits 4bdae1a..908cc7e, review clean)
- Deferred minors (Task 2 review): n3 aLateAnswerFromTheSlowModelIsIgnored never reaches its rejection (add a primary that throws after the switch without yielding); n4 the abort-resolver listener on the outer signal is never removed (first-text-fallback.ts:29-31); n5 make-translation test does not assert the fallback request's model/level nor the translation_fallback log line; n6 config.ts:142 docstring "blank counts as unset" and engine/.env.example lack the three new settings (an empty TRANSLATION_FALLBACK_MODEL= turns the fallback off); n7 the abandoned primary is never return()ed (relies on its abort).
- Final whole-branch review dispatched (fable) on review-6afd47b..908cc7e.diff, agent a71bd274cb79cf641.
- Final review (fable): Ready to merge: With fixes. No Critical; Important: (1) the fallback hides a broken primary — log model/fallbackModel/levels in `listening`, and the deploy check counts translation_fallback by reason against translated; (2) .env.example/config docstring/README lack the new settings and the off switch. Triage: fix n5 and n6 before merge; n1–n4, n7 stay deferred.
- Ruling: one fix wave (resume the Task 2 implementer) with Important 1 (engine half), Important 2, n5, plus three cheap minors — TTS_TEXT_NORMALIZATION on|off setting (default on) so the speech change rolls back in one line, a try/catch around the fallback log call, the spec's refusal sentence narrowed to "before the switch", and one engine.env comment that a Claude switch also needs TRANSLATION_MODEL removed — cost if wrong: a slightly larger fix diff to re-review.
- Ruling: the deploy-check half of Important 1 (count translation_fallback by reason, confirm the model from `listening`, an ar→tr sentence with numbers, audio.start timing) is done in the infrastructure deploy task, not in this repo — cost if wrong: none; it is where the live check lives.
- Fix wave: dc128a7 (706 tests, tsc clean); all 7 items reported done.
- Scoped re-review of the fix wave (908cc7e..dc128a7): all 7 findings ADDRESSED, no new breakage, no out-of-scope observations.
- Merged: origin/main fast-forwarded 6afd47b..dc128a7 (706 engine tests, tsc clean on dc128a7).
- Deployed: mahfazapay 1079b2d, log 70705f6 (18:57 UTC), exit 0. listening line = gemini-3.8-flash/low, fallback gemini-3.5-flash-lite/minimal (the script's ✗ on that line is a case-pattern bug in the check: adjacent `" a "*" b "` patterns need two spaces — fix in the next ops run). Secrets file holds 3 keys, no translation override. tr→ar (8 diagnosis sentences): natural, singular, times and prices in words, no broken words, no Latin leak; first audio median ≈3.2 s, max 4.04 s. ar→tr 3.00/2.59 s (was 1.77/1.57); en ptt 1.95/1.94 s. translation_fallback slow ×2 of 13 translated (15 %, above the 10 % target; both fallbacks good quality), failed ×0, translation_failed ×0, tts_voice_fallback ×0. No translation held a digit, so the listen-back had nothing to check.
- Ruling: keep TRANSLATION_FIRST_TEXT_MS at 2500 despite 2/13 slow fallbacks — n=13 is small, both fallback translations were good under the new prompt, and the reviewer's advice is to re-check the rate in the first days of real use and raise to 3000 only if it stays well above 10 % — cost if wrong: about 1 in 7 sentences waits ≈4 s and gets flash-lite quality until the setting is raised (one line in engine.env).
- Observation (pre-existing, not this plan): conversation 1's Turkish sentence (Arabic woman voice speaking Turkish, clean synthetic audio) was dropped as "noise" — the recogniser showed a partial at 1.52 s and withdrew it (R39); it passed in the 18:01 run. Candidate follow-up: count R39 withdrawals in real sessions; if engine-side, keep the last partial instead of losing the sentence.
- Spend this plan: diagnosis ≈$0.5–0.8 + deploy check ≈$0.1 — inside the owner's $10 cap.
