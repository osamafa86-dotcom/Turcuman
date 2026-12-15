# Live vendor bench

`bench/live.ts` sends real requests to the vendors the engine uses and prints how long they take,
whether they keep the engine's contract with them, and what the run cost. It spends money: read
"Cost guard" before the first run. The unit tests (`pnpm --filter engine test`) never call a vendor;
only this command does.

```
pnpm --filter engine bench -- --help
pnpm --filter engine bench -- --stage text --limit 6 --max-usd 0.5
pnpm --filter engine bench -- --stage text --out ../docs/reports/bench-text.md
pnpm --filter engine bench -- --stage full --audio bench/audio
```

pnpm passes the `--` through to the script; the bench ignores it. The script runs in `engine/`, so
relative paths in `--out` and `--audio` start there.

## Stages

**`--stage text`** (the default) needs no audio and no Soniox. It reads the written sentences in
`bench/sentences.json` and, for each one:

1. sends it to every translation candidate (`--models`) through the real `ClaudeTranslator`, with
   the conversation context the session would send (the last `CONTEXT_EXCHANGES` exchanges of that
   candidate and language pair). A sentence with a flagged word (`⟦word⟧`) also goes to the real
   `ClaudeAlternatives`, at the same time, as the session does it;
2. speaks the first sentence of the translation with every speech model (`--tts-models`) through
   the real `ElevenLabsTts`. The text comes from the first candidate that translated the sentence,
   so every speech model reads the same words.

The candidates take turns sentence by sentence, so a stop at the cost cap leaves comparable rows
for all of them.

Columns: `send→first text ms` (request sent to the first visible translated text),
`send→full translation ms`, `send→options ms` (alternatives, flagged sentences only) and
`text→first audio ms` (speech request sent to the first audio bytes). Then the median and p90 of each
column per candidate and per speech model.

Contract lines (`ok`, `FAIL <reason>`, or `skip`):

- **streams**: for each candidate, long sentences (12 words or more) arrive in more than one text
  delta: at least one of them, and at least half;
- **markers**: for each candidate, the translation keeps `⟦ ⟧` around one word that matches the
  `expect` list of the sentence, in at least 9 of every 10 flagged sentences;
- **pcm**: for each speech model and each language (ar, tr, en), the audio is plausibly 24 kHz
  s16le mono: an even number of bytes, not only silence, and a duration (bytes ÷ 48000) between
  0.3× and 3× of an estimate at 2.5 words per second;
- **errors reported**: a refusal or a failed request shows up in its row with its error code; the
  bench does not throw and goes on with the next sentence.

**`--stage full`** (part 12b) sends recorded speech through the real `Session` with the real Soniox
recogniser. It opens a WebSocket to Soniox, so it runs only on a host that can reach Soniox directly
(the deployed engine host), never through an HTTPS-only proxy. It needs `--audio <dir>`; nothing
runs it without `--stage full`. It first checks the Soniox contract on one clip per language
(config accepted, languages tagged, confidence on every token, finalize gives an endpoint), then
plays each clip in real time (40 ms frames) through a session for every candidate with the first
speech model, and for every other speech model with the first candidate. Its rows are timed from
the recogniser's final (`endpoint→first text ms`, `endpoint→first audio ms`); real end of speech is
not measured yet.

## Flags

| flag | default | what it does |
|---|---|---|
| `--stage text\|full` | `text` | the stage to run |
| `--models <list>` | `claude-opus-5-5@low,claude-opus-5-5@low+fast,claude-sonnet-5-5,claude-haiku-5-5` | translation candidates, comma separated. Each is `model[@effort][+fast]`: `@low` sets the effort, `+fast` sends `speed: "fast"` (Claude Opus 5.5 only). Without `@effort` the request uses `TRANSLATION_EFFORT`. |
| `--tts-models <list>` | `eleven_flash_v2_5,eleven_v4_turbo` | ElevenLabs model ids, comma separated |
| `--limit <n>` | all | only the first n sentences (text) or clips (full). The first six sentences cover every language pair and a flagged word. |
| `--max-usd <n>` | `2` | the cost cap, in US dollars |
| `--out <file>` | none | also writes the report (tables, contract lines, cost) to this markdown file |
| `--audio <dir>` | none | full stage only: the clips |

Exit codes: `0` every contract line ok; `1` a contract line failed; `2` the cost cap stopped the
run; `64` a bad command line or a missing environment variable.

Progress lines go to stderr, the report to stdout.

## Keys and environment

The bench reads the engine's own environment variables (`src/config.ts`), never a file:

- text stage: `ANTHROPIC_API_KEY`, `ELEVENLABS_API_KEY`, `VOICE_CALM_ID` (the voice every speech
  request uses, at rate 1);
- full stage: also `SONIOX_API_KEY` and `VOICE_CLEAR_ID`.

Other engine settings apply as in production: `TRANSLATION_EFFORT`, `TRANSLATION_FALLBACKS`
(server-side refusal fallback, on by default; Claude Haiku has none, so its requests go without
it), `CONTEXT_EXCHANGES`, `TTS_MIN_CHUNK`, `ELEVENLABS_BASE_URL`, `SONIOX_MODEL`. The Anthropic
client has the engine's settings: 8 s timeout, one retry.

Behind a proxy that adds the API keys to requests itself, any non-empty dummy value works, for
example `ANTHROPIC_API_KEY=dummy`. Never put a real key in a file in this repository.

Node's built-in `fetch` (used by the Anthropic SDK and by the ElevenLabs adapter) ignores
`HTTPS_PROXY` unless told otherwise. Behind an HTTPS proxy, run with:

```
NODE_USE_ENV_PROXY=1 pnpm --filter engine bench -- --stage text
```

## Cost guard

Every Claude response is priced from the token counts in its `usage` (each server-side fallback hop
at its own model's price; fast mode at the fast price), every speech request from the characters
sent, and Soniox from the seconds of audio sent. Prices are in `bench/prices.json`, with the date
they were checked and the pages they came from.

Before each request the guard reserves the most it can cost: for Claude, `max_tokens` of output
plus the request's size in bytes as input tokens. If the spent amount plus that reservation would
pass `--max-usd`, the request is not sent: the bench prints what it has, the cost so far and the
reason, and exits with 2. The reservation is generous, so a run stops a little before the cap.

A price of `null` in `prices.json` means "not checked yet": the guard then uses a high fallback
(ElevenLabs $0.30 per 1000 characters, Soniox $1 per hour, an unknown Claude model at $16 / $80 per
million tokens) and prints a warning. Fill in the ElevenLabs and Soniox prices from their pricing
pages before a long run.

What the guard cannot see: a retry inside the Anthropic SDK (one, after a timeout or 5xx) is
counted once; and a refusal fallback hop is priced from the usage the API reports, after the fact,
so one request can cost more than its reservation.

A text run with the defaults over all 60 sentences makes 280 Claude requests (60 translations and
10 alternatives per candidate) and 120 speech requests. Fast mode costs twice the standard price,
and thinking tokens are billed as output. While the ElevenLabs price is `null`, speech alone is
counted at more than $1 per speech model (about 4500 characters at $0.30 per 1000), so the
default $2 cap will probably stop a full default run: start with `--limit 6`, then raise
`--max-usd` or use fewer `--models`.

## Files

- `sentences.json`: 60 written sentences: 20 in Levantine Arabic (10 to Turkish, 10 to English),
  20 in Turkish and 20 in English (both to Arabic). Everyday situations of the app: renting a flat,
  a taxi, a shop, a pharmacy, a hotel desk, a phone call about an appointment. Ten carry a flagged
  word as the session sends it (`⟦word⟧`), with `expect`: the stems the translation's marked word
  may contain.
- `prices.json`: prices per vendor and model (see "Cost guard").
- `audio/`: recordings for the full stage. **Private: real people's voices.** The folder is
  git-ignored; never commit a recording. Files are 16 kHz, 16-bit, mono, either WAV or raw PCM
  (`.wav`, `.pcm`). The name starts with the language spoken: `ar-…`, `tr-…`, `en-…`. For Arabic,
  `ar-tr-…` or `ar-en-…` sets the other side of the conversation (Turkish if not given).

Progress lines (stderr) hold ids, durations and error codes only. The report (stdout and `--out`)
also shows text: in the text stage the bench's own written sentences and their translations; in the
full stage what Soniox heard in each recording and its translation. Those transcripts come from
private recordings, so keep a full-stage `--out` file out of the repository unless the speakers agree.
