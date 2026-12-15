# Task 11: controller resolutions (ruling R32)

These rules bind Task 11 alongside the brief and spec §3 (lines 59-112). Where all three are silent, decide yourself, add a code comment, and list the decision in your report.

## Upgrade: `GET /v1/session`

1. **Authorization.** The client sends `Authorization: Bearer <APP_TOKEN>` and `X-Install-Id: <uuid v4>` (spec §3).
   - Compare the token with `crypto.timingSafeEqual` on the SHA-256 digests of both strings, so length is not leaked.
   - Install id regex: `/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i`.
2. **Dev fallback.** Browsers cannot set WebSocket headers. Only when `cfg.devPage` is true, the upgrade also accepts the query parameters `?token=<APP_TOKEN>&install=<uuid>`. Headers win when both are present.
3. **Rejections.** Write a minimal HTTP response on the raw socket (status line, `Connection: close`, empty body), then destroy it.
   - 404: any path other than `/v1/session`.
   - 401: token bad or missing.
   - 400: install id bad or missing.
   - 429: `UsageLimiter.tryOpen` returns `busy` or `exhausted`.

   Check in that order. Nothing reaches the limiter before auth passes.
4. **ws settings.** Use `noServer` mode with `maxPayload: cfg.maxTextFrame` (8192). Read every limit from `Config` (`maxTextFrame`, `maxAudioFrame`, `helloTimeoutMs`, `sessionMaxS`, `dailyMinutes`), never a literal. Over-size frames close the socket:
   - A text frame over 8192 bytes: `ws` itself closes with 1009.
   - A binary frame over 6400 bytes: close with 1009 "frame too big".
   - An odd-length binary frame is dropped, and the session sends `error{bad_message, fatal:false}`. Send this error from the server through the session's send path, or encode it directly. It is never forwarded to the session as audio.

## Lifecycle per socket

5. **Hello timeout.** If no text frame arrives within `HELLO_TIMEOUT_MS` (5000), close with 4400 "no hello".
   - A binary frame before the first text frame closes with 4400 "no hello".
   - The first text frame goes to the session, which already handles a non-hello first message: fatal `bad_message` and ended 4400 (Task 10).
6. **Parsing.** Text frames go through `parseClientMsg`.
   - Bad JSON or an unknown/invalid message after hello gets `error{bad_message, message:"bad message", fatal:false}` sent to the client. Nothing reaches the session.
   - Before hello, a bad frame closes with 4400.
7. **Session end.** When `session.ended` resolves, close the socket with that `{code, reason}`.
   - On socket close for any reason, call `session.close()` exactly once.
   - Then call `limiter.close(installId, usedSeconds)`, where `usedSeconds` is `ceil((closeTime − openTime)/1000)`.
8. **Daily limit mid-session.** At open, the limiter knows the seconds left today. Give `UsageLimiter` a method `remainingSeconds(installId): number`.
   - If that is less than `SESSION_MAX_S`, the server arms a timer for it.
   - When the timer fires, the server sends `error{limit_reached, message:"limit reached", fatal:true}`, closes 4429 "limit reached", and closes the session.
9. **Liveness.** Ping every 15 s. Terminate the socket when the previous ping got no pong. This catches mobile connections that drop silently. Clear all timers on close.
10. **Shutdown.** `close()` stops accepting, closes every live socket with 1001 "going away" (each session closes once), clears timers, and resolves when the HTTP server has closed.

## UsageLimiter (in memory, the engine stores nothing)

11. **Counting.**
    - Days are UTC calendar days from `now()`. Minutes reset at UTC midnight.
    - Only one open session per install id at a time.
    - `tryOpen` returns `exhausted` when used seconds today ≥ `dailyMinutes × 60`. It returns `busy` when that id already has an open session.
    - `close` adds the seconds to the day the session opened. Keep the accounting simple, and document that choice.
    - Prune entries from earlier days, so memory stays bounded.

## main.ts

12. **Wiring.** Build the real stages from `loadConfig(process.env)`:
    - `sonioxFactory(cfg)`.
    - `ClaudeTranslator` and `ClaudeAlternatives` over one `new Anthropic({ apiKey: cfg.anthropicApiKey, timeout: 20_000, maxRetries: 1 })`. Read `engine/src/translate/claude.ts` for the constructor signatures.
    - `ElevenLabsTts(cfg)`.
    - `UsageLimiter({ dailyMinutes: cfg.dailyMinutes, now: Date.now })`.

    Listen on `cfg.port`, and log one JSON line on start with the port only.
13. **Logging.** The `log` dep writes one JSON line per event to stdout: `{t, event, ...fields}`. The fields are ids, sizes, durations and codes only. Never text or audio.
14. **Signals.** SIGTERM and SIGINT call `server.close()` and then exit 0.
15. **Errors.** Missing secrets make `loadConfig` throw. main prints the error's message, without values, and exits 1.

## Dev page: `/dev`

16. **Serving.** When `cfg.devPage` is false, return 404. When it is true, `?token` must equal APP_TOKEN (timing-safe compare), or the response is 401. On success, serve `devpage.html` as `text/html; charset=utf-8` with `Cache-Control: no-store`. Read the file from disk relative to the module, so it works from `src` under tsx and from `dist` after build. Copy it in the build, or resolve it from `src` in both cases, and make `pnpm --filter engine build` plus `node dist/main.js` work.
17. **Page contents.** One static file, with no external requests (no CDNs, no fonts). It contains:
    - Pickers for guest language (tr/en), mode (auto/ptt), speak and voice.
    - A Connect button. It sends `hello{v:1, mine:"ar", guest, mode, speak, voice, rate:1}` over `wss|ws://<same host>/v1/session?token=…&install=<uuid kept in localStorage>`.
    - Microphone capture through an `AudioWorklet`, loaded from a Blob URL. It downmixes to mono, resamples to 16 kHz with a decent filter (linear interpolation with a simple low-pass is acceptable), converts to s16le, and sends 1280-byte frames.
    - Push-to-talk buttons for me and guest in ptt mode, and pause/resume.
    - Two columns: the `me` side in Arabic, right-to-left, and the `guest` side. They render partial, final, delta, translated, revised and dropped by id. A flagged word is underlined and tapping it shows the `options`, with fix and keep actions.
    - Playback of the 24 kHz PCM. Queue the chunks between `audio.start`/`audio.end` gaplessly through an `AudioContext`, and send `playback{id, started|ended}` reports.
    - A live table of `timing` events, plus a running median of `firstAudioMs − endpointMs`.
    - A status line showing the `state` phase.

    The page states that the mic needs HTTPS, or localhost, on a phone.
18. **Smoke check.** Chromium and Playwright are pre-installed: use `require('playwright')`, and do not install browsers. Write a throwaway script outside the repo, in `/tmp/claude-0/s/510219205548/scratchpad/`.
    - Start the server with fakes.
    - Open `/dev?token=…` in headless Chromium with `--use-fake-ui-for-media-stream --use-fake-device-for-media-stream`.
    - Click Connect, and check that the page reaches `ready` and sends binary audio frames.

    Put the result in the report. Do not add Playwright to the repo's tests.

## `.env.example`

19. **Contents.** List every variable `loadConfig` reads.
    - Secrets have empty values: `SONIOX_API_KEY=`, `ANTHROPIC_API_KEY=`, `ELEVENLABS_API_KEY=`, `APP_TOKEN=`, `VOICE_CALM_ID=`, `VOICE_CLEAR_ID=`.
    - Other variables carry their default values, each with a one-line comment.
    - Never put a real key in it.
