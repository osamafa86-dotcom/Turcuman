# Final-review fix wave (one commit on top of 782579a)

Branch `claude/tercuman-07-turns-and-echo`, engine only, no protocol change. Test-first where there is behaviour. Full suite and `tsc --noEmit -p .` clean before the commit. Do not push.

## A. The echo guard (`engine/src/echo/guard.ts`, `engine/test/echo.test.ts`)

**A1. A closed window is kept 45 s, not 5 s** (`CLOSED_KEEP_MS = 45_000`). The recogniser can hand a turn over up to ~35 s after it began, and `trim`, `playing` and the piece test all need the window then. Update the existing "kept 5 s" tests to the new value, and add:
- `a turn that ends long after the window closed is still trimmed`: spoken tr X; an utterance opens inside the window; the clock moves 20 s past the window's end; `trim` of «X. Faturayı bu hafta ödemeniz gerekiyor.» still keeps only the second sentence.

**A2. A heard run made only of digit words is never echo.** In the test that decides whether a run (or a whole text) is echo: when every word of the heard side, after the digit merge, is a digit word, the answer is no.
- Test `a number is never the echo of a word`: spoken «Kaç?»; heard inside the window «250. Aylık.» → kept whole. Spoken «Tamam.»; heard «250.» → `isEcho` false.

**A3. The edge rule.** For a text with two or more sentences, a run of sentences (at the start, at the end, or the whole text) is echo only if (a) the run passes the usual test, and (b) its first sentence and its last sentence each match the spoken text on their own: contiguous-run similarity (`similarity`, at any word count) at or above the threshold against that entry's words. A one-sentence text is tested as today. The whole text is tried first (all sentences as one run under this rule), then the longest start run, then the longest end run of what is left.
- Test `a short real sentence beside the echo is kept`: spoken tr «Tamam, yarın saat onda sendeyim inşallah.»; heard «Tamam, yarın saat onda sendeyim inşallah. Hayır. O saatte evde değilim.» → slice is «Hayır. O saatte evde değilim.».
- Test `an echo then a one-word reply keeps the reply`: same spoken; heard «Tamam, yarın saat onda sendeyim inşallah. Hayır.» → slice is «Hayır.» (before: dropped whole).
- Test `a real sentence before the echo keeps the whole text`: heard «Bir dakika. Tamam, yarın saat onda sendeyim inşallah. Faturayı bu hafta ödemeniz gerekiyor.» → kept whole (echo in the middle is not cut).
- The existing trim tests stay green.

**A4. Which windows count.** `trim` takes one more argument: `trim(lang, text, openedAt, opts?: { piece?: boolean; now?: number })`... choose the cleanest signature, but the rule is:
- the whole-text test and the start run of an ordinary utterance use the windows that hold `openedAt` (as today);
- the end run of any text, and every test of a cut-off piece (an utterance whose event had `splitFrom`), use the windows that overlap the time from `openedAt` to now (the time the final is tested).
- Test `echo at the end of a turn that began before the app spoke is cut off`: an utterance opens at t0; X (ar) starts playing at t0+2 s; the final at t0+8 s is «سؤال ثاني، قديش التأمين؟ X.» in Arabic where X is the spoken text → slice is the first sentence. And the same turn with only its own sentence (no X) is kept whole.
- Test `a one-sentence turn that began before the app spoke is never tested`: opens at t0, X plays from t0+2 s, final text equals X → kept whole (`isEcho` false): the rule "began inside" still protects it.
- Session test `a piece cut off a turn that began before the app spoke is still echo-tested`: guest starts a Turkish sentence; the Arabic translation X of an earlier utterance starts playing after that; the commit is «<Turkish sentence>. <X>.» → one `final` guest/tr and `dropped{echo}` for the Arabic piece.

**A5. `isEcho` is defined by `trim`:** true exactly when the kept range is empty (for an ordinary utterance). **A6.** When nothing is cut, `trim` returns `{ start: 0, end: text.length }`.

**A7. A switch.** New setting `ECHO_TRIM`, `on` | `off`, default `on` (`engine/src/config.ts`, parsed with `oneOf` like `TTS_TEXT_NORMALIZATION`; add it to `engine/.env.example` with one comment line). With `off` the guard cuts no sentences: a text is either all echo by the whole-text test as before this branch (no edge rule, windows that hold `openedAt`) or kept whole. Digits still compare loosely. Tests: config default/off/invalid; guard with trim off keeps «X. reply.» whole and still drops «X.».

## B. The segmenter (`engine/src/segment/segmenter.ts`, `engine/test/segmenter.test.ts`)

**B1. A sentence's language is the language of most of its words**, not of most of its characters: count the sentence's words by `wordLang` (a word with no language counts for neither); a tie or nothing gives none.
- Test `one long foreign word does not take a sentence from its speaker`: «رقمي على WhatsApp. ابعتلي رسالة لما توصل.» → one final me/ar, whole text. «بدي أجدد الإقامة. عندي randevu. بكرا الصبح بروح.» → one final me/ar.
- The measured-commit test (seven finals) stays green.

**B2. A group's speaker is its own language** when the group has one (the language that formed it); only a group with no language falls back to the existing `attribute`.
- Test: «نعم. Alo. Alo.» → one final me/ar.

**B3.** Call the alo check only for words of five letters or fewer (it runs inside the word-switch loop).

## C. The session (`engine/src/session/session.ts`, `engine/src/session/utterances.ts`, `engine/test/session.test.ts`)

**C1.** `play` is decided when the utterance opens (`echo.playing(openedAt)` at that moment) and stored on the utterance; the `final` and `dropped` log lines use the stored value. A drop of an utterance that never opened logs `play: false`; make the comment and the code agree.
**C2.** Pass what A4 needs (whether the utterance is a cut-off piece, and the time of the test).
**C3.** One test pins what a client sees for a several-piece commit: a partial for u1 with the whole text, then, in order, `final` u1 (first group only), `final` u2 … with their speakers, each preceded by the `state` messages the session sends today; assert the order of `final` ids and speakers and that every `translated` follows its own `final`.

## D. The spec (`docs/superpowers/specs/2026-12-15-tercuman-v1-design.md`, §4)

Re-wrap any paragraph you touch at the file's line width (about 120 columns), including the long line Task 3 left in "Limits".
- "Utterance boundaries": say that the word «alo» (also «ألو») has no language for the two-word switch either; and replace "Each sentence has the language carrying most of its characters, or none" with "Each sentence has the language of most of its words, or none".
- "Echo": replace "so a window is remembered for 5 s after it closes" with "so a window is remembered for 45 s after it closes". In the paragraph Task 2 added, state: a run made only of digits is never echo; a run of sentences counts as echo only when its first and its last sentence each match X's translation on their own; a kept text with no letters is `dropped{echo}`; the run at the end of a text, and an utterance cut off another one, are tested against the windows that overlap the time from its beginning to its final; `ECHO_TRIM=off` turns the cutting of sentences off.

## Commit

One commit: `engine: echo windows last as long as a turn; the edge rule; numbers are never echo; sentence language by words` with the two trailer lines your own instructions give you (a `Co-Authored-By:` line and `Claude-Session: https://claude.ai/code/session_01HY7py4mvkRbaDb3wMWqvGH`).

## Out of scope

State-message flicker per piece; the uncertain-word flag lost after trimming; protocol fixtures; anything in `ios/`, `android/`, `design/`, `deploy/`; the wire protocol.
