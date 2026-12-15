# SDD ledger — plan: docs/superpowers/plans/2026-12-15-tercuman-01-engine.md
OWNER RULE (2026-12-15): every message to the owner is written in Arabic — no exceptions.
OWNER RULE (2026-12-15, repeated): EVERYTHING the owner can see is Arabic — replies, tool/command descriptions, agent descriptions, file captions, and visible reasoning. Avoid Latin words in replies where an Arabic word exists.
OWNER DISPLAY (2026-12-15): the owner's app auto-translates chat text to English; Arabic arrives only inside images. Send every important message as an Arabic image (scratchpad ar/msg*.html + shot.js, Noto Naskh Arabic fonts downloaded there; render with node shot.js <html> <png>), plus a one-line Arabic text.

Spec: docs/superpowers/specs/2026-12-15-tercuman-v1-design.md (reachable).
Branch: claude/tercuman-01-engine (base a523621 on main). Scope of this run: Tasks 1–11. Task 12 needs vendor keys + spend approval, Task 13 needs a hosting choice — both stop for the user.

## Pre-flight scan

| Tasks | Shared file / interface | Found |
|---|---|---|
| 1 ↔ 10 | protocol/fixtures (Task 1 writes, Task 10 reproduces) | Spec §3 example lacked `state idle` after u1's audio.end and `state translating` after `revised`; phase rules undefined; session sends `timing` the fixtures lack; fixtures carry no vendor inputs. → Rulings R1–R3 |
| 1 ↔ 2 | pnpm workspace + vitest config (`design` package) | Tests use global `test/expect` → both packages need vitest `globals: true`. Noted for dispatch. |
| 3 ↔ 5 | normalizeForCompare | Echo test expects "evet hala kiralık" to match "Evet, hâlâ kiralık." → impossible without circumflex folding (hala is 4 letters, no fuzzy match). → R4 |
| 3 ↔ 10 | SentenceChunker | Step 3 text says end-of-buffer counts only on flush; tests expect push() to emit "…lira." at end of buffer. → R5 |
| 3 ↔ 4 | hasLetters | consistent |
| 4 ↔ 9 ↔ 10 | SttToken / SttStream / SttFactory | consistent (Task 9 maps `<end>`/`<fin>` to endpoint token) |
| 4 ↔ 10 | Segmenter events, flag offsets | flag range must exclude trailing punctuation ("القصر؟" → 21..26). Noted for Task 4 dispatch. |
| 5 ↔ 10 | EchoGuard.spoke at audio.end | consistent |
| 6 ↔ 7, 8, 9, 11 | Config fields used later (translationFallbacks, sonioxUrl, elevenLabsBaseUrl, port, devPage) | not in Task 6's Config list → R6 |
| 6 ↔ 7 | translate/types.ts, claude.ts, fake.ts modified by 7 | consistent |
| 8 ↔ 10 | Tts / SilentTts | consistent |
| 10 ↔ 11 | Session / SessionDeps / makeSession | consistent |
| all | "Do not push" constraint vs ephemeral container | → R7 |

| Task | Self-consistent? |
|---|---|
| 1 | yes after R1–R2 (fixtures follow the phase rules) |
| 2 | yes; feasibility checked: download_assets with defaultScale 2 returns www.figma.com URLs, downloadable after env change |
| 3 | no → R4, R5 |
| 4 | yes (flag trims punctuation — dispatch note) |
| 5 | yes after R4 |
| 6 | yes after R6 |
| 7 | yes |
| 8 | yes |
| 9 | yes (Soniox `confidence` and `finalize` unconfirmed; fake server tests only) |
| 10 | yes after R1–R3 |
| 11 | yes |

## Rulings

- R1: Spec §4 gets a **Phase** paragraph (order: paused, hearing, translating incl. queued jobs and fix re-translation, speaking via playback reports, idle; state sent after the event's messages, except an utterance's opening `state{hearing}` precedes its first partial; replays don't change phase) and the §3 example gains `state idle` after u1's audio.end and `state translating me` after `revised` — spec was self-inconsistent and silent on phase; the example now follows one rule — if wrong: fixtures and session redo their `state` lines, apps unaffected (reducer only stores phase).
- R2: `audio.start` is sent when the first audio chunk is ready (failure before any audio → no audio.start/end); alternatives requested at `final`, `options` sent right after `translated` if ready, else on arrival — makes fixture order deterministic with scripted fakes — if wrong: small reorder in fixtures/session.
- R3: Fixtures hold no `timing` and no mic audio; Task 10's `loadFixture` derives STT tokens / translator / alternatives / failure scripts from the wire lines and compares output without `timing` — spec fixture format stays shared with the apps — if wrong: Task 10 harness rework only.
- R4: `normalizeForCompare` drops the combining circumflex (â î û) — required by the Task 5 echo test; Turkish writes these both ways — if wrong: echo slightly more permissive.
- R5: SentenceChunker: a mark ends a sentence when followed by whitespace or the end of the pushed text, except between two digits or right after a digit at the end (held for next push); short pieces (< minChars) join the next; flush returns the rest — the tests are the spec here — if wrong: chunk boundaries shift, no data loss.
- R6: Config also carries translationFallbacks ("default"|"none", default "default"), sonioxUrl, elevenLabsBaseUrl, port (8080), devPage — later tasks read them — if wrong: one extra field.
- R7: Implementers commit only; the controller pushes this feature branch (never main) after each completed task — the container is ephemeral and the user approved "everything done is pushed to the repo" (roadmap §5) and said "ارفع" — if wrong: a feature branch on the user's repo they can delete.

## Tasks
Task 1: dispatched (base d293c73, implementer sonnet, agent adbf497285ac20813)
Task 1: reviewer dispatched (opus, review package review-d293c73..f09cf7b.diff)
Task 1: review 1 (opus) — Needs fixes: I1 rent-dialogue u3 uses misheard text (must be Figma line 3: بعد العصر → ikindiden); I2 tsconfig rootDir "." emits dist/src/main.js but start is node dist/main.js.
Ruling R8: build uses a separate engine/tsconfig.build.json (rootDir src, include src, outDir dist); `build` = `tsc -p tsconfig.build.json`; tsconfig.json stays for typecheck/tests — plan's build/start pair is otherwise inconsistent — cost if wrong: one script line.
Ruling R9: ready.maxSeconds is a positive integer in the schema (spec §3 table shows the default 1800); the engine sends config SESSION_MAX_S — plan makes SESSION_MAX_S overridable — cost if wrong: none, 1800 still validates.
Ruling R10: @types/node pinned to the newest ^22.x to match the Node 22 runtime — "newest stable" is read as newest matching the runtime — cost if wrong: one version bump.
Ruling R11 (⚠️ ptt): in ptt mode an utterance opens at its first heard token, not at the press; a press with no speech sends nothing; release finalises immediately — spec §4 phase "hearing = an utterance is open" — cost if wrong: Task 10 moves one trigger; fixtures are unaffected.
Ruling R12 (⚠️ error.message): error `message` is a fixed constant per code (translation_failed → "translation failed", tts_failed → "speech failed"); fixture comparisons include `message` — keeps fixtures exact — cost if wrong: Task 10 changes two constants.
Ruling R13 (⚠️ echo-and-noise u3): a no-letter partial is attributed by its token language as tagged (ar → me); dropped as noise anyway, so it never reaches the snapshot — spec §4 Speaker — cost if wrong: none visible.
Note for Task 10 (⚠️ echo window): without playback reports the echo window is audio.start → audio duration (2×9600 B @24 kHz = 0.4 s) + 600 ms; the fake timing must put echo-and-noise u2 inside it.
⚠️ snapshots: controller checked failures/fix-a-word/keep-a-word expected.json against §5 reducer rules — consistent (failed codes, target "" + translated false for failures u1, options cleared, playing/who null).
Task 1: minor (deferred): protocol.ts:114 invalid server msg throws ProtocolError(bad_message) — conflates server bug with client error.
Task 1: minor (deferred): flag schema does not enforce start < end.
Task 1: minor (deferred): protocol.test.ts checks schema only, not fixture structure (binary inside audio window, deltas join to translated, sorted keys).
Task 1: minor (deferred): no boundary tests for replacement ≤200 and speak.text ≤600.
Task 1: minor (deferred): pnpm approve-builds notice for esbuild; add onlyBuiltDependencies before CI (Task 13).
Task 1: fix round 1 dispatched (resume implementer) → commit 593aaac; scoped re-review dispatched (sonnet, review-f09cf7b..593aaac.diff)
Task 1: fix round 1/5 (5 addressed, 0 open; commits f09cf7b..593aaac)
Task 1: complete (commits d293c73..593aaac, review clean after 1 fix round)
Task 1: pushed claude/tercuman-01-engine to origin (593aaac) per R7.
Ruling R14 (Task 2): reference PNG names ios/01..13.png and android/A1..A3.png; design/vitest.config.ts with globals true is added (test uses globals); spec §6 wins over Figma on token values (differences reported); † stripped from strings; empty language cells omitted — brief leaves these open — cost if wrong: renames only.
Task 2: dispatched (base 593aaac, implementer sonnet)
Task 2: implementer DONE (4ad5b3b, 4/4 design tests); reviewer dispatched
Task 2: review (sonnet) — Approved, no Critical/Important. Reviewer checked PNG sizes (804×1748 / 824×1830) and all 13 iOS screens against strings.json.
Ruling R15 (⚠️ nav.conversation): keep "المحادثة" — Nav/Bar carries it as the back button's (hidden) label; apps use it as the back button's accessibility label — cost if wrong: one unused key.
Ruling R16 (⚠️ settings.mode.hint yeh): strings.json keeps the correct MSA spelling with ي (U+064A) ("التلقائي … في"); the Figma caption appears to render dotless ى — treat as a design typo; fix in Figma only if the user asks — cost if wrong: none for the apps.
Task 2: minor (deferred → Plans 02/03 History): duration units (دقيقة/دقيقتان/دقائق plural forms), "<language> · <n> <unit>" row template and the weekday-date header are not in strings.json; apps need them as formatter strings.
Task 2: minor (deferred): key name languages.mine.guest reads like a language entry (it is the "ضيفي يتكلّم" header).
Task 2: minor (deferred): design.test.ts is the plan's test only — no checks for currentColor, PNG sizes, every §7 key, no †, {ar,tr,en} shape; strings[k][l] would not typecheck under strict.
Task 2: complete (commits 593aaac..4ad5b3b, review clean)
Task 3: dispatched (base 4ad5b3b, implementer sonnet)
Task 3: implementer DONE (22a3a5b, 200 tests); reviewer dispatched
Task 3: review (sonnet) — Approved, no Critical/Important.
Task 3: minor (deferred): normalize strips circumflex before tr lowercasing → "ÎŞTE" → "ışte" not "işte" (normalize.ts:84-92); fold after lowercasing.
Task 3: minor (deferred): chunker needs whitespace right after the mark → `…?" Sonra` / `…?)` do not cut (sentences.ts:152) — adds TTS latency for quoted speech.
Task 3: minor (deferred): ellipsis split across pushes leaves a punctuation-only piece prefixed to the next sentence (". Sonraki…").
Task 3: minor (deferred): an empty ⟦⟧ pair invalidates all flags of the utterance (markers.ts:55).
Task 3: minor (deferred): wrapFlag does not guard surrogate-pair splits; findEnd rescans from 0 each push.
Task 3: complete (commits 4ad5b3b..22a3a5b, review clean)
Task 4: dispatched (base 22a3a5b, implementer sonnet)
Ruling R17 (Task 4): segmenter resolutions sent in the dispatch — ids by open order incl. dropped; flag range trims non-\p{L}\p{M}\p{N} ends, ≥2 letters, single lowest < 0.60, tie → first, missing confidence → unflaggable; language by character count with neighbour rule, tie → previous final speaker, else me; previous speaker = last emitted final; forceWho pins who+side language, no switch cuts in ptt; switch = two consecutive final tokens tagged with the other pair language; force-cut ≥12 s from first final token, cut after last sentence-end token in last 6 s else after last final token, one cut per push; flush closes, non-final-only utterance closes with its non-final text — spec §4 Speaker/Boundaries leave these details open — cost if wrong: segmenter edits, fixtures unaffected.
Task 4: implementer DONE (22ac4ae, 214 tests); reviewer dispatched (opus)
Task 4: review (opus) — Needs fixes. ❌/Important: (1) flush() puts the non-final tail into a final that has finals and counts its language over the tail (segmenter.ts:75,157-160) → can duplicate words; (2) plan-mandated: the switch rule fires on sub-word tokens of one foreign word/name ("محم"+"د", " Ah"+"met"). ❌ (minor-rated, binding-resolution deviations): endpoint resurrects previous push's tail (:38-40); force-cut remainder keeps old forced speaker (:104); [nf X, end] with nothing open discards X.
Ruling R18 (switch unit): the language-switch rule counts WORDS, not tokens — a word = final tokens joined up to the next token with leading whitespace (the last word may still be growing); a switch needs two consecutive words, each word's own language (character majority of its tagged tokens) being the other pair language — spec §4 intends words; Soniox tokens are sub-word — spec §4 wording updated to "two consecutive final words" in the same fix commit — cost if wrong: segmenter edit only.
Ruling R19 (endpoint): an endpoint closes with the utterance's finals; with no finals, with the non-final tokens of the same message; with neither, dropped as noise. No fallback to a previous push's tail. [nf X, end] with nothing open → u1 opens at X and closes as final "X" — Soniox finalises tokens before <end>; withdrawn hypotheses must not resurrect — cost if wrong: rare edge texts.
Ruling R20 (forced remainder): amends R17/res. 4 — a force-cut remainder continues its parent utterance's speaker even if forceWho changed meanwhile (it is the same speech) — documented in code and pinned by a test — cost if wrong: one line.
Ruling R21 (plan-mandated minor 6): force-cut without a sentence end cuts at a word boundary: before the last final token that starts with whitespace (never inside a word); if the window holds a single word, after the last final token — keeps the rule's intent without splitting names — cost if wrong: one function.
Task 4: minor (deferred → Task 10): withdrawn non-final text (push([]) after partial) leaves the client showing a stale partial; segmenter emits nothing for empty text.
Task 4: minor (deferred): test gaps beyond the fix-round tests.
Ruling R22 (switch current language): for the switch test the open utterance's current language is the WORD-count majority of its earlier words; a tie means no switch — character majority let one long foreign name tip the balance ("Ben محمد ile konuştum" split) — cost if wrong: one helper.
Task 4: fix round 1 → d431483 (220 tests); scoped re-review dispatched (sonnet)
Task 4: fix round 1/5 (all addressed, 0 open; commits 22ac4ae..d431483)
Task 4: complete (commits 22a3a5b..d431483, review clean after 1 fix round)
Ruling R23 (Task 5): EchoGuard window per spoken id: from spoke() time until spoke time + audioMs + tailMs, unless playback reports exist for that id — playback started opens the window until ended + tailMs; playback reports may arrive before spoke() (client reports playback started while audio is still streaming) and are remembered for that id; entries whose window closed are pruned; heard text compared against every open entry of the same language; similarity ≥ threshold → echo — interface says spoke() is called at audio.end — cost if wrong: window a few hundred ms long.
Task 5: dispatched (base d431483, implementer sonnet)
Task 5: implementer DONE (4ab3885, 231 tests); reviewer dispatched (sonnet)
Task 5: review (sonnet) — Needs fixes: I1 isEcho ≈180 ms/call at 80 spoken × 40 heard words (wordsEqual spreads code points per DP cell, guard.ts:133-139) — blocks the event loop.
Ruling R24 (plan-mandated I2, 4-word reply sharing 3 spoken words scores 0.75 → echo): keep the spec formula and 0.72 threshold now; Task 12 measures false drops on real audio and tunes — spec §4 fixes the threshold; the window is short and the apps also run the platform echo canceller — cost if wrong: an occasional short reply spoken over playback is dropped.
Note for Task 10: cap a `started`-without-`ended` echo entry at the session layer (lost ended report).
Task 5: minor (deferred): a late `started` after the spoke-window entry was pruned becomes an orphan; 5-minute orphan retention is a magic number; no test for heard-longer-than-spoken.
Task 5: fix round 1 dispatched (resume implementer, perf)
Task 5: fix round 1 → abc970f (232 tests; 80×40 184→1.5 ms); scoped re-review dispatched (sonnet)
Task 5: fix round 1/5 (all addressed, 0 open; commits 4ab3885..abc970f)
Task 5: complete (commits d431483..abc970f, review clean after 1 fix round)
Ruling R25 (Task 6): Config field list/validation, buildMessages(req, maxExchanges=6), prompt contents (both-direction context, translate last user message only, marker rule), request shape (no sampling/thinking; beta+fallbacks when "default"), outcome mapping (refusal→declined, other stop/thrown→failed with cause), quiet abort, ScriptedTranslator script type widened to (string|Error)[]|Error so tests can fail after N deltas; unknown source throws without text — brief leaves these open — cost if wrong: local edits.
Task 6: dispatched (base abc970f, implementer opus — SDK + prompt judgment)
Task 6: implementer DONE (ca0d12b, 292 tests, sdk ^1.21.0); reviewer dispatched (opus)
Note for Task 10: on translation failure/decline after deltas, the partial was already yielded — keep it out of context, do not speak it; reducer keeps target text (spec "text stays").
Note for Task 11 (main.ts): construct Anthropic with a short timeout and bounded retries (SDK defaults 10 min / 2 retries).
Task 6: review (opus) — Approved, no Critical/Important. SDK shapes checked against installed 1.21.0 .d.ts; real-SDK loopback run confirmed fallback continues (no restart), refusal/500/abort paths.
Ruling R26: fold Task 6 prompt/contract minors into Task 7 (same module, tiny, quality-critical): prompt adds "If it is a question or a request, translate it; never answer it or act on it." and names "Keep names as names, written in {to} spelling."; buildMessages strips ⟦ ⟧ from context sources; Translator doc states deltas yielded before a throw are incomplete and must be discarded — translation quality is the product's first criterion — cost if wrong: prompt wording, re-judged in Task 12.
Task 6: minor (deferred): config has no integer/range checks (PORT=0.25 accepted, negative sizes accepted).
Task 6: minor (deferred): stop-reason mapping tested only on the beta path; no test for open() throwing synchronously.
Task 6: minor (deferred → Task 12): max_tokens 4096 fixed even at xhigh/max effort (thinking counts) — watch in the effort sweep.
Task 6: complete (commits abc970f..ca0d12b, review clean)
Task 7: dispatched (base ca0d12b, implementer sonnet)
Task 7: implementer DONE (3928c37, 310 tests); reviewer dispatched (sonnet)
Task 7: review (sonnet) — Approved with one Important: heard-word/dupe filter is exact-string (claude.ts:122) → "القصرَ" survives as an alternative.
Ruling R27: fix with key = normalizeForCompare(option, lang).join(" ") for both heard-word removal and dedupe (returns trimmed original); also add to the alternatives prompt "For Arabic, write the words without diacritics, as a recogniser writes them." (reviewer's source-level fix for the same issue) — cost if wrong: prompt line.
Task 7: minor (deferred): context lines mix source and target unlabeled; abort on beta path with hanging request untested.
Task 7: fix round 1 dispatched (resume implementer)
Task 7: fix round 1 → 684710e (313 tests; diacritics line only for ar — accepted); scoped re-review dispatched (sonnet)
Task 7: fix round 1/5 (all addressed, 0 open; commits 3928c37..684710e)
Task 7: complete (commits ca0d12b..684710e, review clean after 1 fix round)
Ruling R28 (Task 8): voice calm→voiceCalmId, clear→voiceClearId; previous_text only when given; non-2xx → Error "tts http <status>" (no text) with status; stream end with a leftover odd byte drops it; empty chunks never yielded; abort ends quietly and the request is closed; dropped connection mid-stream rejects; SilentTts default 60 ms/char, 100 ms (4800-byte) chunks, honours abort — brief leaves these open — cost if wrong: adapter edits.
Note for Task 10: fixtures need exact TTS chunk sizes (2×9600) — add a ScriptedTts in tts/fake.ts there if SilentTts cannot reproduce them.
Task 8: dispatched (base 684710e, implementer sonnet)
Task 8: implementer DONE (commit 070ce6d); review package generated
Task 8: reviewer dispatched (sonnet, package review-684710e..070ce6d.diff)
Task 8: complete (commits 684710e..070ce6d, review clean)
Deferred minor (T8): elevenlabs.ts:69 a 2xx with null body yields empty audio silently (arguably TtsError); abort-plus-real-failure swallow untested; test `body: any`; no 1-byte-then-large chunk case; trailing slash in ELEVENLABS_BASE_URL would give //v1 (normalise base url in config?).
Ruling R29 (Task 9):
- Dependencies: add ws plus @types/ws.
- sonioxFactory(cfg, opts?{connectTimeoutMs=5000, closeTimeoutMs=2000}).
- SttError {status?, code?, detail?} lives in stt/types.ts; the message holds the code only.
- An empty token array does not notify.
- onError fires at most once; an unexpected close (even 1000) counts as an error, but a close after close() or `finished` does not.
- close() is idempotent and always resolves.
- on* callbacks replace each other.
- ScriptedStt exposes languages and keepAlives; scriptedFactory(opts?{failConnect}) supports Task 10's stt_unavailable path.
Why: the plan leaves the lifecycle open, and the session needs exactly one end signal per stream.
Cost if wrong: small adapter rework.
Task 9: dispatched (base 070ce6d, implementer sonnet)
Task 9: implementer agent ab14eafafdd3a36c2
Task 9: implementer DONE (commit f36b0de); reviewer next
Task 9: reviewer dispatched (sonnet)
Task 9: complete (commits 070ce6d..f36b0de, review clean)
Deferred minor (T9): soniox.ts:240-243 hardcoded 200 ms close grace (uncleared timer; unref/clear), terminate fallback untested; finished-then-server-close untested; error_code 0 counts as error; doClose sends "" even after finished. Note for Task 10: a throwing onTokens/onError callback becomes an uncaught exception inside ws emitters — Session callbacks must never throw (try/catch → internal error).
Note (T9 report): implementer says `pnpm --filter engine` from repo root printed "No projects matched" (package name is "engine", workspace lists engine) — check in Task 11/13 CI.
Ruling R30 (Task 10): full resolution list in task-10-rulings.md (same directory). Key points:
- additions: sessionId dep, whenIdle(), timers through global setTimeout/setInterval (tests use fake timers).
- replay: binary runs normalised to one marker; error messages are fixed constants.
- ended codes: 4400, 4429, 1011, 1000.
- recogniser: buffers 3 s while opening; one silent reopen, then a second drop within 10 s is fatal 1011.
- final: echo check first.
- pause: aborts and drops queued jobs.
- fix: head of the queue after the running job.
- replay: honoured with speak off.
- guest change: drops the open utterance, reopens, clears context.
- limits: the idle limit counts while paused too.
Why: the spec leaves these open, and the session needs deterministic fixture order.
Cost if wrong: localized session rework.
Task 10: dispatched (base f36b0de, implementer opus)
Task 10: implementer agent afd408494a97b0766
Task 10: implementer DONE_WITH_CONCERNS (commit 0cdfd40; 391 tests, 7 fixtures exact). Concerns: session.ts 639 lines after 8 helpers split (observation); speech starts after full translation (see R31); ScriptedTts tests after code (process); pause flush updates previous speaker (harmless); 20 silent-rule decisions listed in report.
Ruling R31: v1 keeps speech after `translated` (spec §4 Phase/R2 order and fixtures rent-dialogue u2 encode audio.start after translated); overlapping TTS with the translation stream is deferred to Task 12 latency measurement — fixtures are shared with the apps and most utterances are 1–2 sentences — cost if wrong: first-audio latency on multi-sentence utterances is one translation-tail longer; revisit with numbers.
Task 10: reviewer dispatched (opus, review-f36b0de..0cdfd40.diff)
Ruling R32 (Task 11): written to task-11-rulings.md. Main points:
- Auth: header auth, with a ?token&install query fallback only when DEV_PAGE=1. Rejection order is 404/401/400/429, written as raw HTTP.
- Frames: maxPayload comes from cfg. A binary frame over 6400 bytes closes with 1009; an odd frame is dropped with bad_message.
- Hello: hello timeout and binary-before-hello both close with 4400. Bad JSON after hello gets a non-fatal bad_message.
- Daily limit: an expiry timer armed from UsageLimiter.remainingSeconds; when it fires, close with 4429.
- Liveness and shutdown: ping every 15 s; SIGTERM shuts down gracefully with 1001.
- main.ts: Anthropic client timeout 20 s, maxRetries 1.
- Dev page: one self-contained file, smoke-checked with Playwright from the scratchpad.
Why: spec §3 sets auth only by headers, which browsers cannot set; the rest fills lifecycle gaps.
Cost if wrong: server-local changes.
Task 10: review 1 (opus) — Needs fixes: I-1 echo windows stay open forever after pause (playback.clear without echo ended) and for replays (no cap). Spec ✅; 20 decisions accepted.
Task 10: minor (deferred): M1 auto-mode failed recogniser open discards up to 3 s buffered speech (recogniser.ts:117-120) — user-facing, triage first in final review.
Task 10: minor (deferred): M2 audio_rejected logged per frame (session.ts:304-307) — log once/count.
Task 10: minor (deferred): M3 replay id unbounded free string logged (session.ts:505,534) — validate ^r[\w-]{1,32}$ (schema) or don't log.
Task 10: minor (deferred): M4 fix with blank replacement → bad_message, undocumented decision.
Task 10: minor (deferred): M5 JobQueue.cancel of running job waits for next push (jobs.ts:71-85) — pump after cancel.
Task 10: minor (deferred): M6 re-translation after guest change uses new pair's context (session.ts:439, context.ts:16-18).
Task 10: minor (deferred): M7 failed re-translation leaves old misheard exchange in context (session.ts:461).
Task 10: minor (deferred): M8 STT close failure unlogged (recogniser.ts:79); tts_failed logs no vendor status (session.ts:505).
Task 10: minor (deferred): M9 utts registry never pruned (bounded by SESSION_MAX_S).
Task 10: minor (deferred): M10 marker-strip regex defined 3× (session.ts:42-44, options.ts:3, protocol.ts:103) — export stripMarkers.
Task 10: minor (deferred): M11 test gaps: fix during translation stage; fix while other utterance's job runs; close() while recogniser opening.
Task 10: minor (deferred): M12 wrong test comment session.test.ts:850.
Task 10: minor (deferred): M13 session.ts 639 lines; jobs.ts JobBase mixes queue with audio state.
Task 10: fix round 1 dispatched (resume implementer; FIX_BASE 0cdfd40)
Task 10: fix round 1 implementer DONE (commit 932cb65, 393 tests); scoped re-review dispatched (sonnet, review-0cdfd40..932cb65.diff)
Task 10: fix round 1/5 (1 addressed, 0 open — I-1 echo windows after pause/replays; commits 0cdfd40..932cb65)
Task 10: minor (deferred): a `started` playback report for an id with no audio yet stays uncapped (needs buggy/hostile client).
Task 10: complete (commits f36b0de..932cb65, review clean after 1 fix round)
Task 11: dispatched (base 932cb65, implementer opus)
Task 11: implementer agent a8df9133d30c6e40e
Task 11: implementer DONE (commit 8fe92dc; 417 tests; build from dist ok; headless dev-page smoke ok). Reported concerns: (1) dropped phone keeps install id busy → 429 for ~30 s until ping timeout; (2) binary-before-hello closes 4400 with reason "bad hello" not "no hello"; (3) no outgoing backpressure; (4) a pause >120 s hits the idle limit (4429 → client stays offline); (5) dev page untested on real phones.
Ruling R33 (concern 1): a new authenticated upgrade for an install id with a live socket REPLACES it — old socket closed 4409 "replaced", its session closed once and its usage accounted, then the new one opens; spec §3 close codes and §5 Connection gain 4409 (client stays offline on 4409, which stops two-tab ping-pong) — amends the plan's "second concurrent → 429" test: network switches (wifi→cellular) would otherwise leave a user unable to reconnect for ~30 s; spec "one session per install id at a time" still holds — cost if wrong: a second device sharing an install id kicks the first (install ids are per install, so no).
Ruling R34 (concern 4): the idle limit (IDLE_S) counts only while not paused; SESSION_MAX_S still bounds a paused session; spec §4 Limits edited — amends R30 rule 15: while paused the recogniser is closed (no vendor cost) and 4429 leaves the client offline, so a user returning from a >2 min pause would find the app dead — cost if wrong: an abandoned paused app holds a socket up to 30 min.
Task 11: pre-review fix (R33, R34) sent to implementer; concerns 2, 3, 5 → minor (deferred).
Task 11: minor (deferred): binary-before-hello close reason "bad hello" vs "no hello"; no outgoing backpressure; dev page needs a real-phone check (Task 12).
Task 11: pre-review fix done (commit 093a34c; 419 tests). Confirmed implementer decision: replace+account old session before tryOpen — a replace never gives busy, but if the old session exhausted the day the newcomer gets 429 exhausted (tested).
Task 11: minor (deferred): a malformed handshake carrying a valid token+install id can still end the old connection (replace happens before handshake completes).
Note for Plans 02/03: add 4409 to the no-reconnect close codes (spec §5 now says 4400/4401/4409/4429).
Task 11: reviewer dispatched (opus, review-932cb65..093a34c.diff)
Owner decision (2026-12-15): bundle id domain emdatra → proposed `org.emdatra.tercuman` (iOS + Android applicationId); App Store name «المترجم الذكي». To apply after Task 11: Plan 03 line 23 and Plan 02 line 17 working ids → org.emdatra.tercuman. Open point raised with owner: Apple 2.3.8 wants device name ≈ store name; design wordmarks say «ترجمان».
Owner request (2026-12-15): after finishing, release the app to the App Store via osamafa86-dotcom/appstore-release (testflight → upload → submit; submit/release only with explicit owner yes at that time, per that repo's CLAUDE.md).
Task 11: review 1 (opus) — Approved; spec ❌ only for binary-before-hello close reason "bad hello" vs R32 rule 5 "no hello".
Ruling R35: accept close 4400 reason "bad hello" for binary-before-hello (amends R32 rule 5) — spec §3 fixes only the code; the session already owns this case and one reason string for every bad-hello path is simpler — cost if wrong: one string.
⚠️ resolved: shutdown cannot hang on Soniox close — Task 9 review verified SonioxStream.close() always resolves (closeTimeoutMs + 200 ms grace).
Task 11: minor (deferred, TRIAGE FIRST): no 'error' listener on the http server after listen (server.ts:140) — EMFILE/ENFILE accept error crashes the process and drops every session; add listener (+ optional maxConnections).
Task 11: minor (deferred, TRIAGE FIRST): real-timer tests with tight margins — server.test.ts:327 (≥90 ms of a 100 ms timer), :454-460 (40 ms ping), :310 (300 ms connect) — CI flake risk.
Task 11: minor (deferred): replace runs before ws handshake validation (server.ts:102-105) — validate GET/Upgrade/key/version first.
Task 11: minor (deferred): dev page ptt sends audio only while held (devpage.html:453) → 120 s idle cut between presses; send continuously like native apps.
Task 11: minor (deferred): dev page player.live leak for started-without-chunks utterance (devpage.html:710-718).
Task 11: minor (deferred): 426 response lacks `Upgrade: websocket` header (server.ts:68).
Task 11: note: APP_TOKEN appears in URLs for /dev and query fallback — keep DEV_PAGE=0 in production (Task 13).
Task 11: complete (commits 932cb65..093a34c, review clean, 1 ruling R35)
Ruling R36: run the final whole-branch review now over Tasks 1–11 (a523621..ef8414f); Tasks 12–13 wait for owner input (vendor keys + spending cap; hosting choice) and get their own task reviews — those are the plan's stop conditions (billed vendor runs, outward deployment) — cost if wrong: a second, smaller whole-branch pass after 12–13.
Controller doc commit ef8414f: Plans 02/03 app id org.emdatra.tercuman (owner-confirmed), 4409 in no-retry close codes.
Final review: dispatched (opus, review-a523621..ef8414f.diff)
Owner (2026-12-15): App Store Connect record created — bundle org.emdatra.tercuman, SKU `tercuman`, primary language Arabic, name presumed «ترجمان: المترجم الذكي» («المترجم الذكي» alone was taken; owner asked to confirm if different). Device display name «ترجمان». Later (Plan 03 done): add apps/tercuman.yml to appstore-release (source osamafa86-dotcom/Turcuman, workdir ios, team Y4R9ZHWK9Y, sku tercuman).
Final review (opus, a523621..ef8414f): ready with fixes — 0 Critical, 8 Important (I1–I8), minors M-a..M-h, triage of deferred minors. Report kept in conversation; summary below with rulings.
Ruling R37 (I1, amends R24): the echo check tests the time the utterance OPENED (its first heard token) against each window [playback start, playback end + 600 ms] (or the no-report window); closed windows are kept 5 s past their end before pruning; spec §4 Echo edited — a real echo's final arrives after endpointing (~1 s after playback end), so testing the final's arrival misses it — cost if wrong: a real reply that starts within 600 ms of playback end and repeats the translation's words is dropped.
Ruling R38 (I2, amends plan Task 5 Step 3 three-word floor): fewer than 3 heard words → echo only when they match the WHOLE translation of X or its last sentence (similarity ≥ 0.72 on the normalised text, not a sub-run) — "Evet"/"نعم" would otherwise ping-pong forever, each round billed — cost if wrong: a guest's one-word reply identical to the translation just spoken, said within 600 ms of its end, is dropped.
Ruling R39 (I3, amends R29): the Soniox adapter delivers empty token arrays; when an open utterance has no final tokens and its heard text becomes empty, the segmenter closes it as dropped{noise} — empty non-final list means the hypothesis was withdrawn — cost if wrong: if Soniox sends empty lists mid-hypothesis, utterances split (Task 12 noise-only bench checks it).
Ruling R40 (I4, Task 10 M1): a failed recogniser open keeps the bounded audio buffer in auto mode so the silent reopen sends it; discard only in push-to-talk — cost if wrong: a first sentence arrives a few seconds late after an outage.
Ruling R41 (I5, amends R32 rule 3): bad token → accept the upgrade, send error{unauthorized}, close 4401; no daily minutes left → accept, send error{limit_reached}, close 4429 (what spec §3 already says). Missing/malformed install id, wrong path, non-upgrade request keep their HTTP status (client bugs, not states) — apps only read close codes — cost if wrong: unauthenticated clients complete a handshake (Task 13 per-IP limits cover it).
Ruling R42 (I6, amends R30 rule 3, spec §3/§4/§5): new close code 4408 "session over": SESSION_MAX_S and IDLE_S end the session with 4408 and no error message; the client reconnects at once (no back-off, screen archived as on any drop). 4429 + error{limit_reached} is only for the daily limit. A time cap (session max or daily remainder) waits for phase idle or paused, up to 30 s more, so a sentence is not cut — cost if wrong: a client that sends no audio while not paused reconnects every 2 min (no vendor cost).
Ruling R43 (I7): no code change now; Task 12 bench adds code-switched Arabic with two consecutive English words; if Soniox tags them en, require a longer run or a pause before switching (spec change then) — cost if wrong: such sentences split until Task 12.
Ruling R44 (I8 + back-pressure): deferred to Task 13 as required hardening steps written into the plan (inbound audio ≤ 1.5× real time per session, ≤ 3 queued replays, global concurrent-session cap, per-IP connect limit, outgoing bufferedAmount cap); Task 12 runs only with the owner on a private token — cost if wrong: none before deployment; Task 13 may not ship without them.
Ruling R45 (minors folded into the fix wave): M-a translator + alternatives client timeout 8 s, maxRetries 1 (worst stall 16 s, Task 12 tunes); M-c unhandledRejection → log code and continue, uncaughtException → log code and exit 1; M-f daily usage counts session time minus paused time; M-h spec §5 + Plans 02/03: a close on a socket the client already abandoned is ignored; fix-now triage: http server 'error' listener, replay id ^r[\w-]{1,32}$ (protocol + spec §3), vendor status numbers in tts_failed / STT-close logs (M8), dev page sends audio continuously in ptt; done now because the files are open: real-timer test margins, config integer/range checks, rename strings key languages.mine.guest → languages.mine.guestHeading — cost if wrong: small, all reviewed in the re-review.
Ruling R46: left for Task 12 (need the live services): M-b endpoint time in timing, M-d Soniox liveness watchdog, M-e phase reads translating during synthesis (measure the overlap), max_tokens at high effort, chunker quote handling, error_code 0, dev page real-phone check, R31 alternative (synthesise sentence 1 early, hold PCM until translated) if first audio misses 1500 ms; written into plan Task 12. M-g push-to-talk misattribution and the "leave for later" list stay deferred.
Final review fix wave: dispatched (opus, FIX_BASE ef8414f, brief final-fix-brief.md, report final-fix-report.md)
Final review fix wave: implementer DONE_WITH_CONCERNS (commits ef8414f..866bc52, 10 commits; 467 engine + 5 design tests); scoped re-review dispatched (opus, review-ef8414f..866bc52.diff)
Final review fix wave: re-review (opus) — all addressed (I1–I6, B1–B11, C), no new Critical/Important; implementer choices 1–5 accepted (install id 400 before token; wider no-report echo window; caps let audio through while waiting, decided at close; config ranges beyond brief; dev-page source-only test).
Final review: minor (deferred): a buffer kept after a failed auto-mode open survives a switch to push-to-talk (recogniser.ts:121-128, session.ts:244-250) — up to 3 s of old audio before the next press; clear it in changeMode.
Final review: minor (deferred): a time cap can close at `idle` while a `speak` replay is still voiced (session.ts:602-639) — client reconnects at once on 4408.
Final review: minor (deferred): Plan 01 Tasks 10/11 text still names pre-ruling tests (plan:678, 716-718) — kept as history.
Final review: minor (deferred): segmenter.ts:37 endpoint path opens an utterance on a whitespace-only non-final tail → `dropped` for an id the client never saw (pre-existing).
Final review: minor (deferred): with a broken microphone (no audio, not paused) the client cycles idle→4408→reconnect every 120 s, each cycle charged (R42 consequence).
Final review: minor (deferred): 4401 path completes a handshake for unauthenticated clients and holds it up to 3 s (server.ts:154-165) — Task 13 per-IP limit.
Final review: complete for Tasks 1–11 (fix wave ef8414f..866bc52, pushed). Workspace KEPT: Tasks 12–13 still open (R36) — waiting for owner: vendor keys + spending cap (Task 12), hosting choice (Task 13).
Decisions document (Arabic) committed: docs/reports/2026-12-15-engine-decisions-ar.md (46 rulings, 51 deferred minors)
Owner (2026-12-15) approved Task 12 spending, cap $10 («تمام موافق اكمل»). Keys requested via secure form on env 'turcuman' (personal, this repo): stt-rt.soniox.com Bearer, api.elevenlabs.io xi-api-key, api.anthropic.com x-api-key.
Ruling R47 (Task 12 split): this container's proxy does not carry WebSocket upgrades (/root/.ccr/README.md "Not supported"), so the live Soniox stream cannot run here — plan Task 12 already says "run against the deployed engine of Task 13 instead". Split: 12a now, here = bench tool + Claude and ElevenLabs over HTTPS through the proxy (streamed translation, ⟦⟧ kept in ≥9/10, first-word latency per candidate model, ElevenLabs 24 kHz PCM for ar/tr/en, first-audio latency per TTS model, cost) on a WRITTEN sentence set; 12b after Task 13 = full pipeline with Soniox on the deployed host (contract checks, end-of-speech latency, Step 5 checks, recordings). Keys: Anthropic + ElevenLabs via secure form now; Soniox key goes straight into the host's secret store at Task 13 (entered by the owner) — cost if wrong: the model decision waits for 12b's full numbers.
Ruling R48: the bench keeps a running cost estimate (tokens, characters, audio seconds × bench/prices.json, dated, with source URLs) and stops at --max-usd (default 2 per run) so the task total stays under the owner's $10 cap — cost if wrong: an estimate below the bill if a price is stale (verify price pages before running).
Ruling R49: the implementer makes no live vendor call; the controller runs the bench after the owner saves keys (dummy key values in env, the proxy injects the real ones; NODE_USE_ENV_PROXY=1 for Node fetch).
Task 12a: dispatched (base 8216023, implementer opus, notes task-12a-notes.md, report task-12-report.md)
Task 12a: Anthropic key cannot be a network secret (Anthropic hosts excluded; only an env variable readable by every command, new session needed). Owner told; recommended: enter it with the Soniox key in the host's secret store and run the translation bench there (12b). ElevenLabs secure form aborted (owner asked where to get the key) — re-offer after owner says ready.
Task 12a: ElevenLabs key saved (secure form) and verified — GET /v1/models 200; eleven_flash_v2_5 and eleven_v4_turbo both list ar and tr. Hosting comparison sent to owner: recommended Render (Frankfurt, Starter $7/mo, deploys from GitHub, owner enters the keys there); alternatives Google Cloud Run (60 min WebSocket cap, Gulf regions, harder setup), Railway ($5/mo, 15 min HTTP timeout per third-party source — too short for 30 min sessions).
