# Pre-flight conflict scan — Plan 03 (iOS)

Read-only scan, 2026-12-16. Inputs:
- Plan: `docs/superpowers/plans/2026-12-15-tercuman-03-ios.md` (504 lines; all read). P = line of this plan.
- Spec: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (594 lines; §1, §3, §4 Limits, §5, §6, §7, §8 read in
  full). S = line of the spec. The copy on this branch is byte-identical to the Android branch's (same git blob), so
  it carries every spec sentence added during Android up to 16a1dbb.
- Android plan `docs/superpowers/plans/2026-12-15-tercuman-02-android.md` (700 lines; all read). AP = its line.
- Android workspace (read only): `preflight.md`, `progress.md` (L = ledger line; rulings A1–A62 all read; every
  `minor (deferred)` line read), `task-{1..14}-notes.md`, `task-7b-brief.md`. Android code read where named
  (branch `claude/tercuman-02-android`, head 2c23ea5: `core/HalfView.kt`, `core/NumberDisplay.kt`,
  `core/SessionClient.kt` API, `ui/components/UtteranceText.kt` `drawnText`, `ConversationViewModel.kt`
  `ConversationUi`, `.github/workflows/android.yml`).
- Repository at HEAD `ec82b3a`: `protocol/fixtures/` (14 files), `design/` (tokens.json, strings.json,
  number-display.json, icons/, brand/, reference/, test/design.test.ts), `engine/src/protocol.ts`,
  `engine/src/server.ts`, `engine/src/config.ts` (limits), `deploy/vps/engine.env`, `.github/workflows/engine.yml`,
  `.gitignore`. Blob ids of `design/strings.json`, `tokens.json`, `number-display.json`, `design.test.ts`, the spec
  and both plans are identical on the iOS and Android branches (checked with `git rev-parse <branch>:<path>`).
- This iOS workspace's `progress.md` (rulings I1, I2; owner authorised merge and push) and the existing
  `task-4b-brief.md` (the controller has already chosen "Task 4b" in core for A38/A53; section 9 agrees).
- Probes run here (section 11): Swift 6.4.4 on Linux, a throw-away package under the scratchpad, Foundation
  behaviour, `actions/runner-images` readmes, XcodeGen and swift-snapshot-testing tags and sources, Readex Pro font
  tables.

Verdict words: **agrees** (nothing to do), **defect** (the plan as written fails or misleads), **gap** (missing),
**ruling** (an Android ruling already settles it; its iOS form is in section 8), **question** (section 10).

---

## 1. Each task against itself

| # | Task | Checked | Finding | Plan | Spec / repo |
|---|---|---|---|---|---|
| 1 | 1 skeleton | Files vs steps; smoke test; workflow; commit | (a) **Defect:** `git add ios .github` (P86) with no ignore file: `ios/Secrets.xcconfig` (holds `APP_TOKEN`, P32), a generated `*.xcodeproj` (P25 says not committed), `.build/`, `.swiftpm/`, `xcuserdata/`, `DerivedData/` would be staged; root `.gitignore` has none of them (A9 iOS form). (b) **Defect:** "config file `Secrets.xcconfig` when present" (P83): XcodeGen 2.49.1 fails validation on a missing `configFiles` path unless `options.disabledValidations: [missingConfigFiles]` (verified in `Sources/ProjectSpec/SpecValidation.swift:66,104`); the usual form is a committed base xcconfig with `#include? "Secrets.xcconfig"`. (c) Step 4's expected text is not what Swift Testing prints: the probe printed `✔ Test run with 1 test in 0 suites passed after 0.001 seconds.` (d) Step 7 needs a pushed run, against P34 "do not push" (row 44). (e) Workflow lacks the repository conventions and the scratch-branch record job (A13, A37; section 11). (f) Smoke test and `#filePath` five levels up: **agrees** (probe: `Tests/TercumanCoreTests/X.swift` → five `deletingLastPathComponent` → repository root; test passed). | P74–86 | `.gitignore`; XcodeGen source; probe |
| 2 | 2 models, codec | Tests vs interface | (a) Test expectations agree with data: 7 `.jsonl`; `القصر` at UTF-16 21..<26 (probe); emoji case 3..<11; out of range nil. (b) **Defect (Swift):** `public struct Flag`, `LanguagePair` (and later `Utterance`, `Line`, `Caption`, `ConversationState`) get only an *internal* memberwise init; the app module and Task 9–13 tests (not `@testable`) cannot build them. Every public struct needs a public init. (c) **Defect:** "keys in the order of spec §3, type first" (P113): `JSONEncoder` on Linux writes keys in hash order (probe printed `{"rate":1,"v":1,"mine":"ar","type":"hello",…}`); either build the string by hand or drop the order requirement (the tests compare parsed JSON anyway). (d) **Defect (Linux):** a `JSONValue` built on `JSONSerialization` conflates `1` and `true` (probe: `(1 as Any) as? Bool == true`, `true as? Int == 1`); build it on `JSONDecoder` (probe: decodes `true` as Bool, `1` and `1.0` as numbers, equal). (e) Gap: no encode tests for `config`, `playback`, `speak`, `fix`, `keep`, `ptt`, `bye` and no decode test for `timing` — none of these types is in a fixture (row 73). (f) `substring(utf16:)` should slice `utf16` (not round a `String.Index` to a Character boundary), so a flag edge inside a grapheme does not move. | P90–147 | fixtures; probe |
| 3 | 3 reducer | Tests vs interface; snapshot shape | (a) **Defect (Swift):** synthesized `Encodable` omits `nil` (probe: `{"type":"config","guest":"en"}` — good for A11, wrong here): `snapshotJSON()` must write `"who":null`, `"playing":null`, `"failed":null` as the `*.expected.json` files have them, so it needs a hand-written encode (or `JSONValue`) — otherwise all seven fixture tests fail. `[Int: [String]]` encodes as an object with string keys `"0"` (Dictionary special-cases `Int` keys): agrees. (b) `ReducerTests` bodies are comments (P187–189): write in full (A20). (c) Missing Android test `targetLang is the other language of the pair` (AP198) and the Task 3 fix-loop ruling: `targetLang` is recomputed on every `partial` and `final` (L73). (d) `ConversationState` declares only `public init()`; Task 4's caption tests need `(connection:phase:who:…)`. (e) `--filter Reducer --filter Fixture`: two filters are OR'ed by `swift test`: agrees. | P151–195 | `fix-a-word.expected.json` |
| 4 | 4 half views, captions, strings | Tests vs data and interface | (a) Expected strings verified against `design/strings.json`: `idle.body.ar` with `{guestLanguage}` = `languages.name.tr.ar` = `التركية`; guest idle Turkish texts; `Çeviriyorum…`, `Dinliyorum…`, `أقرأ الترجمة…`, `متوقف مؤقتاً`, `Listening…`: **agree**. (b) **Ruling A6 vs P217:** the plan's `get` "returns the key and asserts in debug"; A6 / task-4 notes: fail on a missing key **and** on a missing language, `languageName` falls back to the language's own name (question Q5). (c) **Ruling A10, A52:** `statusCaption` lacks the `ended: EndReason?` parameter and `Caption` lacks `kind` (Android: `CaptionKind` with the key of its title). (d) Line levels counted over the lines shown on that half (Android L81 judgement): say so. (e) Labels: `languageName(of:in:)` uses `in` as a parameter name — legal, must be back-ticked inside the body. | P199–226 | strings.json |
| 5 | 5 session client | Tests vs interface | (a) **Ruling A3:** `TransportEvent` has `.opened, .text, .binary, .closed(code:)` only — no way to report an upgrade refused with an HTTP status or a network failure (`.failed(httpStatus: Int?)`). (b) **Plan vs spec:** "back-off restarts at 0.5 s after a successful `ready`" (P263) — spec S329–331: only after 10 s online (row 52). The injected `sleep` alone cannot test "online for 10 s": a clock (or a `now` closure) must be injected too. (c) **Ruling A2, A10, A19:** no `setVisible`, no `ended`, no `bye` on `stop()`, no `start()` after `stop()`, no `undecoded` count. (d) **Defect (Swift concurrency):** `sendAudio(_:) async` on an actor, called 25×/s from the audio thread through separate `Task {}`s, has no ordering guarantee between those tasks: frames can arrive out of order. Frames must go through one ordered queue (an `AsyncStream` continuation consumed by one loop) or the client must be `@MainActor` (question Q4). (e) `nonisolated var states/audio: AsyncStream` are single-consumer streams; tests then have no synchronous way to read the current state (Android had `StateFlow.value`): add `var state` / `var ended` readable on the client. (f) Chunker cases 1000→0, +2000→2, +840→1: arithmetic agrees. | P230–267 | S327–348 |
| 6 | 6 theme | Tests vs interface; files | (a) **Defect (SwiftUI):** "the ten type styles match weight, size and line" against `Typo.displayHero: Font` — a SwiftUI `Font` cannot be inspected; the test needs a plain value (`TypeStyle(weight:size:line:)`) from which `Font` is built. (b) `lineSpacing(_:)` must be `line − font line height` from the real font metrics (SwiftUI has no line-height modifier on iOS 17). (c) Fonts: the bundled variable font's named instances have PostScript names `ReadexPro-Regular`, `-Medium`, `-SemiBold` (read from its `fvar`/`name` tables, section 11): `Font.custom(<instance>, size:, relativeTo:)` scales with Dynamic Type through the SwiftUI environment (snapshot traits included); the plan's `UIFontDescriptor` + `UIFontMetrics` route reads `UITraitCollection.current`, which a snapshot does not set — unverified on iOS which route is reliable; the font test should cover all three instance names. (d) Icons as template SVGs in the asset catalogue: the SVGs use `stroke="currentColor"`; whether Xcode's SVG renderer honours `currentColor` is unverified — replace it with black at conversion and prove with an icon snapshot (Android did the same with a golden, L109). (e) App icon "exported from Figma node 3:16" (P274): Figma may not be reachable; `design/brand/app-icon.svg` must be rasterised to a 1024 px PNG (ImageMagick `convert` exists here; quality unverified) (row 78). (f) Parity tests should also cover `space` and `radius` and fail on a JSON key with no Swift property (Android task-6 notes; minor L113). | P271–293 | tokens.json; font tables |
| 7 | 7 components | Tests vs interface | (a) **Question Q3:** "tapping the flagged word calls `onFlagTap(0)` and tapping elsewhere does not" cannot be done in a unit test on SwiftUI without a UI-test runner or a third-party inspector; through `OpenURLAction` only the handler can be called. (b) **Ruling A38/A53:** lines must be drawn through the core display text (section 9). (c) **Ruling A6 (minor L134):** `Seam`, `ListenButton`, `TalkButton`, `IconButton`, the `ExchangeBlock` replay need accessibility labels as required parameters. (d) **Ruling A10, A52:** `StatusCaptionView` needs a tap for the ended caption and must pick icon and colour from `Caption.kind` and the speaker, never from text; `role: Who` is non-optional (Android made it optional). (e) **Defect (SwiftUI):** a zero-distance `DragGesture`'s `onEnded` is not called when the gesture is cancelled; release *and* cancellation need `@GestureState` (its reset runs on cancel) — and per the Task 7 fix round the hold must survive the finger drifting off (L142). (f) `flaggedAttributedString` mapping UTF-16 offsets → `AttributedString` indices: feasible (`String.Index(utf16Offset:)` → `AttributedString.Index(_:within:)`). (g) Recording with `withSnapshotTesting(record: .all)` in code: see row 88. | P297–327 | S288–311 |
| 8 | 8 audio | Tests vs interface; platform | (a) **Ruling A5:** `AudioEngine` and `AudioSessionController` are concrete; Task 9 fakes every collaborator → protocols `Mic`, `Player`, `AudioRoute` here. (b) **Plan vs spec:** `interruptions: AsyncStream<Void>` (P350) cannot say "the interruption ended", which spec S352–355 needs for the automatic `resume` (A2, A43): `.began` / `.ended(shouldResume:)`. (c) **Gap:** no test of `AudioSessionController` at all although Review Focus 2 names Task 8; notifications can be posted in a test (`AVAudioSession.interruptionNotification`, `routeChangeNotification`, `mediaServicesWereResetNotification`, `AVAudioEngineConfigurationChange`) with crafted `userInfo`. (d) **Defect (Swift 6):** the input tap block and `scheduleBuffer` completion run on audio threads; a closure written inside a `@MainActor` class is inferred main-actor-isolated and Swift 6 traps at run time when it is called off the main thread — they must be `@Sendable`/`nonisolated` and hop explicitly. (e) Conversion test "exactly 32 000 bytes": `AVAudioConverter` sample-rate conversion holds back filter latency until end-of-stream; the test must flush (`.endOfStream`) or allow a small tolerance — unverified. (f) "`.started(u1)` when the first buffer has played": `.dataPlayedBack` fires when a buffer *finishes*, so `started` would be late by one chunk; the engine's echo window starts at `playback started` — use the player node's render time to report the start (question Q12). (g) **Ruling A16, A44:** replay ids reported like `u…`; a sink that cannot play keeps nothing. | P331–363 | S350–357 |
| 9 | 9 model, transport | Tests vs interface | (a) **Ruling A2:** "`onHidden` sends `pause` first and stops both" (P399) must not stop the session. (b) **Ruling A5/A25:** `continueSaved` and the saving tests need a `HistoryStore` that is created in Task 13. (c) **Ruling A27:** "changing the guest language sends `config`" (P399) → it ends the conversation and the next `hello` carries the language. (d) `URLSessionTransport` "tested against a local `NWListener` WebSocket server" (P399): close codes and headers can be produced with `NWProtocolWebSocket`; an HTTP 401/503 *answer to the upgrade* cannot be chosen through its client-request handler (it only accepts/rejects) — a plain TCP `NWListener` writing an HTTP response is needed; whether `URLSessionWebSocketTask` exposes that status (`task.response`) is unverified. (e) Logger subsystem `app.tercuman.ios` (P401) ≠ bundle id `org.emdatra.tercuman` (P23) (A1 iOS form). (f) **Ruling A16:** `canReplay`, `canReplayForGuest` ("translated", not "spoken"), 2000 limit; `replayForGuest` test text `Bugün ikindiden sonra görebilir miyim?` agrees with `rent-dialogue`. (g) Missing fields vs Android `ConversationUi`: `ended`, `canReplay`, `speaker` (A10, A16, A52). (h) `isIdleTimerDisabled` set by the model couples a model test to `UIApplication`: set it from the screen (A17 iOS form). | P367–403 | S350–377 |
| 10 | 10 screen | Tests vs layout and interface | (a) **Ruling A49 vs P415:** "controls row at its outer edge … `ScrollView` anchored to its seam edge … seam band (112 pt)" as a row of the `VStack` — the opposite of what Figma/spec show and Android built: controls by the seam, newest line at the reader's outer edge, the band under the halves' inner edges. (b) **Question Q3:** "a tap at the on-screen position of its language chip" on a 180°-rotated half needs a real touch (UI test) or an accessibility-frame check. (c) Interface takes `openMyLanguage` / `openGuestLanguage` closures; Android moved "which sheet is open" into screen state (task-12 notes). (d) **Ruling A50, A51** captions; **A52** look by kind; **A10** both captions tappable when ended. (e) Snapshot names and frames exist (`design/reference/ios/03.png`, `04`, `05`): agrees. | P407–417 | S275–311; reference/ios |
| 11 | 11 sheets, PTT, handheld | Tests vs rulings | (a) "releasing or sliding off calls `talk(.guest, down: false)`" (P428) — Android ruling in Task 7's fix round and task-11 notes: sliding off while the finger is down does **not** end the hold; release or cancellation ends it once. (b) **Ruling A7** handheld Ink although `ios/10.png` is Porcelain; **A26** handheld + PTT; **A40/A54** fades 0.8 / 0.5 and the `Waveform`; **A55** `a11y.fix.confirm`; **A56** both chips → owner sheet; **A57** sheet scrolls, field into view (iOS keyboard); **A58** sheet closes only when the message was accepted; **A39** no "soon" rows (`languages.more` only). (c) No iOS system back: closing a sheet with VoiceOver's escape gesture (`accessibilityAction(.escape)`) is the iOS counterpart (gap, row 103). | P421–432 | S305–311 |
| 12 | 12 onboarding, navigation | Tests vs platform | (a) `MicPermission` over `AVAudioApplication` (iOS 17 API, `recordPermission` has exactly undetermined/denied/granted): agrees. (b) **Ruling A59–A62:** Welcome as frame 01 (two parts), microphone screen follows the system, two places for the microphone screen, status-bar style by surface. (c) `Route` with `.welcome`, `.mic`, `.conversation(saved:)` pushed on a `NavigationStack` path makes the conversation a pushed page with a back button; Welcome/mic/conversation should be the stack's *root* switch, history/saved/settings the pushed routes. (d) "status changing to `denied` while in the background": iOS terminates an app whose microphone permission is revoked in Settings — the test is "relaunch shows the microphone screen", not "return". (e) Hosted unit tests launch the app (row 99). | P436–450 | S421–424 |
| 13 | 13 history, settings | Tests vs interface | (a) **Ruling A5:** `HistoryStore` must be a protocol (declared in Task 9) with `conversation(id:)` (A34); SwiftData has no auto-increment `Int` ids — the store assigns them. (b) Search: Linux probe shows `folding(.diacriticInsensitive)` removes neither Arabic harakat nor the hamza of `إ`; the normaliser must use explicit tables (U+064B–U+065F, U+0670, tatweel U+0640, `أ إ آ ٱ`→`ا`), Turkish lower-casing (probe: `KİRALIK`→`kiralık`, `Is`→`ıs`) then `ı`→`i` (A33). Pure → belongs in `TercumanCore` with Linux tests (question Q6). (c) "settings (13, Ink)" (P476) → follows the system setting, goldens in the frame's mode plus the other (A60, task-13 notes). (d) "The saved-conversation screen opens a short session only to replay" (P478) → A4, A32, A35. (e) "Modify `ConversationModel.swift` (save on change)" → done in Task 9 (A25). (f) Dates: an `ar` locale formats with Arabic-Indic digits; Global Constraint P27 "Western digits" → `ar@numbers=latn` (or `Locale(identifier: "ar").with numbering latn`), clock/calendar/zone injected. | P454–480 | S359–377 |
| 14 | 14 signing, device pass | Steps vs environment | Needs an Apple Developer account, signing material and a phone (owner). `git add -A` from the root (P504) (A9 form: path-limited). TestFlight from the runner needs an App Store Connect API key and is "distribution" — spec §1 S34 excludes store publishing (question Q10). `app.name` / display name (A23). The CI build needs `APP_TOKEN` from a repository secret (Android task-14 notes). | P484–504 | S34 |

## 2. Pairs of tasks sharing a file or an interface

| # | Pair | Produces → consumes | Finding | Plan |
|---|---|---|---|---|
| 15 | 1×2 | `Model.swift` | Task 1 creates it as an "empty namespace"; Task 2 lists it under **Create** again — it is a Modify. `git commit -am` in Task 2 then works only for this file (row 90). | P77, P93 |
| 16 | 1×6 | `project.yml`, `Info.plist`, resources | Task 6 needs `UIAppFonts`, the asset catalogue and the font as resources; it lists neither `project.yml` nor `Info.plist` under Modify. Resources "referenced from the repository" (P83) vs File Structure's copies under `App/Resources/` (P67): row 46. | P77, P83, P274 |
| 17 | 2×3 | `ServerMsg`, `Flag`, `Lang`, `Who` → `reduce`, `Utterance` | Agrees in names. Public inits (row 2b). | P99–114, P160–173 |
| 18 | 2×5 | `ClientMsg.hello`, `Wire`, `ServerMsg.timing` | Agrees. | P109–114, P248–251 |
| 19 | 2×9 | Client message cases used by Task 9 tests: `speak(id:text:lang:)`, `fix(id:flag:replacement:)`, `config(…)` with optional fields, `playback(id:state:)`, `ptt(who:down:)` | `playback.state` type is not fixed (Android: enum `started`/`ended`, task-2 notes). `config` must omit absent fields (A11; Swift's synthesized `encodeIfPresent` already omits `nil` — probe — but a hand-written encoder must keep that; test it). | P109, P399 |
| 20 | 3×4 | `ConversationState` → `statusCaption` tests | Needs a public memberwise init (row 3d). | P167–171, P222 |
| 21 | 3×5 | `reduce` inside the client; `initial`; archive | Agrees on archive ids (`1/u1`, `2/u1`, `h/…` untouched — Android task-5 notes: only ids without `/` get the prefix; `n` counts connections that reached open). `targetLang` recomputation (row 3c). | P173, P250, P263 |
| 22 | 4×7 | `Line`, `Caption` → `UtteranceText`, `StatusCaptionView` | `Caption.kind` (A52) and the ended tap (A10) missing; `Line` public init. | P211–214, P311–312 |
| 23 | 4×9 | `statusCaption`, `Strings` → `ConversationModel` | `ended` parameter (A10). Where the app's `Strings` comes from (the bundled `strings.json`) and one loader for it (Android task-4 notes "one loader") are unstated. | P214–219, P383–385 |
| 24 | 5×8 | `AudioEvent` → `PCMPlayer.handle`; `FrameChunker` → `AudioEngine` | Agrees in types. The chunker is a struct mutated from the tap's thread: it must live in state owned by that thread (or a lock), not on the main actor (row 8d). | P246, P260, P342–346 |
| 25 | 5×9 | `SessionClient` ↔ `@MainActor ConversationModel`; `Transport` ← `URLSessionTransport` | (a) `hello` and `pair` are `@Sendable () -> …` closures called inside the actor, but the settings they read live in a `@MainActor @Observable` store: a synchronous `@Sendable` closure cannot read main-actor state in Swift 6 — make them `async`, or keep a lock-protected snapshot (`NSLock`; `Mutex` needs iOS 18). (b) `.failed(httpStatus:)` (A3) has no producer or consumer. (c) The model must consume `states` from exactly one task. (d) `setVisible` (A2) and `ended` (A10). Question Q4 (isolation). | P247–259, P380–396 |
| 26 | 6×7 | `Palette`, `Typo`, `Icon(name)` | Agrees; icon names are the design names with hyphens (asset names allow hyphens, so A12 does not apply). | P281–286 |
| 27 | 7×10 | `Seam`, `StatusCaptionView`, `UtteranceText` → halves | Seam reports every tap in every state, Off included; the model decides (A10, A45, A47). Accessibility labels (row 7c). | P309–312, P415 |
| 28 | 7×11 | `ExchangeBlock`, `TalkButton`, `HalfSheet`, `ListenButton` | Android's `ExchangeBlock` grew `flags`, `otherFlags`, `onFlagTap`, a text-semantics parameter (Task 11) and a separate `Waveform` component (A40); plan signature `init(role:text:otherLanguage:live:onReplay:)` has none. `TalkButton` drift (row 11a). | P315–319, P430 |
| 29 | 8×9 | `PCMPlayer.events`, `AudioSessionController.interruptions`, `AudioEngine.start` faked in model tests | Protocols needed (A5); interruption began/ended (row 8b); `start` throws vs Android `Boolean` — both fine, the model treats a throw as "no microphone" (held, `pause` sent). | P342–356, P399 |
| 30 | 9×10 | `ConversationModel` → `ConversationScreen` | Screen closures `openMyLanguage` / `openGuestLanguage` vs Android's screen-state sheets; model fields `ended`, `canReplay`, `speaker` missing (row 9g). | P383–395, P415 |
| 31 | 9×11 | `openFix`, `chooseFix`, `keepWord`, `dismissFix`, `setGuestLanguage` | Already in the model's interface (P390–391) — unlike Android, no interface growth needed. Close rule A58 and the 200-character limit (A16). | P390–391, P428 |
| 32 | 9×12 | `AppContainer`, `SettingsStore.onboarded`, `MicPermission` | The model must not be told it is visible while the permission is missing (Android task-12 notes); the route checks permission on every activation (P448). Agrees once said. | P401, P444–448 |
| 33 | 9×13 | `HistoryStore` | Ordering conflict as on Android (preflight rows 17/43 there): Task 9 needs it, Task 13 creates it → A5/A25 iOS form: protocol + in-memory store in Task 9, SwiftData store in Task 13. | P394, P457–473 |
| 34 | 12×13 | `Route.history`, `.saved(Int)`, `.settings`, `.conversation(saved:)` | Agrees; placeholder screens in Task 12 (Android task-12 notes). | P444, P476 |
| 35 | 13×5/9 | Saved-screen replay session vs one session per install | Engine replaces the older connection with 4409 (server.ts R33) and the client never reconnects after 4409 → A4 (lazy session after `bye`, `ptt` mode), A32 (session slot), A35 (`bye` 60 s after the last playback). Spec S375–377 carries A4; A35's sentence is not in the spec yet. | P478 |
| 36 | 1/6×14 | `project.yml` (team, signing, version); app icon | Task 6 already produces the app icon (P274) — unlike Android, where Task 14 did. Team id is in P23 (`Y4R9ZHWK9Y`), so `DEVELOPMENT_TEAM` need not be "untracked" (it is not secret); certificates and profiles are. | P23, P274, P489–492 |
| 37 | 4×(10–13) | String keys consumed by later screens | Every key the screens need exists (73 keys, A6 done in Android Task 0 and on this branch) **except** `app.name` (A23 — Android adds it in its Task 14, not yet done) for `CFBundleDisplayName`. | — |
| 38 | 4b×(7, 10, 11, 13) | `displayText` / `drawnText` (new core task, section 9) → `UtteranceText`, `flaggedAttributedString`, `ExchangeBlock`, saved lines, VoiceOver labels | Not in the plan. Drawn text is not the text: copy, `speak`, the fix word and offsets, search and accessibility labels use `Line.text` and the stored text (task-11/13 notes). | — |

## 3. Task vs Global Constraints / File Structure / "Where each part can be built"

| # | Constraint | Finding | Plan | Reference |
|---|---|---|---|---|
| 39 | Core imports Foundation only (P24) | Holds for everything the core needs: `JSONDecoder`/`JSONEncoder`, `NSRegularExpression` (probe: works on Linux, ranges in UTF-16), Turkish lower-casing (probe), `NSLock`. Swift concurrency (`MainActor`, actors, `AsyncStream`, `Task.sleep(for:)`) is the standard library, available on Linux. Not usable: `Mutex` (Synchronization; iOS 18), `OSAllocatedUnfairLock` (os; not on Linux), `os.Logger` (core does no logging — A19). Swift `Regex` exists but indexes by `Character`; use `NSRegularExpression` where UTF-16 offsets matter. | P24 | probe |
| 40 | Xcode project not committed (P25) | No ignore rule exists (row 1a). | P25 | `.gitignore` |
| 41 | Copy from `design/strings.json`; parity for repeated constants (P26) | `NSMicrophoneUsageDescription` = `mic.body` (P33) and the display name (`app.name`, A23) live in `Info.plist`, a second copy of the text: a parity test (bundle `Info.plist` vs `strings.json`) or generation at build time is needed (question Q7). | P26, P33 | strings.json |
| 42 | Western digits everywhere (P27) | Holds for text the engine sends; dates in History use `DateFormatter`/`FormatStyle` with an Arabic locale, which writes Arabic-Indic digits unless the numbering system is `latn` (row 13f). | P27, P476 | S381 |
| 43 | `ENGINE_URL`, `APP_TOKEN` from `Secrets.xcconfig` (P32) | **Defect:** xcconfig treats `//` as a comment, so `ENGINE_URL = wss://host/v1/session` reads as `wss:`. Known workaround `wss:/$()/host/v1/session`; a test should parse the `Info.plist` value. Missing file (row 1b). | P32, P83 | — |
| 44 | "Do not push or open a pull request unless the user asks" (P34) | Every app task's verification (P85, P290, P324, P360, P400, P414, P429, P447, P477) runs only on GitHub Actions, i.e. after a push. Owner has authorised push for the project (iOS ledger line 5); implementers still never push the real branch — the question is the scratch branch (Q1). | P34 | ledger |
| 45 | Bundle id `org.emdatra.tercuman` (P23) | Logger subsystem `app.tercuman.ios` (P401) — the A1 lesson: use the bundle id. | P23, P401 | A1 |
| 46 | File Structure: `Resources/ … tokens.json strings.json` (P67) vs Task 1 "referenced from the repository" (P83) | Contradiction. Referencing `../design/*.json` from `project.yml` keeps one copy (nothing to drift, no parity test); copies would need one. Recommend references (also for `number-display.json` only in core tests, which read the repository). | P67, P83 | — |
| 47 | File Structure completeness | Missing: `NumberDisplay.swift` (Task 4b), the search normaliser (Q6), `Audio/` protocols (A5), `Data/HistoryStore.swift` protocol + in-memory store (A5), `SessionSlot` (A32), `UI/Components/Waveform.swift` (A40), the shared snapshot helper (A13), `ios/.gitignore`, a base xcconfig, `ios/README.md` (A9: the token in the app can be read), a UI-test target if Q3 chooses one. Two files named `HalfView.swift` (core and app) compile fine in different modules; core type names (`Line`, `Level`, `Side`, `Phase`, `Caption`, `Strings`, `Wire`, `Transport`, `Voice`) clash with nothing in SwiftUI/AVFAudio that the app imports (checked by name; no compiler run). | P46–70 | — |
| 48 | "Where each part can be built" (P14–18) | Linux: verified (`swift test` on a package of the plan's shape passed). P16 "after installing the toolchain": already installed at `/opt/swift/usr/bin`, not on `PATH` — every command must use the full path or export `PATH`. App target: GitHub Actions only (no Mac attached). | P14–18 | section 11 |
| 49 | No background audio mode (P31) | Correct, but iOS suspends the app a few seconds after it leaves the foreground: the `pause` frame and the save must be finished before suspension (`UIApplication.beginBackgroundTask` around them), and on return the socket may be dead without a close event (row 98). | P31, P41 | S352–357 |
| 50 | Sheets inside the halves, never `.sheet` (P29) | Agrees for conversation sheets. Outside the conversation (delete-all confirmation, Task 13) a system `.confirmationDialog`/`.alert` is fine. | P29, P476 | S423–424 |

## 4. Plan vs spec (the spec wins)

| # | Topic | Finding | Plan | Spec |
|---|---|---|---|---|
| 51 | Leaving the screen | Spec: leaving, locking or an interruption **pauses** (`pause`, microphone and player stop, connection kept); resume on return unless the user paused. Plan: "`onHidden` … stops both" (session and microphone) and Review Focus 4 "recording stops". A2. | P41, P399 | S352–357 |
| 52 | Back-off reset | Spec: the sequence restarts from 0.5 s only after 10 s online after `ready`. Plan: after a successful `ready`. | P263 | S329–331 |
| 53 | Which ends are retried | Spec: no reconnect after 4400/4401/4409/4429, 1002, 1003, 1007–1010, HTTP 400/401/403/404/426; every other end (network failure, HTTP 503/429, 1011, unknown codes) is a drop with back-off; 4408 at once; the close code decides, not a fatal `error`; a close from an abandoned socket is ignored. Plan: only the four 44xx codes and 4408. | P263 | S331–338 |
| 54 | Ended connection | Spec: `status.ended` / `status.limit` on both halves; seam, listen button or caption tap archives and starts a new session. Plan: absent. A10. | P222, P309 | S325, S340–342 |
| 55 | Seam taps | Spec: tap pauses a running session, resumes a held one whatever held it (A45); does nothing while not online and not ended (A47); starts a new session when ended. Plan: "the whole band pauses / resumes". | P309, P388 | S290–295 |
| 56 | Replay | Spec: offered for the latest translated utterance whether or not voiced; disabled while paused, not online, or text > 2000. Plan: "the latest translation that was spoken to the guest"; no limits. A16. | P392–393 | S302–304 |
| 57 | Push-to-talk while held | Spec: a press while paused by an interruption or missing microphone first resumes; then counts. Plan silent. A46. | P389, P428 | S305–307 |
| 58 | Interruption end | Spec: when the interruption ends the client sends `resume` unless the user paused. Plan's `AsyncStream<Void>` cannot signal the end (row 8b). | P350 | S352–355 |
| 59 | Hidden screen and drops | Spec: while hidden a dropped connection is archived but not reconnected; reconnect at once when shown. Plan's client has no visibility input. | P256–258 | S355–357 |
| 60 | Grouped numbers | Spec: drawn as one left-to-right unit never broken across lines, flags moved, stored/copied/spoken text untouched; both clients test against `design/number-display.json`. Plan: absent. A38, A53 → Task 4b. | — | S282–286 |
| 61 | Handheld chips | Spec: both chips open the owner's language sheet; the guest's own sheet only in facing layout. Plan silent. A56. | P430 | S308–311 |
| 62 | Conversation boundaries | Spec: cleared (after saving) on guest-language change, on continue, and when shown again ≥ 30 min after hidden. Plan: guest change "sends `config`". A27. | P399 | S370–373 |
| 63 | Saved-screen replay session | Spec: opened at the first replay, push-to-talk mode, after the conversation's session ended with `bye`; `bye` when the screen closes. Plan: "a short session". A4 (and A35, not yet in the spec). | P478 | S375–377 |
| 64 | Modes outside the conversation | Spec: follow the system setting; Welcome "always Ink". Plan Task 13 snapshot "settings (13, Ink)"; Welcome per A59 is drawn as frame 01 (Porcelain upper part, Ink lower part) — the spec sentence is read as "fixed look". | P446, P476 | S421–424 |
| 65 | Search rule | Agrees with S362–363 (case with Turkish rules, diacritics, tatweel, alef forms). A33's addition (dotless `ı` folded to `i`) is a ruling whose spec sentence Android Task 13 has not written yet; the spec here does not have it. | P478 | S362–363 |
| 66 | `targetLang` | Spec: `targetLang` is the other language of the pair; `partial`/`final` set `who` again, so `targetLang` must follow on every `partial`/`final` (L73). Plan does not say. | P173 | S253, S262–263 |
| 67 | Caption table | Agrees cell by cell with the plan's test list, including speaking-me → guest `nil`. Speaking-guest → owner `nil` is the spec (A50 kept it although frame 05 draws a caption). Plan's list has no ended rows (row 54). | P222 | S313–325 |
| 68 | Archive | Agrees: non-final removed, `<n>/<id>`, flags and options cleared, `playing`/`who` null, phase idle, player stops. | P263 | S344–348 |
| 69 | Text limits | `fix.replacement` ≤ 200, `speak.text` ≤ 2000 (also `engine/src/protocol.ts:39,41`); the plan bounds neither. | P391–392 | S84, S86, S304 |
| 70 | Wire constants | Agrees: 16 kHz s16le mono 40 ms / 1280 B up, 24 kHz down; headers; hello fields; install id UUID v4 (`UUID()` is v4; the server's regex is case-insensitive and lower-cases). | P30, P396 | S62–69, S79; server.ts:18 |
| 71 | "Soon" rows | Spec now: pickers list the real languages and end with `languages.more`. Plan has no soon rows: agrees (A39). | P428 | S31 |
| 72 | Live / Recent / Old | Plan levels `[.old, .recent, .recent, .live]` agree with "the two before it Recent". Frames draw one Recent; Android kept the spec (L234) and put it on the owner's list. | P222 | S279–280 |

## 5. Plan vs repository

| # | Item | Finding | Plan | Repository |
|---|---|---|---|---|
| 73 | Fixtures | 7 `.jsonl` + 7 `.expected.json`, names as in P179. Line = `{"dir":"c2s"\|"s2c","msg":{…}}` or `{"dir":"s2c","binary":<n>}`. Server types present: ready, state, partial, final, delta, translated, options, revised, unflagged, audio.start, audio.end, dropped, error; **absent: timing**. Client types present: hello, fix, keep, pause, resume, ptt; **absent: config, playback, speak, bye**. Expected JSON: sorted keys, top `connection, phase, playing, utterances, who`, explicit `null`s, `options` `{}`. | P122, P179 | `protocol/fixtures/` |
| 74 | Tokens | `color` 20 keys named with `/` and `-`, each `{porcelain, ink}` upper-case hex; `space` `[2,4,8,12,16,20,24,32,40,48]`; `radius` `{"8":8,"12":12,"16":16,"20":20,"28":28,"full":999}`; `type` 10 entries `{weight,size,line}` (weights 400/500/600). Agrees with Task 6. | P289 | `design/tokens.json` |
| 75 | Strings | 73 flat keys `key → {lang: text}`. ar only: 57 keys; ar+tr+en: 13 (`status.listening/translating/reading/paused/offline/ended/limit`, `idle.title`, `idle.body`, `ptt.hold`, `ptt.release`, `languages.more`, `a11y.replay`); `languages.guest.title` tr+en; `languages.name.tr` ar+tr; `languages.name.en` ar+en; `languages.name.ar` ar. `{guestLanguage}` only in `idle.body.ar`. No `app.name`. | P26 | `design/strings.json` |
| 76 | Number display cases | `design/number-display.json`: `about`, `open` (U+2066), `close` (U+2069), `pattern`, `cases` (37, each `name, text, flags, display, displayFlags`). Not read by `design.test.ts` (only the clients test it). | — | file |
| 77 | Icons | 25 SVGs, `viewBox="0 0 24 24"`, `fill="none"`, `stroke="currentColor"`, stroke 1.75, round caps/joins, paths only (Android review L111). Names: check, chevron-down, chevron-left, chevron-right, close, copy, edit, history, layout-facing, layout-handheld, lock, mic, more, pause, play, plus, press, replay, search, settings, share, speaker-off, speaker, trash, wifi-off. | P274, P289 | `design/icons/` |
| 78 | Brand | `app-icon.svg`, `symbol.svg`, `wordmark-ar.svg`, `wordmark-latin.svg`. Plan wants a 1024 px PNG "exported from Figma node 3:16": render from `app-icon.svg` instead (Figma may be unreachable; the SVG is the exported source). | P274 | `design/brand/` |
| 79 | Font | Not in this repository (only on the Android branch). `raw.githubusercontent.com/google/fonts/main/ofl/readexpro/ReadexPro%5BHEXP%2Cwght%5D.ttf` reachable here: 278 544 bytes, sha256 `268bba7e1e8f3b14d798b3fb0e40ebaa3fc39308c9ac0020e2faf6df181cc30e` (same as Android's, L111); axes `wght` 160–700 (default 400), `HEXP` 0–100 (default 0); PostScript name `ReadexPro-Regular`; named instances `ReadexPro-ExtraLight/Light/Regular/Medium/SemiBold/Bold`. `OFL.txt` in the same folder. | P274, P289 | — |
| 80 | Reference frames | `design/reference/ios/01.png`–`13.png`, `android/A1–A3.png`. `ios/10.png` (handheld) is Porcelain (A7). Component boards are only in Figma. | P326, P415, P431 | `design/reference/` |
| 81 | Ignore rules | Root `.gitignore`: `node_modules dist .env* !.env.example *.pcm *.wav` — nothing for Xcode/SwiftPM. | P86 | `.gitignore` |
| 82 | CI conventions | `engine.yml`: `on: push` only with `paths` including its own file; `permissions: contents: read`; `concurrency: engine-${{ github.ref }}`, cancel-in-progress; `timeout-minutes` per job; `actions/checkout@v7`. Its paths include `design/**` and `protocol/**`, so a design change runs the engine workflow too. | P84 | `.github/workflows/engine.yml` |
| 83 | Server refusals | `server.ts`: 503 while shutting down or past `MAX_SESSIONS` (production 5, `deploy/vps/engine.env`); 429 past 30 upgrades per address per 60 s (`IP_CONNECT_LIMIT`, `IP_CONNECT_WINDOW_S`) or limiter `busy`; 400 bad URL or install id; 404 wrong path; 426 plain GET of `/v1/session`; 4401 / 4429 after the upgrade with a fatal `error` first; 4400 no text frame within 5 s or an unreadable first frame; 4409 replaced; text frame > 8192 B or binary > 6400 B → 1009; send buffer > 1 MiB → 1011 with no error; 1001 on shutdown. | P263, P399 | server.ts 116–162, 307–337; config.ts 156–194 |
| 84 | Liveness | The server pings every 15 s and terminates a socket that has not answered the previous ping (server.ts `ping()`). `URLSessionWebSocketTask` is believed to answer pings by itself — **unverified**; a test against the local server should prove a pong. No client timeout exists for a connection that never opens (Android needed a 15 s open timeout, L215). | P396 | server.ts:20, 427–431 |
| 85 | Design test | `design/test/design.test.ts` pins 73 keys. Adding `app.name` here changes it to 74, and Android Task 14 plans the same addition (task-14 notes) — whichever branch lands second must not add it again. | — | design.test.ts |
| 86 | Shared files | `design/` and the spec are identical on both branches (blob ids), so no Android decision about copy is missing here. | — | git |

## 6. Mandated items a reviewer would flag

| # | Item | Finding | Plan |
|---|---|---|---|
| 87 | "The same cases as Plan 02 Task N" | P222, P263, P399, P476 point at Android's *plan* lists, which the Android controller rewrote through notes (task-4, 5, 9, 13 notes) and rulings. An iOS implementer given only the plan builds the old behaviour. Each brief must carry the current list. Bodies written as comments (P187–189) are written in full (A20). | P187–189, P222, P263, P399, P476 |
| 88 | Snapshot recording in code | `withSnapshotTesting(record: .all)` (P326) left in place makes every run record and fail; removed by hand it is easy to forget. swift-snapshot-testing 1.19.7 reads `SNAPSHOT_TESTING_RECORD` (`all`/`missing`/`failed`/`never`; default `missing`, which *writes* a missing golden and fails) — set it from CI (`TEST_RUNNER_SNAPSHOT_TESTING_RECORD`, believed to reach the test process through xcodebuild's `TEST_RUNNER_` prefix — unverified), `never` in the verify job. | P326, P416, P431, P449, P479 |
| 89 | One helper | Five snapshot suites (Tasks 7, 10, 11, 12, 13) would each set size, scale, safe area, traits and precision: one shared helper (A13). | — |
| 90 | `git commit -am` with new files | Tasks 2–5 (P147, P195, P226, P267) create files and commit with `-am`, which does not add untracked files: the new sources would be left out. Stage path-limited (`git add ios/TercumanCore`) and check `git status --short` (Android task-2 notes). Task 14 `git add -A` from the root (P504). | P147, P195, P226, P267, P504 |
| 91 | Swallowed decode errors | `decodeServer` returning `nil` is mandated (S116); count them and log the `type` only in debug (A19). | P112 |
| 92 | Token in the app | `APP_TOKEN` in `Info.plist` is readable from any IPA (A9: accepted for v1, written in the README). | P32 |
| 93 | `assertionFailure` in tests | If `Strings.get` asserts on a missing key, one missing key crashes the whole `swift test` process (Swift Testing runs suites in one process) and hides every later result; acceptable as "fails loudly" but say so (Q5). | P217 |
| 94 | Invisible characters | Android needed two fix rounds for literal U+2066/U+2069 in sources (L150, L256): the iOS briefs must require `\u{2066}`-style escapes and a script check (Python) before commit. | — |

## 7. Gaps — behaviour the spec or the server defines that no iOS task implements or tests

| # | Behaviour | Finding | Reference |
|---|---|---|---|
| 95 | HTTP answers to the upgrade | 503/429 retried; 400/401/403/404/426 ended (S334–338). Needs the transport to read the status of a refused upgrade from `URLSessionWebSocketTask` (believed: `task.response as? HTTPURLResponse` after the failure — unverified) and a test server that answers with a status (row 9d). | S331–338; server.ts |
| 96 | Close codes 1002–1010, 1011, unknown | Ended / drop table and "fatal `error` then 1011 → reconnecting" (A3). Test each. | S331–338 |
| 97 | Stalled connection | No open timeout and no liveness on the client (A-Task 9 fix round, L215: 15 s open timeout). | server.ts ping |
| 98 | iOS suspension | Background → `pause` + save must complete inside a background task; on return a socket that died while suspended may show no close event: send/receive errors become a drop (archived, reconnected at once per S355–357). Review Focus 4. | S352–357 |
| 99 | Hosted tests launch the app | App unit tests run inside the host app: `TercumanApp` would build the container, open a session to `ENGINE_URL`, ask for the microphone. A test-launch guard (e.g. an empty root when `XCTestConfigurationFilePath` is set) is needed (Android L214 had the same class of issue). | — |
| 100 | `timing` decode | No fixture holds it; one decode test (task-2 notes). | S106 |
| 101 | Client encodes | `config` (only changed fields, never `null`), `playback`, `speak`, `fix`, `keep`, `ptt`, `bye`, each against the exact JSON of S80–87. | S75–87 |
| 102 | Playback for replay ids | The engine's echo guard uses `playback` for `r…` ids (A16). | S210–216 |
| 103 | VoiceOver | Owner-half lines with a flag get a custom action per flag (`a11y.fix` + word) calling the same handler; each line reads speaker (`a11y.speaker.*`, Arabic on both halves) then text; each half a container named by its language; sheets close with the escape gesture; the Off seam is hidden from VoiceOver when its tap does nothing (task-10 notes, L232). | S281; Review Focus 5 |
| 104 | Control labels | Every icon-only control labelled from `Strings` (A6): seam `a11y.pause`/`a11y.resume`, `history.title`, `settings.title`, `a11y.layout.*`, `a11y.replay` (guest language on the guest half), `a11y.delete`, `a11y.back`, `a11y.close`. | strings.json |
| 105 | Western digits in dates | Row 13f. | S381 |
| 106 | "Saved on the device only" | iOS form of A8: the SwiftData store excluded from iCloud/computer backups (`isExcludedFromBackup` on its directory) and no CloudKit (`ModelConfiguration(cloudKitDatabase: .none)`; no iCloud entitlement). | S28 |
| 107 | Permission revoked | iOS terminates the app; relaunch must show the microphone screen in the conversation's place (A61), no crash. | Review Focus 1 |
| 108 | Failed translation | `Line.failed` has no look and no copy (Android L120, owner's list). | S272 |
| 109 | Caption while `connecting` | Spec silent; Android shows the phase caption (L91). Decide once for both. | S313–325 |
| 110 | Status bar over two surfaces | A62 iOS form: dark status-bar content over the Porcelain guest half, light in handheld Ink, by mode elsewhere. SwiftUI has no per-screen status-bar style on iOS 17 without a hosting-controller override. | S421–424 |
| 111 | `Waveform` | Figma frame 10 (13:784) places a `Waveform` (13:908) behind the listen button (A40); not in the plan. | S308–309 |
| 112 | Install id | UUID v4 created once and kept in `UserDefaults` (P401): agrees. | S62 |
| 113 | Input format with voice processing | With voice processing on, the input node's format can differ from the hardware format (channel count, rate); the converter must be built from `inputNode.outputFormat(forBus: 0)` after enabling it — device pass item. | S67 |
| 114 | Session slot | One live session per app (A32), conversation vs saved-screen replay. | S375–377 |
| 115 | `maxSeconds`, 4408 | No client action beyond reconnecting at once: agrees. | S93, S224–229 |

## 8. Android rulings carried over

Form: **binds** (as decided), **adapted** (iOS form given), **Android-only**. "Task" = the iOS task(s) it lands in.

| # | Ruling (ledger line) | Decided | iOS | Task |
|---|---|---|---|---|
| 116 | A1 (L13) | Packages under the owner-confirmed id | Adapted: bundle id already right; Logger subsystem and any reverse-DNS names use `org.emdatra.tercuman` | 1, 9 |
| 117 | A2 (L14) | Leaving the screen pauses, socket kept; resume on show unless user paused; hidden drop archived, not reconnected; `stop()` sends `bye`, archives; `start()` after `stop()` = next connection; after a kill the screen opens empty | Binds (in spec S352–357). iOS: "hidden" = `scenePhase` background (Q11) or another route on top | 5, 9, 12 |
| 118 | A3 (L15) | Failure/close table; `onFailure(httpStatus?)`; 10 s online resets back-off | Binds; `TransportEvent.failed(httpStatus: Int?)` | 5, 9 |
| 119 | A4 (L16) | One live session; saved-screen replay session opened lazily after `bye`, `ptt` mode, `bye` on close | Binds | 9, 13 |
| 120 | A5 (L17) | Interfaces for the view-model's fakes; `HistoryStore` interface in Task 9 | Adapted: Swift protocols `Mic`, `Player`, `AudioRoute` (+ `PlaybackEvent`) in Task 8; `HistoryStore` protocol + in-memory store in Task 9; SwiftData in Task 13 | 8, 9, 13 |
| 121 | A6 (L18) | Missing copy added to `strings.json` (done, 73 keys); `get` fails on missing key/language; `languageName` falls back to own name | Binds for copy (nothing to add except `app.name`); failure form → Q5 | 4 |
| 122 | A7 (L19) | Handheld is Ink although frame 10 is Porcelain | Binds | 11 |
| 123 | A8 (L20) | No backup of conversations | Adapted: exclude the store from backup, no CloudKit (row 106) | 13 |
| 124 | A9 (L21) | Token in the app accepted, README says so; ignore file before first add; no `git add -A` from root | Adapted: `ios/.gitignore` (`Secrets.xcconfig`, `*.xcodeproj`, `xcuserdata/`, `DerivedData/`, `.build/`, `.swiftpm/`, `build/`, `*.xcresult`), `ios/README.md` | 1, 14 |
| 125 | A10 (L22) | Ended → `status.ended`/`status.limit`; seam/listen/caption tap archives and starts a new session | Binds | 4, 5, 7, 9, 10, 11 |
| 126 | A11 (L23) | Never encode `null` for an absent field | Binds; synthesized `Encodable` already omits `nil` (probe) — test `{"type":"config","guest":"en"}` | 2 |
| 127 | A12 (L24) | Drawables `ic_<name_with_underscores>` | Android-only (asset names keep hyphens) | — |
| 128 | A13 (L25) | Workflow conventions; goldens committed; one screenshot helper | Adapted: `ios.yml` conventions (section 11); `AppTests/__Snapshots__/` committed; one `Snapshot.swift` helper | 1, 6, 7 |
| 129 | A14 (L26) | Font and OFL from `google/fonts` over raw.githubusercontent.com | Binds (verified reachable; same sha256) | 6 |
| 130 | A15 (L27) | No telephony; interruptions from audio focus/route only | Adapted: `AVAudioSession` interruption/route/media-reset notifications and `AVAudioEngineConfigurationChange`; no CallKit `CXCallObserver` | 8 |
| 131 | A16 (L28) | Replay of the latest translated `me` line; disabled when paused, not online, > 2000; playback reports for `r…`; fix text ≤ 200 | Binds (in spec S302–304) | 8, 9, 10, 11, 13 |
| 132 | A17 (L29) | Actions grow in Task 11; keep-screen-on from the composable; `Application` subclass in Task 9; placeholder icon | Adapted: `isIdleTimerDisabled` toggled by the conversation screen's appear/disappear and scene phase; model already has the fix/language actions; icon in Task 6 | 9, 10 |
| 133 | A18 (L30) | Edge to edge; seam = centre of the safe area | Binds (plan already says safe area) | 10 |
| 134 | A19 (L31) | Undecodable count; debug log of `type` only | Binds: `undecoded` on the client; `Logger` in debug | 5, 9 |
| 135 | A20 (L32) | Device steps wait for the owner; CI artifact + checklist; comment bodies written in full | Adapted: Task 14 delivers a simulator-tested build, the signing setup the owner can complete, and `docs/reports/ios-device-pass.md` with empty results | 14, all |
| 136 | A21 (L42) | AGP built-in Kotlin | Android-only | — |
| 137 | A22 (L43) | compileSdk 37.2 | Android-only (iOS counterpart: pin Xcode and simulator, Q2) | — |
| 138 | A23 (L44) | App label `app.name` = «ترجمان» from `strings.json` | Adapted: `CFBundleDisplayName` from `app.name`; key not yet in the file (Q7) | 1 or 6, 14 |
| 139 | A24 (L45) | androidx signature permission | Android-only | — |
| 140 | A25 (L63) | View-model saves in Task 9; Task 13's two saving tests move to 9 | Binds | 9, 13 |
| 141 | A26 (L64) | Handheld + PTT: two talk buttons labelled `a11y.speaker.*` with `ptt.*` caption | Binds | 11 |
| 142 | A27 (L65) | Conversation boundaries | Binds (spec S370–373) | 9 |
| 143 | A28 (L66) | English texts for the guest sheet | Binds; already in `strings.json` | — |
| 144 | A29 (L67) | Client, reducer, view-model on one thread; transport delivers in order | Adapted → Q4 (`@MainActor` client recommended) | 5, 9 |
| 145 | A30 (L68) | No user pause in PTT; frames flow in both modes while not held | Binds | 9 |
| 146 | A31 (L69) | Blank/unparsable `ENGINE_URL` → `failed(404)` (ended, not retried) | Binds | 9 |
| 147 | A32 (L70) | `SessionSlot.take` stops the previous holder with `bye` | Binds | 9, 13 |
| 148 | A33 (L82) | Search folds `ı`→`i` after Turkish lower-casing; `LIKE` escapes | Adapted: folding binds; escaping is Android-only (SwiftData `contains` has no wildcards); spec sentence still owed | 13 |
| 149 | A34 (L83) | Deleting a conversation still on screen clears the screen (no write-back) | Binds | 13 (+ model) |
| 150 | A35 (L84) | Replay session `bye` 60 s after last playback; reopened by next tap; waiting replay shows caption | Binds | 13 |
| 151 | A36 (L103) | Maven mirror | Android-only, withdrawn (L105) | — |
| 152 | A37 (L106) | Goldens recorded on a CI scratch branch; results back by git | Adapted: `shots/ios` → `shots/ios-out` (artifact host is refused here, L108) | 1 |
| 153 | A38 (L119, L123) | Grouped numbers wrapped in isolates for drawing; flags moved | Binds → Task 4b in core | 4b, 7, 10, 11, 13 |
| 154 | A39 (L130) | No "soon" rows | Binds (spec S31) | 11 |
| 155 | A40 (L131) | `ExchangeBlock` Live/Past; fading by caller; `Waveform` component | Binds | 7, 11 |
| 156 | A41 (L161) | Ducking is not an interruption | Adapted: only `AVAudioSession` interruption `.began` pauses; a `silenceSecondaryAudioHint` or another app's ducking does not | 8 |
| 157 | A42 (L162) | Headset connect → one `began`, no `ended`; user resumes | Adapted: route change `.newDeviceAvailable` / `.oldDeviceUnavailable` → permanent `began`; `.categoryChange`, `.override` and our own changes ignored | 8 |
| 158 | A43 (L163) | Router releases itself after a permanent loss; view-model never releases on interruption; `acquire` restarts | Adapted: `AudioSessionController` deactivates itself after a permanent cause; after `.began` it waits for `.ended`; `activate()` is how the model restarts | 8, 9 |
| 159 | A44 (L176) | A sink that cannot play keeps nothing, sends no reports | Binds | 8 |
| 160 | A45 (L194) | Seam tap resumes whatever holds | Binds (spec S292–293) | 9 |
| 161 | A46 (L195) | PTT press resumes a held session | Binds (spec S305–307) | 9, 11 |
| 162 | A47 (L202) | Tap while not online and not ended does nothing | Binds (spec S293–294) | 9 |
| 163 | A48 (L204) | A started save outlives the screen | Adapted: the save runs synchronously on the main actor before `onHidden` returns, wrapped in a background task (row 98) | 9 |
| 164 | A49 (L223) | Controls by the seam, newest line at the outer edge, seam band under the inner edges | Binds; contradicts P415 | 10 |
| 165 | A50 (L224) | Speaking-guest: no owner caption | Binds | 4, 10 |
| 166 | A51 (L225) | Idle with lines: idle title only, small, over the newest line | Binds | 10 |
| 167 | A52 (L231) | `Caption.kind`; model gives the speaker; look by kind and speaker | Binds | 4, 9, 10 |
| 168 | A53 (L242) | Spaces inside a wrapped number become no-break for drawing | Binds → `drawnText` in core (Android has it in `:app`) | 4b, 7 |
| 169 | A54 (L255) | Handheld fades 0.8 / 0.5 | Binds | 11 |
| 170 | A55 (L256) | `a11y.fix.confirm` names the confirm button | Binds (key exists) | 11 |
| 171 | A56 (L266) | Handheld: both chips open the owner's sheet | Binds (spec S310–311) | 11 |
| 172 | A57 (L267) | Sheets scroll; field brought into view; keyboard resize | Adapted: SwiftUI keyboard avoidance for the owner half; `ScrollViewReader` + `@FocusState` | 11 |
| 173 | A58 (L268) | `chooseFix` / `keepWord` close the sheet only when sent | Binds | 9, 11 |
| 174 | A59 (L291) | Welcome as frame 01 | Binds | 12 |
| 175 | A60 (L292) | Microphone screen follows the system; helper for "outside" mode | Binds | 12, 13 |
| 176 | A61 (L293) | Microphone screen in two places (route after Welcome; in the conversation's place with controls row) | Binds | 12 |
| 177 | A62 (L294) | System bar icons follow the surface under them | Adapted: status-bar style through a hosting-controller preference (row 110); the home indicator adapts by itself | 10, 12 |
| 178 | Unnumbered (L73) | `targetLang` recomputed on every `partial`/`final` | Binds | 3 |
| 179 | Unnumbered (L207) | An archived line whose translation was cut off is not saved | Binds | 9 |
| 180 | Unnumbered (L234) | Two Recent lines (spec) although frames draw one; owner's list | Binds | 4 |
| 181 | Task notes (task-5) | `n` counts connections that reached open; only ids without `/` get the prefix; `Stop(nil)` when the client sends `pause`; `start()` while hidden connects when shown | Binds | 5 |
| 182 | Task notes (task-9) | Session "held" model (user pause, hidden, interruption, no microphone); `pause` sent again each time the connection comes online while held; frames dropped on a press while held; `chooseFix` trims, blank/over-200 sends nothing and keeps the sheet; `fix`/`keep` only online; `config` carries only changed fields; session not started before first settings value | Binds | 9 |

Android deferred minors about shared behaviour that the iOS code should get right the first time:

| # | Minor (ledger line) | What iOS does from the start |
|---|---|---|
| 183 | L58 unknown enum value inside a known message makes the frame undecodable | Same rule (spec allows it), but decode `error.code` as a `String` (a new code must not hide a fatal error) — Android judgement L54 |
| 184 | L59 fixture decode test asserts non-null only | Assert values of `partial`, `delta`, `translated`, `revised`, `unflagged` |
| 185 | L74–75 no test for `partial` after `final` on the same id, `dropped` of the playing id; `partial` keeps earlier `sourceFlags` | Test both; comment the flag rule |
| 186 | L91 caption while `connecting`; untested cells (translating with no `who`, paused/offline with English guest, ended while online/connecting) | Test every cell (row 109) |
| 187 | L97–98 client tests missing (delay after a drop while hidden, `start()` resetting back-off, late event after a new transport); chunker argument checks | Write them; `precondition(frameBytes > 0)` |
| 188 | L113 parity test does not pin the shape of `tokens.json` | Fail on a new group, a new field or a third mode |
| 189 | L120 no look for a failed translation | Owner's list (row 108) |
| 190 | L134–140 labels optional; small touch targets; fixed heights clip at large type; sheet scrim unlabelled and content behind it still read; search placeholder read twice; talk button gives no action/held state; missing disabled/NavBar goldens | Labels required; ≥ 44 pt targets (HIG); `minHeight` not fixed heights; scrim hidden from VoiceOver and the sheet `.isModal`; talk button with `accessibilityAction` and held value; goldens for disabled buttons and NavBar |
| 191 | L147, L245 a wrapped number breaks at spaces (fixed by A53) or after a hyphen | `drawnText` protects spaces; consider U+2011 for hyphens inside a wrapped number (owner's eye; Android left it) |
| 192 | L167 microphone failure after start has no signal | Treat an engine stop/configuration change as an interruption (row 8) |
| 193 | L178–180 odd trailing byte; a flush can replay a few ms; short audio may not start | Drop an odd byte per id; schedule short buffers immediately (`AVAudioPlayerNode` has no start threshold) |
| 194 | L209 unhandled errors crash; corrupt settings break every launch | `SettingsStore` falls back to defaults when its stored value does not decode; store errors are caught and logged |
| 195 | L210–212 second `pause` sent; 1005 handling; two quick guest changes | One `pause` per hold; a close with no code (1005) is a drop; guest changes serialised |
| 196 | L213 test gaps (fake player `stopAll` emits nothing; late settings; guest change while hidden; `continueSaved` from non-empty) | Fakes behave like the real player; tests for each |
| 197 | L236–239 flag-tap test without positive control; seam tests; route dispose; scroll back to newest when a line arrives | Positive control in every negative tap test; reader who scrolled back: owner's list |
| 198 | L246, L273 screen reader hears the no-break-joined or isolate-wrapped digits | Accessibility labels from `Line.text`, never the drawn text |
| 199 | L270–278, L282 handheld coverage; progress row unnamed; replay icon on handheld exchanges (frame lacks it); typed word lost on layout switch; guest sheet shows as owner's after a switch | Name the progress row; close language sheets on layout switch; keep the typed word in the model; replay icon per spec (owner's list) |

## 9. Added Android tasks

| # | Task | Where in iOS | What later tasks do |
|---|---|---|---|
| 200 | Task 0 (strings, spec rules) | Already on this branch (ec82b3a, ruling I1): 73 keys, spec §3/§5/§7 sentences. Nothing to redo. The only missing shared key is `app.name` (A23; Q7). | — |
| 201 | Task 7b (A38, A53) | **Agree with the controller: Task 4b in `TercumanCore`, after Task 4** (the brief exists). Content: `NumberDisplay.swift` with `DisplayText(text:flags:)`, `displayText(_:flags:)` (A38, `NSRegularExpression` over UTF-16 — Swift `Regex` indexes by `Character`, which would mis-map offsets) and `drawnText(_:flags:)` (A53: spaces inside a wrapped unit → U+00A0; on Android this lives in `:app`, but it is pure and belongs in core here). Tests: all 37 cases of `design/number-display.json` read from the repository (exact `display` and `displayFlags`), plus `drawnText` cases (same length, flags unchanged, NBSP only inside the isolates). Escapes only, never literal marks (row 94). Runs on Linux. | Task 7: `UtteranceText` and `flaggedAttributedString` draw from `drawnText(line.text, line.flags)`; underline and flag hit-test use the moved flags and report the original `n`; snapshot `utterance_numbers` (`+90 532 555 12 34`, `0532 555 12 34`, `5-10` untouched) and the mixed-direction line. `ExchangeBlock` draws both texts through it. Task 10: the `.xxxLarge` long snapshot includes the number line, kept whole on both halves. Task 11: copy, `speak`, the fix word and `fix` offsets come from `Line.text`/`Line.flags`, never the drawn string; test that replay/copy of `0532 555 12 34` carry no U+2066/U+2069/U+00A0. Task 13: saved lines drawn through it; search, copy and replay use the stored text; a query typed with plain spaces finds the number. VoiceOver labels from the stored text. Task 14: device pass — VoiceOver reads the number in order with no extra sound for the marks. |

## 10. Needs a ruling

**Q1. Who pushes, and where, for macOS runs** (rows 1d, 44). Every app task is verified only on GitHub Actions. Options:
(a) controller pushes the real branch after each task, implementers never push; (b) as (a), and implementers may push a scratch
branch `shots/ios` to get record/verify runs while working (Android A37 pattern); (c) implementers push nothing, the controller
relays runs. **Recommend (b)**, as Android, with the results returned on `shots/ios-out` by git (artifact downloads are refused
here, L108) — it is the only way an implementer can see a red run before reporting. Costs macOS minutes per push: bounded by Q2's
workflow design and by asking implementers to batch.

**Q2. macOS runner, Xcode and simulator pin** (rows 1e, 88). Options: (a) `macos-26` (arm64; `macos-latest` points to it)
with Xcode 26.6 (default) and the iOS 26.5 simulator `iPhone 17`; (b) the newer `xcode-27` image (macOS 27, Xcode 27.1 default,
27.2; simulators `iPhone 17`, `iPhone 18 Pro`…); (c) `macos-latest` unpinned. **Recommend (a)** with `xcode-select` to
`/Applications/Xcode_26.6.app` and `-destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5'` written in the workflow: it is the
GA label, and snapshots depend on the exact Xcode/runtime, so the pin must be explicit; move to Xcode 27 deliberately, re-recording
goldens in one commit. That `iPhone 17` is 402×874 pt is believed, not verified here (row 11.4); the snapshot helper should fix the
size itself (Q13), so the simulator model matters only for scale and fonts.

**Q3. How taps and gestures are tested** (rows 7a, 10b, 11). SwiftUI views cannot be tapped by position in a unit test. Options:
(a) a small XCUITest target (`TercumanUITests`) launching the app with a fixture state (launch argument) for the geometry cases only:
rotated guest chip, flag tap on the owner half (and not on the guest half), talk-button hold/drift/release, tap outside a sheet;
all behaviour behind those taps tested on the model; (b) host the view in a `UIHostingController` and use its accessibility
elements (frame on screen + `accessibilityActivate()`) — no new target, but proves only VoiceOver geometry, not touch; (c) a
third-party inspector (ViewInspector) — calls closures, ignores the rotation, adds a dependency; (d) closures only, geometry left to
the device pass. **Recommend (a)** for the four cases, plus (b) where a VoiceOver claim is made (rows 103): UI tests cost about a
minute of simulator time per run but are the only proof of Review Focus 5's "taps in the rotated half land on the right control".

**Q4. Isolation of `SessionClient`** (rows 5d, 25). Options: (a) the plan's `actor` with ordered input (one `AsyncStream` for
transport events, commands and frames); (b) a `@MainActor final class` in core, mirroring A29 (main actor exists on Linux; the model
is `@MainActor` already; no hop for the 25 frames/s except one ordered hop from the audio thread). **Recommend (b)**: one thread for
client, reducer and model, as Android proved; synchronous reads of `state`/`ended` in tests; no cross-actor ordering puzzle.

**Q5. `Strings.get` on a missing key or language** (rows 4b, 93). Options: (a) plan: return the key, `assertionFailure` in debug;
(b) A6: `throws` (every call site `try`, awkward in SwiftUI); (c) (a) extended: assert also when the key has no text in the asked
language (no fallback to another language), `languageName` falls back to the language's own name, and a test walks every key the
app uses. **Recommend (c)**: the A6 intent (missing copy fails a test, never shows the wrong language) without `try` in views; note
that a failed assertion stops the whole test process.

**Q6. Where the search normaliser lives** (row 13b). Options: (a) in the app with SwiftData (plan); (b) a pure
`searchKey(_:)` in `TercumanCore`, tested on Linux (Turkish lower-casing, `ı`→`i`, harakat, tatweel, alef forms), used by Task 13.
**Recommend (b)**, written in Task 13 (no new task): the Linux probe already showed `diacriticInsensitive` folding is not enough, and a
pure function is cheaper to test on Linux than on a runner.

**Q7. Strings that must live in `Info.plist`; who adds `app.name`** (rows 41, 85; A23). Options: (a) type
`NSMicrophoneUsageDescription` and `CFBundleDisplayName` into `project.yml`'s `info.properties` and add a parity test that reads the
built `Info.plist` against `strings.json`; (b) generate them at build time from `strings.json` (a build-phase script writing
`InfoPlist.strings`). And: add `app.name` = «ترجمان» on this branch now (iOS ships first) with the design test 73 → 74, and tell the
Android Task 14 brief it exists. **Recommend (a)** (no script in the build, the test catches drift) and **add `app.name` in iOS
Task 1** — the first build already shows a name on the home screen.

**Q8. `ENGINE_URL` in an xcconfig** (row 43). Options: (a) `ENGINE_URL = wss:/$()/host/v1/session` (documented trick); (b) split into
`ENGINE_HOST` and a fixed path in code; (c) put the address in `project.yml` (public, as Android put it in the workflow) and only
`APP_TOKEN` in `Secrets.xcconfig`. **Recommend (c) for CI and (a) for local overrides**: the address is public (Android task-14 notes
write it in the workflow), and a test parses the `Info.plist` value. Plus a committed `ios/Config/Base.xcconfig` with
`#include? "../Secrets.xcconfig"` so a missing file builds.

**Q9. `APP_TOKEN` in CI.** Same repository secret `APP_TOKEN` as Android (task-14 notes), passed to the app build only, never to the
test jobs. **Recommend** using it from Task 14 on; empty before (A31: "disconnected" caption).

**Q10. Device build and distribution** (row 14). No Mac exists. Options: (a) TestFlight from the runner (needs an App Store Connect
API key + automatic signing, or a distribution certificate and profile as secrets); (b) the owner builds from a Mac later;
(c) ad-hoc IPA with registered device UDID. **Recommend (a), TestFlight internal testing only**, which is not store publishing (spec
S34 excludes listing/publishing) — but this is the owner's call and needs the owner's Apple account; until then Task 14 delivers
everything except the signed build (A20 form).

**Q11. Which scene phase hides the conversation** (rows 9, 49; A2). Options: (a) plan: `scenePhase != .active` (Control Center,
notification banner, app switcher all pause); (b) `.background` only (interruptions reach the audio session anyway). **Recommend
(b)**: `.inactive` happens for a pulled-down Control Center or an incoming-call banner while the conversation is still in front of both
people; a real call arrives as an audio interruption. Lock → background → pause. Owner's eye at the device pass.

**Q12. When "playback started" is reported** (row 8f). Options: (a) at the first buffer's `.dataPlayedBack` (late by one chunk); (b)
when the player node's render time passes the first scheduled sample (a short poll, like Android's `framesPlayed`). **Recommend
(b)**; the echo guard measures from `started`.

**Q13. Snapshot frame** (rows 10, 88). Options: (a) rely on the simulator's screen; (b) the shared helper renders at 402×874 with
safe-area insets 62/34 (spec S426) and scale 3 through `ViewImageConfig`, independent of the simulator model, with
`perceptualPrecision` ≈ 0.98. **Recommend (b)**; swift-snapshot-testing 1.19.7 has no built-in 402×874 config (its devices stop at
iPhone 13), so the helper defines it.

**Q14. Test framework.** Plan says "Swift Testing / XCTest". **Recommend** Swift Testing for core and app unit/snapshot tests
(swift-snapshot-testing 1.19.7 has a `.snapshots` trait), XCTest only for UI tests (Q3).

**Q15. Platform choices to confirm, my recommendation stated** (no options worth a ruling each): `Font.custom` with the named
instances (row 6c); flush in the conversion test (row 8e); open timeout 15 s and a client ping every 20 s in the transport (row 97);
SwiftData ids assigned by the store (row 13a); `Locale` with `numbers=latn` for dates (row 13f).

## 11. Environment

Verified here (2026-12-16):
1. Ubuntu 24.04.5 LTS x86_64. Swift `6.4.4-RELEASE` at `/opt/swift/usr/bin/swift` (not on `PATH`). A package of the plan's
   shape (`swift-tools-version: 6.0`, platforms `.iOS(.v17)`, `.macOS(.v14)`, Swift Testing, `#filePath` five levels up)
   builds and `swift test` passes in ~6 s cold; output line `✔ Test run with 1 test in 0 suites passed after …`.
2. Foundation on Linux (probe): `JSONEncoder` key order is not stable (hash order) — use `.sortedKeys` or hand-built JSON;
   synthesized `Encodable` omits `nil`; `JSONSerialization` returns NSNumber that casts `1`↔`true`; `JSONDecoder` keeps Bool and
   numbers apart; `NSRegularExpression` works with UTF-16 `NSRange`; Turkish lower-casing works (`KİRALIK`→`kiralık`,
   `Is`→`ıs`); `folding(options: .diacriticInsensitive)` leaves Arabic harakat and `إ` as they are; `URL.appending(path:)` exists.
3. Network: github.com, raw.githubusercontent.com, download.swift.org answer (the Swift 6.4.4 Ubuntu 24.04 tarball URL returns
   200). Release assets redirect to `release-assets.githubusercontent.com` (reachable for the XcodeGen zip HEAD).
4. Runner labels (actions/runner-images `README.md`, main, read today): `macos-26` / `macos-latest` / `macos-26-xlarge` = macOS 26
   arm64; `macos-26-intel` / `macos-26-large` / `macos-latest-large` = macOS 26 x64; `macos-15` (arm64; deprecation starts
   2027-08-02), `macos-15-intel`; `xcode-27` / `xcode-27-xlarge` = macOS 27 with Xcode 27. macOS 14 is retired.
5. `macos-26-arm64` image 20261207.0551.1 (macOS 26.7.3): Xcode 26.6 (default, 17F113), 26.5, 26.4.1, 26.3, 26.2, 26.1.1,
   26.0.1. iOS simulators: 26.2 (iPhone 16e, 17, 17 Pro, 17 Pro Max, Air), 26.4 and 26.5 (iPhone 17, 17 Pro, 17 Pro Max, 17e,
   Air). No XcodeGen on the image (not listed); Homebrew present.
6. `xcode-27` image 20261123.0387.2 (macOS 27.0.1): Xcode 27.1 (default), 27.2, 27.0; iOS 27.0/27.2 simulators iPhone 17, 17e,
   18 Pro, 18 Pro Max, Air (and an "iPhone Duo" runtime).
7. XcodeGen newest tag `2.49.1` (git ls-remote; commit 2026-12-10), Swift package for macOS 14+; release asset `xcodegen.zip`
   exists for 2.49.1. Missing `configFiles` fail validation unless `missingConfigFiles` is disabled (source read).
8. swift-snapshot-testing newest tag `1.19.7` (2026-10-21): `swift-tools-version:6.0`, iOS 13+; depends on swift-custom-dump
   (≥ 1.3.3) and swift-syntax (509..<605, used only by `InlineSnapshotTesting`, but resolved and fetched anyway — cache it);
   record mode from `SNAPSHOT_TESTING_RECORD` (`all|missing|failed|never`, default `missing`); Swift Testing trait `.snapshots`;
   built-in device configs end at iPhone 13 (no 402×874).
9. Readex Pro (row 79): sha256 `268bba7e…`, PostScript `ReadexPro-Regular`, named instances incl. `-Medium`, `-SemiBold`.
10. ImageMagick `convert` is installed here (for rasterising `app-icon.svg`; SVG quality unverified).

Could not verify (believed, marked so in the rows):
11. That the `iPhone 17` (and `17 Pro`) simulator is 402×874 pt (Apple pages are not reachable; device sizes are not in the runner
    readme). `iPhone Air` is believed 420×912, `17e` 390×844.
12. The Swift version inside Xcode 26.6 (the readme does not list it). The core must not use language features newer than its
    tools version; the macOS app build compiles the core too, so a mismatch shows there.
13. `URLSessionWebSocketTask`: automatic pong to server pings; the HTTP status of a refused upgrade via `task.response`;
    delivery of private close codes 4400–4429 through `didCloseWith`; `Authorization` header honoured on the upgrade request
    (Apple lists it among headers URLSession may manage). All four need tests against a local server (Task 9).
14. Xcode's SVG rendering of `stroke="currentColor"` in the asset catalogue; `UIFont(name: "ReadexPro-SemiBold")` resolving a
    named instance of a registered variable font; `TEST_RUNNER_` environment forwarding to the test process; `.dataPlayedBack`
    timing; `AVAudioConverter` exact output length; `allowBluetooth` being deprecated in the iOS 26 SDK in favour of
    `allowBluetoothHFP` (believed; a warning only).
15. GitHub's macOS minute multiplier for private repositories (believed 10× Linux for the standard arm64 runner; larger runners
    cost more). The owner's decision on paying for them is pending (iOS ledger).

**How `.github/workflows/ios.yml` should be laid out to spend few macOS minutes** (recommendation):

```yaml
name: ios
on:
  push:
    paths: ["ios/**", "protocol/**", "design/**", ".github/workflows/ios.yml"]
permissions: { contents: read }
concurrency: { group: ios-${{ github.ref }}, cancel-in-progress: true }
jobs:
  core:                      # Linux, every push that matches; ~1–2 min
    if: github.ref != 'refs/heads/shots/ios'
    runs-on: ubuntu-24.04
    timeout-minutes: 15
    steps: checkout@v7; download + cache the pinned Swift tarball (download.swift.org, same version as here);
           cache ios/TercumanCore/.build keyed on Package.swift; swift test --package-path ios/TercumanCore
  app-changed:               # Linux, seconds: git diff --name-only ${{ github.event.before }}..${{ github.sha }}
                             # (all files when `before` is all zeros); output true if ios/App/**, ios/AppTests/**,
                             # ios/UITests/**, ios/project.yml, ios/Config/**, ios/TercumanCore/Sources/**, design/** or
                             # this workflow changed; protocol/** or core tests alone do not need a Mac
  app:                       # macOS only when needed, after core is green
    needs: [core, app-changed]
    if: needs.app-changed.outputs.run == 'true'
    runs-on: macos-26
    timeout-minutes: 30
    env: { SNAPSHOT_TESTING_RECORD: never, TEST_RUNNER_SNAPSHOT_TESTING_RECORD: never }
    steps: checkout@v7; sudo xcode-select -s /Applications/Xcode_26.6.app;
           fetch the pinned xcodegen.zip from the GitHub release (cache it; no `brew install`, which updates Homebrew first);
           xcrun simctl boot "iPhone 17" in the background while building;
           cache the SwiftPM checkout dir (-clonedSourcePackagesDirPath) keyed on project.yml (exact package versions pinned there);
           xcodegen generate; xcodebuild build-for-testing once, then test-without-building with
           -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' -parallel-testing-enabled NO -resultBundlePath;
           on failure: push the failing snapshot diffs and an xcresult summary (xcrun xcresulttool) to shots/ios-out
           (needs a job-scoped contents: write; checkout with persist-credentials: false — Android minor L129)
  record:                    # only on the scratch branch: implementers record and look at goldens
    if: github.ref == 'refs/heads/shots/ios'
    runs-on: macos-26
    timeout-minutes: 30
    permissions: { contents: write }
    steps: as `app`, but SNAPSHOT_TESTING_RECORD=all, tests allowed to fail (`|| true`), then copy
           ios/AppTests/__Snapshots__/ + the test summary + tail of the log into an orphan commit pushed to shots/ios-out
  # later (Task 14): a signed archive job only on workflow_dispatch or a tag, never on every push
```

Economies in that layout: core tests never use a Mac; the Mac job runs only when app-side files changed and only after the Linux job is
green; `concurrency` cancels superseded runs; one build feeds all tests; caches for XcodeGen and SwiftPM (swift-syntax is the big
fetch); simulator booted in parallel; a red Linux job costs no Mac minute; implementers push `shots/ios` only when they need a Mac
result, batching tasks' snapshot work; signed builds are manual.

## 12. Facts for dispatch

1. Repository root `/home/user/turcuman-ios` (worktree of `/home/user/turcuman`), branch `claude/tercuman-03-ios`, HEAD
   `ec82b3a`. No `ios/` yet. No root `package.json`. Root `.gitignore` = `node_modules dist .env* !.env.example *.pcm *.wav`:
   create `ios/.gitignore` before the first `git add`. Never `git add -A` from the root; `git commit -am` does not add new files.
   Never `git stash` (shared between worktrees).
2. Swift: `/opt/swift/usr/bin/swift` 6.4.4 (export `PATH=/opt/swift/usr/bin:$PATH` per command). `swift test --package-path
   ios/TercumanCore`. No Xcode, no simulator, no Mac here: app code is compiled and tested only on GitHub Actions.
3. Tokens `design/tokens.json`: top keys `color`, `space`, `radius`, `type`. `color` 20 keys with `/` and `-`
   (`surface/base`, `text/on-inverse`, `me/solid`, `flag/soft`, …), each `{"porcelain":"#RRGGBB","ink":"#RRGGBB"}` upper-case.
   `space` `[2,4,8,12,16,20,24,32,40,48]`. `radius` `{"8":8,"12":12,"16":16,"20":20,"28":28,"full":999}`. `type` keys
   `Display/Hero, Display/Live, Title/L, Title/M, Body/L, Body/M, Body/M Strong, Label/L, Label/M, Caption`, each
   `{weight,size,line}`, weights 400/500/600.
4. Strings `design/strings.json`: 73 flat keys, `key → {lang: text}`. ar/tr/en: `status.listening`, `status.translating`,
   `status.reading`, `status.paused`, `status.offline`, `status.ended`, `status.limit`, `idle.title`, `idle.body`, `ptt.hold`,
   `ptt.release`, `languages.more`, `a11y.replay`. tr+en: `languages.guest.title`. ar+tr: `languages.name.tr`; ar+en:
   `languages.name.en`; ar only: everything else (57 keys, including `languages.name.ar`, `a11y.speaker.me/guest`, `a11y.fix`,
   `a11y.fix.confirm`, `mic.openSettings`, `settings.deleteAll.*`, `languages.mine.guestHeading`). `{guestLanguage}` only in
   `idle.body.ar`, filled with the guest language's Arabic name (`التركية`, `الإنجليزية`). No `app.name` yet (Q7).
   `design/test/design.test.ts` pins 73 keys; run `pnpm --filter design test` from the root after any change (pnpm installed in
   this worktree; 6/6 today).
5. Number display `design/number-display.json`: `open` U+2066, `close` U+2069, `pattern`, 37 `cases`
   (`name, text, flags, display, displayFlags`); offsets UTF-16. Write the marks as `\u{2066}`/`\u{2069}` escapes, never literally.
6. Icons `design/icons/<name>.svg`, 25, 24×24, `stroke="currentColor"`, width 1.75, round caps/joins, `fill="none"`, paths only;
   names: check, chevron-down, chevron-left, chevron-right, close, copy, edit, history, layout-facing, layout-handheld, lock, mic,
   more, pause, play, plus, press, replay, search, settings, share, speaker-off, speaker, trash, wifi-off. Brand:
   `design/brand/app-icon.svg`, `symbol.svg`, `wordmark-ar.svg`, `wordmark-latin.svg`.
7. References `design/reference/ios/01.png`–`13.png` (10 handheld is drawn Porcelain; the app is Ink, A7),
   `design/reference/android/A1–A3.png`. Figma file key `DW6QHLGLveHhkE9dSR0JeE`, node ids in spec §8.
8. Font: from `https://raw.githubusercontent.com/google/fonts/main/ofl/readexpro/ReadexPro%5BHEXP%2Cwght%5D.ttf` and `OFL.txt`
   in the same folder; sha256 `268bba7e1e8f3b14d798b3fb0e40ebaa3fc39308c9ac0020e2faf6df181cc30e`; PostScript
   `ReadexPro-Regular`; instances `ReadexPro-Medium`, `ReadexPro-SemiBold`; axes wght 160–700 (400), HEXP 0–100 (0).
9. Fixtures `protocol/fixtures/<name>.jsonl` + `.expected.json`; names `rent-dialogue fix-a-word keep-a-word ptt pause-resume
   echo-and-noise failures`. Line `{"dir":"c2s"|"s2c","msg":{…}}` or `{"dir":"s2c","binary":<n>}`. Expected: sorted keys, top
   `connection, phase, playing, utterances, who`, explicit `null`s, utterance keys `failed, final, id, options, source,
   sourceFlags, sourceLang, target, targetFlags, targetLang, translated, who`, `options` `{}` or string keys. No fixture holds
   `timing`, `config`, `playback`, `speak`, `bye`.
10. Wire (`engine/src/protocol.ts`): `hello` `v:1, mine, guest, mode auto|ptt, speak, voice calm|clear, rate 0.85|1|1.15`,
    `mine != guest`; `config` fields optional — omit, **never `null`**; `ptt who, down`; `playback id, state started|ended`;
    `fix id, flag, replacement` 1–200 chars; `keep id, flag`; `speak id ^r[\w-]{1,32}$, text 1–2000, lang`; `bye`. Server:
    `ready v, session, maxSeconds`; `state phase, who?`; `options.options` exactly 2; `audio.start sampleRate 24000`;
    `error code, message, id?, fatal` (codes: unauthorized, unsupported_pair, bad_message, limit_reached, stt_unavailable,
    translation_failed, translation_declined, tts_failed, internal); `timing id, endpointMs, finalMs, firstTextMs, firstAudioMs?`.
    Audio up: s16le mono 16 kHz, 1280-byte frames (server accepts even lengths ≤ 6400); down: s16le mono 24 kHz between
    `audio.start` and `audio.end`.
11. Server (`engine/src/server.ts`, `config.ts`): `wss://<host>/v1/session`; headers `Authorization: Bearer <token>`,
    `X-Install-Id: <uuid v4>` (case-insensitive, lower-cased). Before the upgrade: 503 shutting down or `MAX_SESSIONS` (5 in
    production), 429 over 30 upgrades/address/60 s or limiter busy, 400 bad URL/install id, 404 wrong path, 426 plain GET.
    After: 4401 bad token and 4429 day used up, each after a fatal `error`; 4400 no `hello` within 5 s or bad first frame;
    4409 replaced by a newer connection of the same install; 4408 session over (1800 s, or 120 s without audio while not
    paused; no `error`); 1009 text > 8192 B or binary > 6400 B; 1011 internal/STT unavailable (after a fatal error) or send
    buffer > 1 MiB (no error); 1001 server shutdown; 1000 after `bye`. Pings every 15 s; a missed pong terminates. `speak` while
    paused or with 3 replays waiting → non-fatal `bad_message`. Daily 120 min per install; paused time not counted. Deployed
    engine `wss://tercuman.emdatra.org/v1/session` (public address, Android task-14 notes); the token is the repository secret
    `APP_TOKEN`.
12. Client connection rules (spec §5 Connection, A3): retry delays 0.5, 1, 2, 4, 8, 8 … s × jitter 0.8–1.2; reset only after
    10 s online; 4408 → reconnect at once; ended (no retry) after 4400, 4401, 4409, 4429, 1002, 1003, 1007, 1008, 1009, 1010,
    HTTP 400, 401, 403, 404, 426; everything else a drop; close code/status decides over a fatal `error`; abandoned socket's
    events ignored; archive on every end (`<n>/<id>` for ids without `/`; non-final removed; flags/options cleared).
13. CI conventions (`.github/workflows/engine.yml`, Android `android.yml`): `on: push` only, `paths` including the workflow file;
    `permissions: contents: read` (job-scoped `contents: write` only for the scratch-branch job); `concurrency:
    <name>-${{ github.ref }}`, cancel-in-progress; `timeout-minutes` per job; `actions/checkout@v7` (with
    `persist-credentials: false` where a later step pushes with its own token); results from scratch runs come back as an orphan
    commit on `<scratch>-out` (artifact downloads are refused here). Run `actionlint` if available (Android used
    `/usr/local/bin/actionlint`; not checked in this worktree).
14. macOS: `macos-26` (arm64) → Xcode 26.6 default at `/Applications/Xcode_26.6.app`; iOS 26.5 simulator `iPhone 17`. XcodeGen
    2.49.1 (`xcodegen.zip` release asset). swift-snapshot-testing 1.19.7 (pin exact), record mode by `SNAPSHOT_TESTING_RECORD`.
15. Rulings that change most briefs: A2 (pause, not close), A3 (failure table), A5 (protocols for fakes), A10 (ended), A16
    (replay limits), A25/A27 (saving and conversation boundaries in Task 9), A38/A53 (Task 4b), A49 (layout), A52 (caption
    kind), A59–A62 (onboarding look, modes, status bar). Owner's open list from Android to keep in view: A7 handheld colour,
    A50, A51, two-Recent vs one-Recent (L234), failed-translation look (L120), handheld replay icons (L272).
