# Task 10: controller resolutions (ruling R30)

These rules bind Task 10 together with the brief and spec §3–§4. Where the brief, the spec and this file all say nothing, decide yourself, document the choice in a code comment, and list it in your report.

## Interface additions (beyond the brief's `Session` block)

- **Session id.** `SessionDeps.sessionId?: string`. It is sent in `ready.session`. The default is `"s-" + crypto.randomUUID()`. The harness passes `"s-test"`, the value the fixtures use.
- **`Session.whenIdle(): Promise<void>`.** It resolves once three things are all true:
  - the job queue is empty;
  - no vendor call is pending;
  - every pending STT open, translation, alternatives and speech call has settled.

  It is test support, and the harness `settle()` uses it.
- **Fake timers.** The session reads time only through `deps.now()`. It schedules work with global `setTimeout`/`setInterval`, and those timers are cleared when the session ends.
  - The limit and keepalive checker runs every 1 s.
  - Tests that advance time use vitest fake timers, with `now: () => Date.now()` faked by them.
  - For those tests use `vi.useFakeTimers()` and `vi.advanceTimersByTimeAsync`.
  - Fixture tests may use a manual counter clock.
- **ScriptedTts.** You may add `ScriptedTts` to `engine/src/tts/fake.ts` for fixture and failure tests, for example one that wraps SilentTts and throws `TtsError` for scripted texts.

## Fixture replay (R3, refined)

### Binary lines

- Normalise every run of consecutive binary lines to one marker `{ binary: true }` on both sides.
- The comparison checks that audio frames exist between `audio.start` and `audio.end`, and their order. It does not check sizes or counts.
- Messages are compared exactly, including `error.message`, without `timing`.

### Deriving the scripts

You design `loadFixture` from the fixture lines.

- **Tokens.** Partial lines and the final line become STT tokens, emitted on the current `ScriptedStt` stream at that point in the replay.
  - Give one non-final token per partial, carrying the whole partial text.
  - At the final line, or the last partial of a `dropped` utterance, give the final tokens plus an `<end>`-style endpoint token in one emit. These are one token per word, carrying the leading space and the utterance `lang`. Confidence is 0.95, except 0.3 on the flagged word.
  - In ptt, the endpoint follows the release.
- **Speaker.** Speaker attribution must come out of the real Segmenter. Do not script it.
- **Driving the session.** Before an utterance's first token, feed `session.audio()` one frame of 1280 bytes. Audio is what opens the recogniser, and in ptt it goes only while pressed. Settle between steps, so the order is deterministic.
- **Translator.** It is keyed by the exact source string the session sends.
  - That string is the final text, with `wrapFlag` around the flagged word when there is one.
  - Its deltas are the fixture's `delta` texts, with `⟦ ⟧` re-inserted at the `translated` flag ranges. Put the markers inside the delta that holds that range.
  - An `error{translation_failed}` line means the script entry is an `Error`.
- **Alternatives.** The script is keyed by the flagged word.
- **TTS.** An `error{tts_failed}` line makes TTS throw for that utterance's text before any audio.
- **Conflicts.** If a fixture cannot be reproduced under spec §4, stop and report the exact line and the rule it conflicts with. Do not edit fixtures. They are shared with the apps, and a change needs a controller ruling.

## Engine rules

### 1. hello

- `hello` must be the first message.
  - If another message comes first: `error{bad_message, fatal:true}`, then `ended {4400, "bad hello"}`.
  - The hello timeout belongs to the server (Task 11).
- Supported pair: `mine = "ar"` and `guest ∈ {"tr","en"}` (spec §1). Anything else gets `error{unsupported_pair, fatal:true}`, then `ended {4400, ...}`.
- A success sends `ready{v:1, session, maxSeconds: cfg.sessionMaxS}` and then `state{idle}`. Session start time is the hello time.
- A second `hello` gets `error{bad_message, fatal:false}` and is otherwise ignored.

### 2. Error messages

Each code has one fixed message:

| code | message |
|---|---|
| translation_failed | "translation failed" |
| translation_declined | "translation declined" |
| tts_failed | "speech failed" |
| stt_unavailable | "speech recognition unavailable" |
| unsupported_pair | "unsupported language pair" |
| bad_message | "bad message" |
| limit_reached | "limit reached" |
| internal | "internal error" |
| unauthorized | "unauthorized" |

Set `id` when the error concerns an utterance or a replay.

### 3. ended codes

| Cause | Code |
|---|---|
| bad or missing hello, unsupported pair | 4400 |
| limit_reached | 4429 |
| stt_unavailable, internal | 1011 |
| `bye` | 1000 "bye" |

- `close()` resolves `ended` with `{1000, "closed"}` if it has not resolved already.
- Before each fatal end, send the fatal `error` message.
- After the end, send nothing more.

### 4. Recogniser

- **Opening.** Open with `[mine, guest]` on the first audio frame after hello, after resume, after a guest change, or after a drop.
  - While it opens, buffer incoming audio up to 96 000 bytes (3 s), dropping the oldest frames first. Send the buffer when the stream opens.
  - In ptt mode, audio outside a press is neither buffered nor forwarded.
- **Keepalive.** While a stream is open and no audio has been sent to it for `STT_KEEPALIVE_MS`, call `keepAlive()`.
- **Drop or open failure.** This means `onError`, or the factory rejecting.
  1. If an utterance is open, flush the segmenter (`flush()`) and handle its events as usual.
  2. Reopen silently once, on the next audio frame.
  3. A second drop or open failure within 10 s of the first is fatal: `error{stt_unavailable, fatal:true}`, then `ended {1011}`.
  4. A drop more than 10 s after the previous one counts as a first drop again.
- **Callbacks.** Session callbacks passed to the stream must never throw. Wrap each handler in try/catch, and turn an unexpected exception into `error{internal, fatal:true}` and `ended {1011}`. The Task 9 review found that a throw inside a `ws` emitter crashes the process.

### 5. Segmenter

- Build it from the pair and the config constants. Rebuild it when the guest language changes.
- Utterance ids come from the segmenter, numbered by open order, including dropped utterances.
- Opening is the first event for a new id, and it triggers the phase check before that id's first `partial`, so `state{hearing}` comes first.
- Withdrawn non-final text, where a push with no tokens follows a partial, is a deferred minor from Task 4. Do not chase it here.

### 6. Final handling

1. At a `final` event, first ask `EchoGuard.isEcho(lang, text)`. If it is an echo, send `dropped{id, "echo"}` instead of `final`, and stop.
2. Otherwise send `final` and enqueue a translation job. If the utterance is flagged, start the alternatives request now; R2 and spec §4 apply.
3. A segmenter `dropped` event (noise) sends `dropped{id, "noise"}`.

### 7. Jobs

- **Queue.** There is one serial queue. Each job owns an `AbortController`, and every vendor call gets its signal.
- **Utterance job.** The steps run in this order:
  1. Translate with `{from: lang, to: other, source: wrapped final, context}` through `MarkerStream`, sending each non-empty `delta`.
  2. Send `translated{id, lang: to, text, flags}`.
  3. Send `options` if the alternatives are ready. Otherwise send it when they arrive, unless the utterance was kept, fixed or aborted in the meantime.
     - Use the first two alternatives.
     - With fewer than two, send nothing.
     - A failure is logged as an error code and nothing is sent.
  4. If speak is on: synthesise the sentences from `SentenceChunker`, with `TTS_MIN_CHUNK` and `previousText` set to the previous sentence. Send `audio.start{id, 24000}` before the first chunk, then the chunks through `sendAudio`, then `audio.end`.
  5. Call `EchoGuard.spoke(id, to, translation, audioMs)` at `audio.end`, where `audioMs = bytes / 48`.
  6. Send `timing`.
- **Translation failure.**
  - The cases are `TranslationError` (with its code), any other thrown error (`translation_failed`), and unbalanced markers. Unbalanced markers are not a failure: there are no target flags, and the source flag stays.
  - Send `error{code, id, fatal:false}`.
  - Deltas already sent stay on the client, but they are not spoken and not added to context.
  - There is no `translated` and no `timing`.
- **Speech failure.**
  - Send `error{tts_failed, id, fatal:false}`.
  - If `audio.start` was sent, send `audio.end` first.
  - The rest of that utterance's sentences are skipped.
  - The translation stays, and it goes into context.
- **Context.** Context is the last `CONTEXT_EXCHANGES` successful exchanges `{who, source (no markers), target}`, in order. A fix replaces that id's exchange. A guest change clears the context.
- **timing.**
  - Times are in ms since the hello time, taken from `deps.now()`.
  - `endpointMs` and `finalMs` are both the time the `final` was sent.
  - `firstTextMs` is the time of the first delta. `firstAudioMs` is the time of `audio.start`, and is left out when there was no audio.
  - `timing` is sent after `audio.end`, or after `translated` when there is no audio.
- **Logging.** Log events only with ids, sizes, durations and error codes. Never log text.

### 8. Phase

- Follow spec §4 exactly. After each event, send its messages, then compute the phase and send `state` when the phase or `who` changes.
- **Translating.** `translating.who` is the speaker of the oldest queued or running utterance job. Replay jobs do not count toward translating.
- **Speaking.**
  - Speaking runs from a client `playback started` report to the matching `playback ended`.
  - Lost-report cap: if `ended` never arrives, speaking ends `audioMs + 2000` ms after that id's `audio.end`.
  - Forward every playback report to `EchoGuard.playback`.

### 9. ptt

- `ptt{who, down:true}` calls `forceWho(who)`, and audio is forwarded while the button is pressed.
- `ptt{down:false}` calls `finalize()` on the stream.
- An utterance opens at its first heard token, not at the press (R11).
- `mode` change:
  - Switching from auto to ptt clears forcing until the next press.
  - Switching from ptt to auto calls `forceWho(null)`.

### 10. pause and resume

- **pause.** The steps run in this order:
  1. Abort the running job and drop the queued ones. Nothing more is sent for them, and the client keeps their source text.
  2. Send `audio.end` if audio was open.
  3. Drop an open utterance as `dropped{noise}`.
  4. Close the recogniser.
  5. Send `state{paused}`.
- **While paused.**
  - Audio is ignored.
  - `fix` and `speak` get `error{bad_message, id, fatal:false}`.
  - `keep` still works.
- **resume.** Send `state{idle}`. The recogniser reopens on the next audio.

### 11. fix

- **Validation.** The id must exist, be final and not dropped, and have a flag numbered `flag`. Otherwise send `error{bad_message, id, fatal:false}`.
- **Steps.**
  1. Replace the flagged range of the source with `replacement`.
  2. Send `revised{id, text, flags:[]}`.
  3. Abort that utterance's running job, sending `audio.end` if its audio was open, and remove any queued job for that id.
  4. Insert a re-translation job for it at the head of the waiting queue.
     - A running job of a different utterance finishes first, so audio never interleaves.
     - The re-translation has no flags and no alternatives.
     - It reuses the original utterance's `who`.

### 12. keep

- **Validation.** The same validation as fix applies.
- **Steps.**
  1. Send `unflagged{id}`.
  2. Cancel that utterance's pending alternatives.
  3. Never send `options` for it afterwards.
- The translation is not redone.

### 13. speak (replay)

- **Validation.** `id` must start with `r`, and `text` must have letters. Otherwise send `error{bad_message, fatal:false}`.
- **Queueing.** It is queued like a job, so it never interleaves with other audio.
- **Steps.**
  1. Synthesise `text` in `lang` with the current voice and rate.
  2. Send `audio.start{rid}`, then the chunks, then `audio.end`.
  3. Register it with `EchoGuard.spoke`.
- **Not sent.** It sends no translation messages, no `timing` and no phase change.
- **speak off.** It is honoured even when speak is off, because the user tapped it.
- **Failure.** Send `error{tts_failed, id: rid, fatal:false}`.

### 14. config

- **guest.**
  - An unsupported guest gets `error{unsupported_pair, fatal:false}`, and the config is ignored.
  - A changed guest:
    1. Drops an open utterance as noise.
    2. Closes the recogniser, which reopens on the next audio with the new pair.
    3. Rebuilds the segmenter.
    4. Clears the context.

    Running and queued jobs finish in their own pair.
- **mode.** See rule 9.
- **speak, voice, rate.**
  - These apply from the next synthesis call.
  - Turning speak off also stops the speech in progress. Send `audio.end` if audio was open, then skip the rest of that job's audio. The job's `timing` still goes out.

### 15. Limits

- **Idle.** `IDLE_S` counts seconds without any audio frame received while not paused (amended by R34; was "paused or not").
- **Session length.** `SESSION_MAX_S` counts from hello.
- **Reaching either limit.** Abort everything, send `error{limit_reached, fatal:true}`, then `ended {4429, "limit reached"}`.
- **Server limits.** The daily minutes and one session per install belong to the server (Task 11).

### 16. bye and close

- **bye.** Abort everything, close the recogniser and resolve `ended {1000, "bye"}`.
- **close().** Abort everything, close the recogniser and clear the timers. Send nothing afterwards. It is idempotent.
