# Final whole-branch review — native voices, stage 1 (the engine)

Range `ab3cc7a..fcd941e` (5 commits, 19 files), diff read in full, sources read at head `fcd941e`.

**In one line:** no code defect found; merge after one small edit to `docs/deploy.md`. Two points about the 404 fall-back need a decision or one extra request at deployment. Neither makes the deploy worse than what runs today.

**What I ran.** Not the suite. One scratch script, kept outside the checkout, drove `ElevenLabsTts`, `voiceFor` and `parseClientMsg` from the head sources with a fake `fetch`, for seven edge cases; its results are quoted where they are used. I also read the vendor's two public pages on error codes. The working tree is unchanged.

## Strengths

- **Compatibility is settled at the boundary.** One zod enum of six values serves `hello` and `config` (`engine/src/protocol.ts:16,33,41`). `voiceKind` normalises once in each handler (`session.ts:197,217`). Past that point the type is `VoiceKind`, so an alias cannot reach the adapter. The fixtures and `server.test.ts` still send `"calm"` and still pass through the real socket path.
- **A client cannot pick a vendor voice.** The only ids that reach the URL come from the settings (`config.ts:118`), indexed by two closed enums, and are URL-encoded. Scratch run: `{"type":"config","voice":"DOeQSfH26xEHKDVw9sJ9"}` is refused with `ProtocolError`. A replay's `lang` is the same closed enum.
- **The adapter change is small and bounded** (`engine/src/tts/elevenlabs.ts:28-54`):
  - One `send` closure shares one body, one controller and one `finally`.
  - The repeat is a single `if`, so it cannot loop. Scratch run with both voices answering 404: two requests, then `TtsError` 404.
  - Audio is read only from the final response, so there is no double audio.
  - Scratch run of an abort landing between the 404 and the repeat: the second `fetch` gets an already-aborted signal, no network request is made, and the generator returns `[]` with no error.
- **The table cannot drift from the kinds.** The twelve names are built from `VOICE_KINDS` × languages (`config.ts:98-107`) through the existing `get`, so blank means unset, and the values are trimmed.
- **The deployed file is tested as the engine will read it.** `config.test.ts:376-391` loads the real `deploy/vps/engine.env` through `loadConfig`. It fails on an unknown `VOICE_` name, a missing or blank voice, a duplicated id, or a wrong last resort. CI's `image` job also boots the built image with that file.
- **Roll-back is safe in both directions.**
  - New engine with the old settings file: the two required variables are still required and still enough (`config.ts:168-169`; test at `config.test.ts:337`; CI boots with only those two).
  - Previous image with the new settings file: it ignores the twelve, and its two voices are valid ids from the table.
- **A wrong voice never ends a session.** Every speech failure stays a non-fatal `tts_failed` for that utterance, with the text kept (`session.ts:549-556`).
- **The tests check behaviour, not shape.** They use a real HTTP server; the fake 404 carries a body, and the log assertion is exact, so a leaked body would fail it.
- **Rulings.** V3, V4 and V5 are honoured at head: `protocol.test.ts:48-55`, `tts.test.ts:149-174`, and the three carried items of `cead7d2`. V1 and V2 are process rulings; I have no finding on them.

### The production questions, answered

| Question | Answer |
|---|---|
| Can the new engine refuse an app the old one served? | No. `hello`, `config` mid-conversation and a replay `speak` with the old values are all accepted and tested. |
| Does it serve them differently? | Yes, on purpose, and in Arabic too — see Minor 7. |
| Voice deleted later | Falls back if the vendor answers 404 (Important 1), except for two pairs (Important 2). |
| Voice that does not fit the model or language, or a rate limit | `tts_failed` for that utterance only; the session continues, as today. |
| Are the two last-resort variables still required and enough? | Yes. |
| Are the documents true? | Yes, except `docs/deploy.md:67` and the gaps in Important 3. |

### The five Review Focus cases

| Case | Pinned by a test? |
|---|---|
| 1. Old values | Yes — protocol, session, fixtures, server. |
| 2. Withdrawn voice | Yes — adapter, against a fake vendor (see Important 1). |
| 3. Blank or mistyped line | Yes — config test and the deployed-file test. |
| 4. `config` mid-conversation | Half. The next utterance takes the new kind (`session.test.ts:448-462`). "A sentence being synthesised is not cut" has no assertion; it holds because `onConfig` only assigns (Minor 4). |
| 5. Abort during the fall-back | Yes — `tts.test.ts:149-174`. |

## Issues

### Critical (Must Fix)

None.

### Important (Should Fix)

**1. The fall-back's trigger, HTTP 404, is not proven against the vendor, and the vendor's own pages disagree about it.**
`engine/src/tts/elevenlabs.ts:45`; plan "Deployment" step 1 (plan line 222).

- What is wrong: the tests answer 404 from a fake server, and the deployment's probe tries only twelve ids that exist. Nothing shows what the vendor answers for an id it does not have.
- What the vendor says:
  - Its API error reference maps `voice_not_found` to 404.
  - Its help article "API - Error Code 400 or 401" lists `voice_not_found` under 400/401.
  - The reference gives 403 (`voice_access_denied`, "You do not have access to this voice") — a plausible answer for a library voice whose maker stops sharing it, which is the case Review Focus 2 names.
- Why it matters: if the real answer is 400 or 403, line 45 never fires. A withdrawn voice then gives `tts_failed` on every sentence of that kind and language, while `docs/deploy.md`, `.env.example` and spec §4 say it falls back. Scratch run: 400 and 403 each give one request and a `TtsError`.
- Why it does not block the deploy: today there is no fall-back at all, so an inert one is no worse.
- Fix: add a thirteenth request to step 1, with the same endpoint, key, model and output format but a made-up id of the right shape, and read its status.
  - 404: nothing to change.
  - Anything else: change the condition before the documents claim a fall-back.
  - The "maker withdrew it" answer cannot be probed. Decide whether 403 joins 404; the cost if wrong is one extra request per sentence while the key itself is refused.

**2. On a 404 the engine skips the native alternative it already holds, and for two pairs it has no alternative at all. This is the design as written, not a deviation.**
`engine/src/config.ts:114-119`; `elevenlabs.ts:45`; `deploy/vps/engine.env:17,20,26,27`; `engine/test/config.test.ts:389-390`.

- An unset variable goes to the other kind of the same sex in that language, then to the last resort. A withdrawn voice goes straight to the last resort, which is an Arabic speaker.
  - A withdrawn Turkish voice is therefore read by Nadia or Omar — the accent the owner complained about — although another Turkish voice of the same sex is in the table.
  - For `man-calm` and `woman-clear` the last resort is also of the other sex.
- The two last resorts are themselves table entries: `woman-calm`/ar and `man-clear`/ar. For them `id === lastResort`, so there is no repeat.
  - These are the Arabic voices of `calm` and `clear`, which is all that builds 1–4 can send.
  - Scratch run with the deployed shape: old value `calm`, Arabic, its voice answers 404 → one request, `TtsError` 404, with three other Arabic voices configured.
- Why it matters: both cases run against the design's own anti-goals (design lines 34-35).
- Why it may ship: today a withdrawn voice silences its setting in every language; after this change it silences one language of one setting.
- Suggested ruling: ship stage 1 as it is and record the limit. Then amend the design so that a 404 follows the same order as an unset variable — own, same sex in the language, last resort of the word, the other last resort — each distinct id tried once. That is about ten lines in `voiceFor` and the adapter.

**3. The swap procedure in `docs/deploy.md` lets a mistyped id pass as a healthy deploy.**
`docs/deploy.md:54-57`.

- What is wrong: line 57 says "change its line in `engine.env` and deploy". Before this branch a wrong id was loud: `tts_failed`, and the owner saw it. Now a wrong id of valid shape is quietly replaced by the Arabic last resort, and `/healthz` stays green.
- Who would notice: only someone reading the container's log, or a listener who knows the language — for Turkish and English that is the guest, not the owner. There is no alert, the log is capped and rotated, and the document does not name the event to look for.
- A related cost: nothing remembers a 404, so every sentence pays two requests and one log line for as long as the voice is missing.
- Fix, in the document only:
  - Name the event `tts_voice_fallback` and its fields at lines 54-55.
  - At line 57 say that a new id is first proved against the vendor (as the design requires for the first twelve), and that after the deploy the log must hold no `tts_voice_fallback`.

### Minor (Nice to Have)

1. **`docs/deploy.md:67`** still says "without the two voice ids". There are fourteen under that heading now. This is the deferred minor from Task 2; see the triage.
2. **`engine/src/tts/elevenlabs.ts:47`: the log call is unguarded.** The session and the server wrap logging in `try`/`catch`; the adapter receives the raw function from `main.ts:30`. Scratch run: a throwing log turns a fall-back into a non-`TtsError` exception, which becomes `tts_failed` with no status. The line is also written when the caller aborted between the 404 and the repeat. Fix: wrap the call, after an `if (signal.aborted) return`.
3. **The log line names the requested kind, not the variable that held the id, and carries no session or utterance id.** When the id came from the same-sex fall-back, `kind` and `lang` point at a variable that is unset. With all twelve set, as deployed, the mapping is exact. Optional.
4. **Review Focus 4, second half, has no assertion** (`engine/test/session.test.ts:448-462`). A test that sends `config{voice}` while a two-sentence utterance is being spoken would pin both "not cut" and "the next sentence, not the next utterance". Optional.
5. **`engine/src/protocol.ts:8,11`: the kinds are written twice**, as a union and as an array, and `config.ts:99` casts. A kind added to the union alone would compile and then throw in `voiceFor`. Deriving the type from an `as const` array removes the second list. Optional.
6. **`engine/src/config.ts:210-211`: the two last-resort ids are not trimmed**, while the twelve are. Scratch run: `"abc "` stays `"abc "`. This predates the branch for those two, and the deployed file has no trailing space. Optional.
7. **A note on the design, not a defect: the aliases flip what the owner hears today, in Arabic too.**
   - By the design's own table, today's `VOICE_CALM_ID` (`FOyke8…`, Fahad) is a man and today's `VOICE_CLEAR_ID` (`RaelJk8…`, Layla) is a woman.
   - After the deploy «هادئ» is a woman and «واضح» a man in every language.
   - Neither voice he knows can be chosen from builds 1–4 until stage 2, because they are `man-calm` and `woman-clear`.
   - The design states this effect (Stages, item 1), so it is intended. But its line 91-92, "the last resort keeps 'calm = a woman, clear = a man'", reads as continuity with today, which it is not, and the mapping is declared permanent.
   - If Arabic should stay as it is, the other mapping does that: `calm` → `man-calm`, `clear` → `woman-clear`, with the two last-resort lines left as they were. This is the last cheap moment to choose it. Otherwise say it plainly to the owner in step 4.
8. **Until stage 2, the v1 spec disagrees with itself.** §1 item 10 says four voices; §5 and §7 still list the two keys. This is what the plan asked for; stage 2's plan must close it.

## Triage of the deferred minors

| Deferred minor | Decision | Reason |
|---|---|---|
| Task 1 — the abort test's "first response closed" assertion proves little | May stay | Test-only. The quiet return and the second response's close prove the teardown, and the 404 body's cancel is one visible line (`elevenlabs.ts:46`). |
| Task 1 — the report's reason for moving the `man-clear` test to English is inaccurate | May stay | It is a sentence in a hand-off report, not in merged content. The test proves the same thing (checked: `man-clear`/en resolves to `VOICE_CLEAR_ID` in that setup). |
| Task 2 — `docs/deploy.md:67` "without the two voice ids" | Fix before merge | One line. Its sibling sentence, `deploy/vps/README.md:31`, was corrected in this branch, so the two documents now disagree. It goes in the same edit as Important 3. |
| Task 2 — the deployed-file test reads a path relative to the working directory | May stay | Both ways the repository runs tests (`pnpm test` in `engine/`, CI's `pnpm --filter engine test`) run from `engine/`. From elsewhere it fails loudly; it cannot pass falsely. |
| Task 2 — the test's parser takes `export NAME=` or a quoted value literally | May stay | The file is plain `NAME=value`. `export` fails the test on the missing name. A quoted value passes the test and is unquoted by Compose on the server, so there is no false alarm and no outage. |

## Declined to judge

- **No time limit on the speech request.** The fall-back adds a second request with the same absence. It predates this branch and the design does not touch it.
- **A 429 is not retried.** The design says "any other failure is `tts_failed` as today".
- **Whether the twelve voices are native, pleasant and of the stated sex.** Not knowable from the repository; it is for the probe and the owner's ear.
- **The vendor account's limits** — access to library voices by API, voice slots, per-voice rates. The probe answers the access part.
- **`docs/deploy.md:117-119`, "Deployment record: Not deployed yet."** It reads stale, since the phone already talks to the server, but it is outside this diff.
- **`docs/reports/2026-12-15-engine-decisions-ar.md` R28**, which says `calm` takes `voiceCalmId`. It is a dated record, now superseded; this change needs its own entry in the owner's Arabic list.
- **The contents of the server's secrets file.** Not visible from here; see the recommendations.
- **The infrastructure repository's deployment task and its automatic roll-back.** Not in this repository; I relied on the brief's description.
- **`DEV_PAGE=1` on the server, and public voice ids under the "Secrets" heading of `.env.example`.** Both predate the branch.
- **Stage 2** (the apps' list of four, the sample, strings, spec §5 and §7) **and the Android branch.** Out of this plan; not in this worktree.

## Recommendations

**Before the merge** — one edit to `docs/deploy.md`, no code:

- Line 67: "without the voice ids".
- Lines 54-55: name `tts_voice_fallback` and its fields.
- Line 57: prove a new id against the vendor first, and check the log for the event after the deploy.

**At deployment** — additions to the plan's four steps:

- Step 1: a thirteenth request with a made-up id, recording its status (Important 1). Use the engine's exact request shape: stream endpoint, `pcm_24000`, `language_code`.
- Before step 2: confirm the server's secrets file holds no `VOICE_` line. It is read after `engine.env` and would override it.
- Step 3: the log's event names must include no `tts_voice_fallback`.
- Step 4: tell the owner that Arabic changes too, in which direction, and that the two voices he knows return in stage 2 as «رجل هادئ» and «امرأة واضحة» — or rule for the other alias mapping first (Minor 7).

**After** — carry into stage 2's plan or a small hardening task:

- The 404 order of Important 2.
- Minor 2 (the guarded log) and Minor 4 (the missing assertion).

## Assessment

**Ready to merge?** With fixes — the `docs/deploy.md` edit only.

**Reasoning:** The wire aliases, the table, and the one-shot repeat inside the abortable generator are correct. The change cannot refuse an installed app, cannot let a client name a vendor voice, and rolls back cleanly in both directions. What remains open is not in the code: whether the vendor really answers 404 for a missing voice, which one extra request at deployment settles, and two limits of the 404 rule that the design itself set and should rule on.
