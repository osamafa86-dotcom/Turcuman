# Tercüman translation quality (Turkish → Arabic) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Arabic translations that read as natural spoken Arabic with no broken words, numbers spoken correctly, and no translation that waits more than about 3 s to start.

**Architecture:** The engine moves translation to a stronger Gemini model by configuration. It gets new Arabic-output rules in its system prompt, and asks the speech vendor to read numbers as words. A small wrapper around the translator switches to the fast model when the strong one has produced no text after 2.5 s, or failed before producing any.

**Tech Stack:** Node 22, TypeScript, vitest (`engine/`), `@google/genai`.

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` ("Translation" and "Speech" paragraphs of the engine section, and the Gemini vendor notes). This plan amends them in the same commits. The evidence is `docs/reports/2026-12-17-tr-ar-diagnosis.md`: the owner's paid key, 4 model configurations × 2 prompts × 9 Turkish sentences, the spoken Arabic fed back to a recogniser, and the end-to-end timings. The owner chose "the higher quality" (2026-12-17) over "the higher speed": first speech about 3 s after the speaker stops instead of about 1.75 s.

**Branch:** `claude/tercuman-06-translation-quality`, from `main` at `6afd47b`. Only `engine/`, `deploy/vps/engine.env` and the spec change.

## Global Constraints

- Translation model: `gemini-3.8-flash` at thinking level `low`. It answers HTTP 400 to `minimal`, so the two settings change together. They are set in `deploy/vps/engine.env` as `TRANSLATION_MODEL=gemini-3.8-flash` and `GEMINI_THINKING_LEVEL=low`. The code defaults stay as they are (`gemini-3.5-flash-lite`, `minimal`).
- Fast model: `gemini-3.5-flash-lite` at `minimal`. It carries the slow-start fallback, and it carries the flagged-word alternatives, which already run on it in production.
- Fallback trigger: no translation text after `2500` ms, or a failure other than a refusal before any text.
- A refusal (`translation_declined`) is never retried on the other model.
- Logs carry no text: the new log line is `translation_fallback` with `reason` = `slow` | `failed` only.
- Speech request: `apply_text_normalization: "on"` in every ElevenLabs text-to-speech request.
- The ar → tr and ar → en prompts do not change.
- Commit after every task with the session's two trailer lines. Push only the task branch.

## Review Focus

1. **The strong model answers just after the switch.** Its late text must never reach the session, and a late rejection must not become an unhandled rejection. Tested in Task 2 (`aLateAnswerFromTheSlowModelIsIgnored`).
2. **The conversation ends (abort) while waiting or during the fallback.** Expected: a quiet end, both requests aborted, and no fallback started after the abort. Tested in Task 2 (`anAbortBeforeTheSwitchStartsNoFallback`, `anAbortDuringTheFallbackEndsQuietly`).
3. **The strong model refuses the content.** Expected: `translation_declined` as today, not a second request. Tested in Task 2 (`aRefusalIsNotRetried`).
4. **English guest.** Expected: en → ar gets the general Arabic rules but none of the Turkish-specific lines. Tested in Task 1 (`englishToArabicHasNoTurkishLines`).
5. **The strong model fails at once** (400, 404, quota). Expected: the fast model translates, and one `translation_fallback` line with `reason: "failed"` is logged. Tested in Task 2 (`aFailureBeforeTextFallsBack`).

---

### Task 1: Natural spoken Arabic in the prompt, and numbers read as words

**Files:**
- Modify: `engine/src/translate/prompt.ts`, `engine/src/tts/elevenlabs.ts`, `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md`
- Test: `engine/test/translate.test.ts`, `engine/test/tts.test.ts`

**Interfaces:** `buildSystemPrompt(from: Lang, to: Lang): string` keeps its signature.

Rules for `buildSystemPrompt` when `to === "ar"`:
- The line `- Write the Arabic in simple Modern Standard Arabic.` is removed.
- In its place come these lines, in this order. Copy them verbatim; `{F}` is `NAMES[from]`.
  1. `- Translate everything the person said, every sentence and every detail, in the same order; never drop, shorten or summarise anything.`
  2. `- Write the Arabic as a fluent native speaker would say it aloud in this situation: clear, everyday Modern Standard Arabic that sounds spoken, not written, and that any Arab understands. Never use dialect words, even when the other person speaks dialect.`
  3. `- Rebuild each sentence in natural Arabic word order and idiom instead of following the {F} structure, and avoid stiff or bookish words.` When `from === "tr"`, the line instead reads: `- Rebuild each sentence in natural Arabic word order and idiom instead of following the Turkish structure (for example "-e kadar" before a deadline is قبل or بحلول, not حتى), and avoid stiff or bookish words.`
  4. When `from === "tr"`: `- The Turkish polite "siz" to one person is respect, not plural: address one person in the singular, in the masculine unless the conversation shows the listener is a woman.` Otherwise: `- Address one person in the singular, in the masculine unless the conversation shows the listener is a woman.`
  5. `- Say clock times the way Arabic speakers say them (14.30 → الثانية والنصف بعد الظهر); keep amounts, prices and percentages as the speaker said them.`
  6. Only when `from === "tr"`: `- Render Turkish titles the way Arabic speakers use them (Fatma Hanım → السيدة فاطمة, Ali Bey → الأستاذ علي) and write place names in their usual Arabic spelling (Beşiktaş → بشكتاش).`
- Every other line stays where it is, including the dialect line and `- Keep numbers as the speaker said them…`.

- [ ] **Step 1: Failing tests** in `engine/test/translate.test.ts`. Replace the two existing "Modern Standard Arabic" expectations (lines ~204 and ~216).
  - `turkishToArabicHasTheNaturalArabicLines`: `buildSystemPrompt("tr","ar")` contains lines 1, 2, the Turkish form of 3, the "siz" line, line 5 and line 6, and does not contain `simple Modern Standard Arabic`.
  - `englishToArabicHasNoTurkishLines`: `buildSystemPrompt("en","ar")` contains lines 1, 2, the `English structure` form of 3, the non-Turkish line 4 and line 5. It contains none of `siz`, `-e kadar`, `Hanım`, `Beşiktaş`.
  - `arabicToTurkishIsUnchanged`: `buildSystemPrompt("ar","tr")` equals the text the current code builds. Record it as a literal before you change the code. The same goes for `("ar","en")`.
  - `tts.test.ts`: the request body has `apply_text_normalization: "on"`. Add it to the existing body assertion.
- [ ] **Step 2:** `cd engine && npx vitest run test/translate.test.ts test/tts.test.ts`. Expected: the new tests fail.
- [ ] **Step 3:** Implement the rules above and `body.apply_text_normalization = "on"`.
- [ ] **Step 4:** Update the spec.
  - In "Translation", replace "output into Arabic is simple Modern Standard Arabic" with a sentence: output into Arabic is clear, everyday spoken Modern Standard Arabic, the whole message, in natural Arabic order; one person is addressed in the singular, masculine unless shown otherwise; clock times as Arabic speakers say them; from Turkish, "siz" is respect and titles and places take their Arabic forms.
  - In "Speech", add: the speech request asks the vendor to read numbers, times and amounts as words (`apply_text_normalization: "on"`); without it, digits were misread (09:30 → 3:00, 250 → 150), as the diagnosis report shows.
- [ ] **Step 5:** `cd engine && npx vitest run && npx tsc --noEmit -p .`. Expected: everything passes, no type errors.
- [ ] **Step 6: Commit:** `engine: natural spoken Arabic in the prompt; numbers read as words`.

### Task 2: The fast model takes over a slow or failed start, and the strong model is configured

**Files:**
- Create: `engine/src/translate/first-text-fallback.ts`, `engine/test/first-text-fallback.test.ts`
- Modify: `engine/src/config.ts`, `engine/src/translate/index.ts`, `engine/src/main.ts`, `deploy/vps/engine.env`, `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md`
- Test: `engine/test/config.test.ts`, `engine/test/make-translation.test.ts`

**Interfaces:**
- Consumes: `Translator`, `TranslateRequest`, `TranslationError` from `engine/src/translate/types.ts`.
- Produces:
  - `export class FirstTextFallback implements Translator { constructor(primary: Translator, fallback: Translator, firstTextMs: number, onFallback: (reason: "slow" | "failed") => void) }`
  - `Config.translationFallbackModel: string`: env `TRANSLATION_FALLBACK_MODEL`, default `"gemini-3.5-flash-lite"`. `""` means no fallback.
  - `Config.translationFallbackThinkingLevel`: env `TRANSLATION_FALLBACK_THINKING_LEVEL`, same values as `GEMINI_THINKING_LEVEL`, default `"minimal"`.
  - `Config.translationFirstTextMs: number`: env `TRANSLATION_FIRST_TEXT_MS`, int, default `2500`, range 500–10000.
  - `makeTranslation(cfg: Config, log?: LogFn)`.

Rules for `FirstTextFallback.translate(req, signal)`:
1. Start `primary.translate(req, primarySignal)`. `primarySignal` aborts when `signal` aborts, or when this wrapper gives up on the primary.
2. The first non-empty delta from the primary before `firstTextMs`: yield it, then every later delta from the primary. An error after that propagates unchanged, as today.
3. `firstTextMs` passes with no non-empty delta: abort the primary, call `onFallback("slow")`, then yield from `fallback.translate(req, signal)`.
4. The primary throws before any non-empty delta:
   - a `TranslationError` with code `translation_declined` is rethrown;
   - any other error calls `onFallback("failed")`, then the fallback runs;
   - the primary ending with no text at all counts as `failed` too.
5. `signal` aborts at any point: end quietly, abort the primary, and start no fallback. An abort during the fallback ends it quietly, because the fallback's own contract does that.
6. Whatever the primary does after the switch is ignored. The pending `next()` is given a no-op catch, so a late rejection is never unhandled.
7. The timer is cleared on every path.

Wiring in `makeTranslation`, Gemini case:
- The main translator is `GeminiTranslator(client, cfg)`.
- When `cfg.translationFallbackModel` is not `""` and differs from `cfg.translationModel`:
  - the translator becomes `new FirstTextFallback(main, new GeminiTranslator(client, fast), cfg.translationFirstTextMs, reason => log?.("translation_fallback", { reason }))`, where `fast = { ...cfg, translationModel: cfg.translationFallbackModel, geminiThinkingLevel: cfg.translationFallbackThinkingLevel }`;
  - the alternatives use `GeminiAlternatives(client, fast)`.
- Otherwise both stay as they are today. The Claude case is unchanged.
- `main.ts` passes its `log` to `makeTranslation`.

`deploy/vps/engine.env` gets `TRANSLATION_MODEL=gemini-3.8-flash` and `GEMINI_THINKING_LEVEL=low`, with a one-line comment that names the diagnosis report and says the level must be `low` for this model.

- [ ] **Step 1: Failing tests** in `engine/test/first-text-fallback.test.ts`. Use fake translators: async generators driven by deferred promises. Use vitest fake timers.
  - `aFastFirstTextKeepsThePrimary`: the primary yields "a" at 100 ms, then "b". The output is "ab". The fallback is never called, and `onFallback` is never called.
  - `aSlowStartSwitchesToTheFallback`: the primary yields nothing by 2500 ms. Its signal is aborted, `onFallback("slow")` is called once, and the output is exactly the fallback's text.
  - `aLateAnswerFromTheSlowModelIsIgnored`: after the switch, the primary yields "late" and then rejects. The output has only the fallback's text, and no unhandled rejection occurs (fail the test on `unhandledRejection`).
  - `aFailureBeforeTextFallsBack`: the primary throws `TranslationError("translation_failed")` at 50 ms. `onFallback("failed")` is called, and the fallback's text comes out without waiting for 2500 ms.
  - `aRefusalIsNotRetried`: the primary throws `TranslationError("translation_declined")`. The same error is thrown, and the fallback is not called.
  - `anEmptyPrimaryFallsBack`: the primary ends with no delta, or only `""`. `onFallback("failed")` is called and the fallback runs.
  - `anErrorAfterTextPropagates`: the primary yields "a" and then throws `translation_failed`. The consumer sees "a" and then the error. No fallback runs.
  - `anAbortBeforeTheSwitchStartsNoFallback`: the outer signal aborts at 1000 ms. The iteration ends quietly, the primary's signal is aborted, and at 2500 ms nothing starts.
  - `anAbortDuringTheFallbackEndsQuietly`: after the switch, abort. The fallback receives the aborted signal and the iteration ends quietly.
  - In `config.test.ts`: the three settings' defaults; `TRANSLATION_FIRST_TEXT_MS=100` rejected as out of range; `TRANSLATION_FALLBACK_MODEL=""` accepted.
  - In `make-translation.test.ts`:
    - with the defaults, the translator is the plain `GeminiTranslator` (the model and the fallback are the same);
    - with `TRANSLATION_MODEL=gemini-3.8-flash`, the translator is a `FirstTextFallback` and the alternatives use the fast model (assert through the request the fake client receives, or the alternatives' config);
    - with `TRANSLATION_FALLBACK_MODEL=""`, there is no wrapper.
- [ ] **Step 2:** `cd engine && npx vitest run test/first-text-fallback.test.ts test/config.test.ts test/make-translation.test.ts`. Expected: fail.
- [ ] **Step 3:** Implement the rules above.
- [ ] **Step 4:** Update the spec.
  - In "Translation", add the fallback rule in one sentence, with the 2500 ms trigger, the no-retry rule for refusals and the `translation_fallback` log line.
  - In the Gemini vendor notes, add: the deployed model is `gemini-3.8-flash` at `low`, chosen on 2026-12-17 by measurement with the owner's paid key. It gave 0 broken words in 36 outputs against 9 in 54 for flash-lite, first text in 1.68 s median and 2.39 s at the 90th percentile, and 2 of 36 requests stalled 8.6 s and 13.1 s, which the fallback caps. The alternatives stay on the fast model.
- [ ] **Step 5:** `cd engine && npx vitest run && npx tsc --noEmit -p .`. Expected: everything passes.
- [ ] **Step 6: Commit:** `engine: the fast model takes over a slow or failed start; translation on gemini-3.8-flash`.

---

## Rulings made while writing this plan (controller's calls, not the owner's words)

- **The model is set in `engine.env`, not as a code default.** A rollback to the fast model is then one line on the server, and the tests keep their current defaults. If wrong: one default to change.
- **The alternatives stay on the fast model.** They are not on the live path, they work on it in production today, and the strong model was not measured in JSON mode. If wrong: alternatives a little less apt.
- **The fallback is sequential, not a race.** At 2.5 s the slow request is abandoned and the fast model asked, rather than both kept running and the first answer taken. This is simpler, there is one bill per utterance in most cases, and the cap measured at about 3 s either way. If wrong: an occasional good late answer from the strong model is lost.
- **Masculine by default when addressing one person.** This is the measured prompt's default for Arabic, where the masculine is the unmarked form. If wrong: a setting for the listener's gender, sent with `hello`, is the proper fix later.
- **The Turkish-specific lines appear only for Turkish → Arabic.** English → Arabic gets the general lines. The English variant was not measured. If wrong: English → Arabic keeps its current quality.

## After the tasks

1. Final whole-branch review.
2. Merge to `main`.
3. Deploy through the infrastructure repository's deployment task (`git show a3f710a:deploy/ops/task.sh`, with a header line for this run). Its live dialogue prints the translation timings and the spoken audio's start.
4. Run the end-to-end Turkish material through the live engine again (the e2e part of the diagnosis task `0638cf0`) and compare: broken words, naturalness, end of speech → first audio. Expected: about 3 s median, no translation slower than about 3.5 s, and numbers spoken as said.
5. Tell the owner in Arabic what changed and what to try.
