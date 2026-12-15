# Task 12a report: live vendor bench, text stage

Status: DONE_WITH_CONCERNS. The concerns are listed at the end. None of them blocks the controller's live run.

Branch `claude/tercuman-01-engine`. Commits `49651a4..8214714`:

- `6703acd` translate: optional per-instance request speed for ClaudeTranslator and ClaudeAlternatives
- `8214714` bench: live vendor bench, text stage (12a) and the full-stage skeleton

The base was 8216023 when the work started. During the work the controller committed handoff `49651a4` (docs only), and my commits are on top of it. I made no live vendor calls. Nothing under `.superpowers/` was committed, and nothing was pushed.

## What was built

### `pnpm --filter engine bench -- <args>` (`engine/bench/live.ts`, run with tsx)

**Flags**

- `--stage text|full`
- `--models` (default `claude-opus-5-5@low,claude-opus-5-5@low+fast,claude-sonnet-5-5,claude-haiku-5-5`). Each spec is `model[@effort][+fast]`.
- `--tts-models` (default `eleven_flash_v2_5,eleven_v4_turbo`)
- `--limit <n>`
- `--max-usd <n>` (default 2)
- `--out <file>`
- `--audio <dir>` (full stage only, and required there)

`--help` prints the usage. Unknown or duplicate flags, a bad effort, a bad number, `--audio` without `--stage full`, and `--stage full` without `--audio` all print the error and the usage, then exit 64. A missing env var prints `config: missing required environment variables: …`, which names the variables but never their values, then exits 64. pnpm passes a literal `--` to the script, and the parser ignores it.

**Text stage** (`bench/text.ts`)

1. Each sentence goes to each candidate in turn: sentence 1 to every candidate, then sentence 2, and so on. A stop at the cap therefore leaves comparable rows for every candidate.
2. Each translation goes through the real `ClaudeTranslator` with a `ConversationContext` per candidate and language pair, as the session keeps it.
3. A flagged sentence also goes through the real `ClaudeAlternatives`, started at the same time as the translation. It gets the clean sentence and the word, as the session sends them.
4. Each speech model then speaks, through the real `ElevenLabsTts`, the first sentence (from `SentenceChunker(TTS_MIN_CHUNK)`) of the clean translation from the first candidate that translated the sentence. Every speech model therefore reads the same text. The request uses voice "calm" at rate 1.

**Rows.** Each row has: candidate, id, pair, `send→first text ms`, `send→full translation ms`, `send→options ms`, `text→first audio ms`, source, translation and a note. The note gives the delta count, the kept marked word or the marker failure reason, the options or the options error, error codes, and for speech the source candidate, the audio seconds and the plausibility. The median and p90 (nearest rank) table has one row per candidate and per speech model.

**Contract lines** (`ok` / `FAIL <reason>` / `skip`):

- `streams`: long sentences (12+ words) arrive in more than one delta. At least one long sentence must, and at least half of them must.
- `markers`: exactly one balanced `⟦ ⟧` pair around a word containing one of the sentence's `expect` stems, in at least ceil(0.9 × n) of the flagged sentences. Missed ids are listed.
- `<model> <lang> pcm`, for ar, tr and en with each speech model: the byte length is even, the clip is not only silence, and the duration (bytes ÷ 48000) is within 0.3–3× of words ÷ 2.5 per second.
- `errors reported`: every vendor error became a row note with its code, and none was thrown.

**Exit codes**

- 0: every check passed (`ok` or `skip`)
- 1: a check printed `FAIL`
- 2: the cost cap stopped the run (2 wins over 1)
- 64: usage or config error

Progress lines go to stderr and hold ids, durations and error codes only. The report goes to stdout and to `--out` when given.

**Full stage skeleton** (`bench/full.ts`). It runs only with `--stage full`. It contains:

- 16 kHz s16le mono WAV parsing (RIFF chunks, PCM or extensible format, with clear errors) and raw `.pcm` loading.
- The clip language comes from the file name (`ar-`, `tr-`, `en-`). For Arabic clips, `ar-tr-` or `ar-en-` sets the guest language (Turkish when the name says nothing).
- Drift-free 40 ms frame pacing.
- The Soniox contract run and checks as functions: config accepted, language tags (90% of tokens), confidence on every token, finalize gives an endpoint, and newest model (a `skip` telling you to check it by hand when no model list is given).
- `runClipThroughSession`: the real `Session` with playback reports, and rows taken from `timing` messages (endpoint→first text, endpoint→first audio).
- The run plan: every candidate with the first speech model, plus every other speech model with the first candidate.
- Soniox seconds are reserved and settled through the guard.

`realWiring` uses `sonioxFactory(cfg)`. The full stage was tested only against fakes.

### Cost guard (`bench/cost.ts`, `bench/prices.json`)

`prices.json` has `checked: "2026-12-15"`, source URLs, the Claude prices from the notes (Opus 5.5 4/20 and fast 8/40, Sonnet 5.5 2/10, Haiku 5.5 0.10/0.50), and `null` for ElevenLabs and Soniox with a `todo` note.

**Fallbacks for a null or unknown price** (each prints one warning):

- ElevenLabs: $0.30 per 1k characters
- Soniox: $1 per hour
- an unknown Claude model: $16 / $80 per MTok

**Before each request** the guard reserves an upper bound:

- Claude: (bytes of the JSON of system + messages, plus 200) input tokens + `max_tokens` output tokens, at the model's rate (the fast rate for fast requests).
- ElevenLabs: the characters (code points) of the text.
- Soniox: the clip seconds plus the tail.

If spent + held + bound would pass `--max-usd`, the request is not sent. Instead a `BudgetExceeded` is thrown through the adapter, so it arrives wrapped as the adapter's own typed error with the cause kept. The stage stops cleanly, prints the summary, the estimate and `stopped: cost cap: <what> (up to $x) would take the estimate past $cap`, and exits 2.

**After each request** the guard settles the reservation with the measured amount:

- Claude: from `message_start` (input and cache tokens only; its `output_tokens` is a placeholder) and the cumulative `message_delta` usage.
- Server-side fallback hops (`usage.iterations`): each hop is priced at its own model.
- Cache writes are priced at 1.25× the input rate and cache reads at 1× (an overestimate).
- If no message was started (an HTTP error), the cost is $0. If a stream broke after it started, `max_tokens` of output is charged.
- ElevenLabs is charged only on a 2xx response.

### Translator change (commit `6703acd`)

`ClaudeTranslator` and `ClaudeAlternatives` take an optional third constructor argument, `{ speed?: "fast" | "standard" }`. It is sent as the top-level `speed` on both the beta (fallback) path and the plain path. Without it, no `speed` field is sent, so the engine's defaults are unchanged. `TRANSLATION_MAX_TOKENS` (4096) and `ALTERNATIVES_MAX_TOKENS` (1024) are now exported for the guard.

### `bench/sentences.json`

60 sentences:

- 20 in Levantine Arabic (`ar-01..10` go to Turkish, `ar-11..20` go to English)
- 20 in Turkish (to Arabic)
- 20 in English (to Arabic)

The scenes are the flat, taxi, shop, pharmacy, hotel and appointment call. Each sentence is 4–25 words. The set has numbers and prices as they are said, names, questions, and one quoted-speech sentence per language (ar-07, tr-10, en-15).

10 sentences are flagged as `⟦word⟧` with `expect` stems:

- Arabic: ar-03, ar-05 (to Turkish) and ar-12, ar-14 (to English)
- Turkish: tr-03, tr-06, tr-12
- English: en-02, en-06, en-10

The file is ordered round-robin, so `--limit 6` covers every pair and contains a flagged sentence. `bench/sentences.ts` validates the set on load and lists every problem it finds.

### `bench/README.md` and `.gitignore`

The README covers:

- how to run each stage
- the flags and exit codes
- the env vars needed per stage
- dummy keys behind an injecting proxy
- `NODE_USE_ENV_PROXY=1` for Node's fetch
- the cost guard and its limits
- the expected size of a default run
- the file naming for `audio/`
- that full-stage reports contain transcripts of private recordings

`.gitignore` now has `engine/bench/audio/` (`*.wav` and `*.pcm` were already ignored).

## Files

- `engine/src/translate/claude.ts` (modified)
- `engine/test/translate.test.ts`, `engine/test/alternatives.test.ts` (one speed test each)
- `engine/package.json` (`bench` script), `engine/tsconfig.json` (now includes `bench`), `.gitignore`
- `engine/bench/`: `live.ts`, `run.ts`, `args.ts`, `cost.ts`, `checks.ts`, `report.ts`, `text.ts`, `full.ts`, `sentences.ts`, `sentences.json`, `prices.json`, `README.md`
- `engine/test/bench.test.ts` (52 tests), `engine/test/bench-stage.test.ts` (11 tests), `engine/test/bench-fakes.ts` (shared fakes)

## Tests and checks run

- Baseline before any change: `pnpm --filter engine test` gave 13 files and 467 tests passed. Typecheck was clean.
- Final: `pnpm --filter engine typecheck` is clean. `pnpm --filter engine test` gives **15 files, 532 tests passed**.
- `pnpm --filter engine build` is clean. The build config includes only `src`, so bench code is not part of `dist`.
- `bench.test.ts` covers:
  - argument parsing (defaults, specs, every error)
  - `benchConfig` and `candidateConfig`
  - median and p90
  - the row and summary printer (exact lines)
  - marker-kept counting and its reasons
  - the streaming check
  - PCM plausibility (odd length, silence, the ratio bounds)
  - the speech and error checks
  - the cost guard: reservations, stop before the cap, settle once, rates and fallback warnings, the upper bound
  - the metered Claude client: usage, fast price, fallback hops, HTTP error = $0, a broken stream = `max_tokens`, a refused request is never sent
  - metered fetch: characters, a non-OK response = $0, a refused request becomes a TtsError
  - exit codes
  - the sentence set (counts, pairs, words, quotes, questions, scenes, flag spread, validation messages)
- `bench-stage.test.ts` covers:
  - the text stage through `runBench`, using the real translator classes over fakes:
    - rows, summary, all ok, exit 0, the `--out` file, and the context per pair
    - dropped markers and silent speech: exit 1
    - a refusal, an HTTP error and a speech 500 each reported in their row
    - the cost cap: exactly 8 requests sent, exit 2, the estimate and the stop line printed
  - the real wiring (Anthropic SDK and ElevenLabsTts) against a stub fetch: model, effort, `speed: "fast"`, `fallbacks` and its beta header (only on non-Haiku models), usage pricing, speech URL and body
  - the full-stage skeleton: WAV parsing, clip loading, Soniox contract functions, a clip through a real Session with fakes, and `runBench --stage full` with fakes
- Smoke run of the real entry point with dummy keys, `ANTHROPIC_BASE_URL` and `ELEVENLABS_BASE_URL` pointed at a stub server on 127.0.0.1 (a scratchpad script, not committed). Both runs used `--limit` and the stub answers:
  - `--limit 6`, Opus `+fast` and Haiku: prices and sentences loaded through `import.meta.url`, the rows and cost were printed, the `--out` file matched stdout byte for byte, and the null ElevenLabs price printed its warning. The exit code was 1, which is correct: the stub returns `⟦anahtar⟧` for en-02, so the markers check fails as it should.
  - `--limit 2`: exit 0. The stub log shows Opus requests with `anthropic-beta: server-side-fallback-2026-07-01` and `speed: fast` when asked, and Haiku requests with no beta header and no `fallbacks`.

## Decisions

1. **Per-instance speed** is a third constructor argument, not a config field. A config field would add an env var to the engine. This keeps production untouched.
2. **Model and effort per candidate** come from `candidateConfig(cfg, c)` (a config copy). The engine's classes already read both from config, so no class change was needed for them.
3. **Claude Haiku gets `TRANSLATION_FALLBACKS=none` in the bench.** The claude-api skill says Haiku 5.5 has no server-side fallback and that `fallbacks` should not be sent to it. With `"default"` the request is accepted but has no effect; a fallback list would get a 400. The settings line says `fallbacks: default, none for claude-haiku`. All other candidates use the engine's setting (default on).
4. **The marker check uses `expect` stems** in the sentence file: the marked text must contain one of them after the engine's `normalizeForCompare` (no Arabic diacritics or tatweel, one alef form, no circumflex, no punctuation, Turkish-aware lower case). This tests "kept around the matching word" without an exact-word match that would fail on inflection.
5. **The streaming rule** is "at least one and at least half of the long sentences". One quick single-delta reply does not fail a model, but a model that never streams does.
6. **One speech text for all speech models**: the first successful candidate's first sentence. This keeps the speech-model comparison fair.
7. **No plan-alias flags** (`--model`, `--effort`, `--tts-model`, as the brief writes them): `--models model@effort` and `--tts-models` cover them, as the notes specify.
8. **Fallback prices are deliberately high**, so a null price cannot let a run spend past the cap.

## Concerns

1. **ElevenLabs and Soniox prices are `null`.** Until the controller fills them in, speech is counted at $0.30 per 1k characters. That is about $1.35 per speech model for all 60 sentences, so the **default $2 cap will probably stop a full default run** (4 candidates: 280 Claude requests, 120 speech requests). Fill in the prices, or start with `--limit 6`, and raise `--max-usd` as needed. Each Claude reservation is large (Opus fast at 4096 output tokens is about $0.17), so a run stops somewhat before the cap.
2. **The guard can be exceeded in two ways.** It counts an Anthropic SDK retry (`maxRetries: 1`, the engine's setting) as one request. A server-side fallback hop is priced after the fact from `usage.iterations`, so one refused-then-fallen-back request can cost more than its reservation.
3. **Live use needs `NODE_USE_ENV_PROXY=1`** behind the sandbox proxy (Node 22.23 honours it), and `VOICE_CALM_ID` must be a real ElevenLabs voice id: there is no default.
4. **The full stage has not been run against Soniox.** Its timings are endpoint→…, measured from the recogniser's final, not from the real end of speech. Full-stage reports contain transcripts of the private recordings (the plan asks for heard text in the rows). The README says to keep such a `--out` file out of the repository unless the speakers agree.
5. **The cost-cap test depends on the system prompt's length.** The stage test expects exactly 8 requests under a $0.15 cap, because each reservation includes the bytes of the system prompt. A much longer or shorter system prompt would move that count, and the test would need a new number.
