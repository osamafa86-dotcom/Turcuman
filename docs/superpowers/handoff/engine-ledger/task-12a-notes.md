# Task 12a — controller notes (read after task-12-brief.md)

The brief is Plan 01 Task 12. You build ONLY part "12a" now; part "12b" (Soniox live, recordings, end-of-speech
latency, Step 5 checks) runs later against the deployed engine. Why: this sandbox reaches the internet only through
an HTTPS proxy that does not carry WebSocket upgrades, so the Soniox real-time stream cannot be opened from here.
Claude (api.anthropic.com) and ElevenLabs (api.elevenlabs.io) are plain HTTPS and work through the proxy.

## You make NO live vendor calls
You have no keys. Every test you write runs offline (fakes / a local HTTP server). The controller runs the live bench
afterwards. Do not try to reach any vendor host.

## What to build
1. `engine/bench/live.ts` with `pnpm --filter engine bench -- <args>` (add the `bench` script to `engine/package.json`;
   run with `tsx`). Two stages:
   - `--stage text` (12a, runs here): input is a WRITTEN sentence set `engine/bench/sentences.json`, no audio.
     For each candidate translation model it sends each sentence through the real `ClaudeTranslator` (and
     `ClaudeAlternatives` for the flagged ones) with context as the session would, and for each TTS model it
     synthesises the first sentence of each translation through the real `ElevenLabsTts`.
     Per sentence it prints one row: id, lang pair, `send→first text ms`, `send→full translation ms`,
     `text→first audio ms`, source, translation. Then median and p90 per candidate.
     Contract assertions printed as `ok` / `FAIL <reason>` (exit code 1 on any FAIL):
       - Claude streams (more than one text delta for a long sentence);
       - `⟦ ⟧` kept around the matching word in at least 9 of the 10 flagged sentences;
       - ElevenLabs returns PCM that is plausibly 24 kHz s16le mono for `ar`, `tr`, `en` with each TTS model
         (byte length even; duration from bytes ÷ 48000 within 0.3–3× of a words-per-second estimate);
       - a refusal or error is reported, not thrown.
   - `--stage full` (12b, runs on the deployed host later): the plan's audio pipeline through the real `Session` with
     `sonioxFactory`. Build its skeleton now (argument parsing, audio file loading of 16 kHz s16le mono WAV/PCM, the
     plan's contract assertions for Soniox as functions, the row printer reused) so 12b only fills gaps. It must never
     run unless `--stage full` is given.
   Flags: `--stage`, `--models <comma list>` (default: `claude-opus-5-5@low,claude-opus-5-5@low+fast,claude-sonnet-5-5,claude-haiku-5-5`),
   `--tts-models` (default `eleven_flash_v2_5,eleven_v4_turbo`), `--limit <n sentences>`, `--max-usd <n>` (default 2),
   `--out <markdown file>` (writes the table + summary for the report).
   `+fast` means the request carries `speed: "fast"` (top-level request parameter, no beta header on claude-opus-5-5).
   If the current translator/alternatives classes cannot take a model id / effort / speed per instance, add the
   smallest constructor option needed (with a unit test), defaults unchanged.
2. Cost guard (ruling R48): count input/output tokens from the API usage of every Claude response, characters sent to
   ElevenLabs, and (12b) audio seconds sent to Soniox. Multiply by `engine/bench/prices.json`
   (`{ "checked": "2026-12-15", "sources": {...urls...}, "claude": { "<model>": { "in": usdPerMTok, "out": usdPerMTok,
   "fastIn": …, "fastOut": … } }, "elevenlabs": { "<model>": usdPer1kChars }, "soniox": { "realtime": usdPerHour } }`).
   Fill Claude prices with: opus-5-5 in 4 / out 20, fast in 8 / out 40; sonnet-5-5 in 2 / out 10; haiku-5-5 in 0.10 /
   out 0.50 (USD per million tokens). Put ElevenLabs and Soniox entries as `null` with a `"todo"` note — the controller
   fills them from the live price pages before running; a null price makes the guard count that vendor at a
   conservative fallback you choose and print a warning. The run stops cleanly (summary printed, exit code 2) before the
   next request that would push the estimate past `--max-usd`. Print the running estimate in the summary.
3. `engine/bench/sentences.json`: 60 written sentences — 20 Arabic in Levantine spoken dialect (Palestinian/Jordanian
   register: «شو»، «بدي»، «هلأ»، «منيح»…), 20 Turkish, 20 English — everyday situations of the app (renting a flat,
   a taxi, a shop, a pharmacy, a hotel desk, a phone call about an appointment), each 4–25 words, including numbers and
   prices said the way people say them, names of people and places, questions, one sentence with quoted speech per
   language. Arabic sentences go ar→tr (10) and ar→en (10); Turkish → ar; English → ar. Mark 10 of them (spread over the
   three languages) with one flagged word exactly as the session would send it (`⟦word⟧`), choosing a word that has
   one clear counterpart in the translation. Give each sentence an id and the expected pair.
4. `engine/bench/README.md`: how to run each stage, what each flag does, that the proxy needs
   `NODE_USE_ENV_PROXY=1` for Node's fetch here, that keys come from env (dummy values are fine behind the injecting
   proxy), and that `bench/audio/` holds private recordings and is git-ignored (add it to `.gitignore` if not there).
5. Tests (offline): argument parsing, median/p90, the cost guard stopping before the cap, marker-kept counting, the PCM
   plausibility check, the row printer, and a stage-text run against fakes (fake translator/TTS) proving rows, summary
   and exit codes. Keep `pnpm --filter engine test` and `typecheck` green.

## Not now
`docs/reports/2026-engine-live-report.md` is written after the live runs (controller). Steps 3–7 of the brief belong
to 12b / the owner. Do not change model or voice defaults.

## Commit / report
Commit on the current branch (specific paths, never `git add -A`, never anything under `.superpowers/`, never push).
Commit messages end with:
```
Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01HY7py4iRunrRKad3YXFkne
```
Do not spawn subagents; do not ask for review.
