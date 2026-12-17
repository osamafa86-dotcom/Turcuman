# Final whole-branch review — Tercüman Android (`d33ed63..29758b3`)

Reviewer's pass: read-only. `git status` was clean before and after. `:core:test` was run here: 132 tests, 0 failures.
The `:app` tests were not run (CI result taken as given: 345 tests, 38 goldens, release job green).

## What I read

- **In full (from the worktree at the head, not the diff file):** all of `android/core/src/main` (12 files);
  in `android/app/src/main`: `AppContainer`, `TercumanApp`, `MainActivity`, `ConversationViewModel`,
  `ConversationScreen`, `Half`, `HandheldLayout`, `MicCapture`, `AudioRouter`, `PcmPlayer`, `ReplayController`,
  `OkHttpTransport`, `HistoryDb`, `HistoryRepository`, `HistoryStore`, `SettingsStore`, `HistoryViewModel`, `AppNav`,
  the manifest and the backup rules; all Gradle files, the version catalog, `.gitignore`, `android.yml`,
  `ci/prepare-release.sh`, `ci/check-release.py`, `android/README.md`, `docs/reports/android-device-pass.md`,
  spec sections 1–8, the plan's header, the ledger extract.
- **Most of:** `SavedConversationScreen`, `SettingsScreen`, `HistoryScreen` (everything but imports and the small
  row helpers), `MicPermissionScreen` (the behaviour, not the drawing).
- **Sampled:** `FixWordSheet`, `HalfSheet`, `LanguageSheets`, `WelcomeScreen`, `ui/components` (`TalkButton`,
  `drawnText`), `ui/theme`. Tests: the test lists of `SessionClientTest`, `ConversationViewModelTest`,
  `OnboardingTest`, `MicCaptureTest` and the data tests (names, not bodies). `ci/prepare-release-tests.sh` and the
  golden images were not opened.
- **iPhone side, for comparison:** `ConversationController.swift` (lines 150–470), `SessionClient.swift`,
  `NumberDisplay.swift`, and searches in `URLSessionTransport`, `AudioEngine`, `HalfView`, `WireProtocol`,
  `ReplayController`, `AppContainer`.

## Strengths

- **One owner for the session and the audio, and it holds.** `SessionSlot` (`AppContainer.kt:44-74`) is the single
  arbiter between the conversation and a saved conversation's replay: `take` stops the previous holder and runs its
  `onLost` before it returns, so the taker always finds the player empty and the route free. I traced every hand-over
  (conversation → replay, replay → conversation, replay A → replay B, `saved.continue` with two view-models alive at
  once, idle close, shut-down order after back) and found no path where two owners hold the route, the microphone or
  the player, and none with a double release.
- **The hold state machine** (`ConversationViewModel.reconcile`, 550-576) is one function that brings microphone,
  player, route and the engine's pause in line with the reasons for holding. Reconnect while user-paused re-sends
  `pause` (415); a tap while reconnecting does nothing (242); an ended connection releases everything.
- **`SessionClient` matches the reviewed Swift client rule for rule** (end/drop classification, back-off, archive ids,
  abandoned-transport events, `pause` silencing the player). `statusCaption`, the save filter, `drawnText`, the ping
  interval (20 s) and the keep-awake rule are the same on both platforms.
- **Privacy.** No conversation text reaches a log: the three `Log` calls are debug-only and carry numbers or a count
  (`AppContainer.kt:103,138,165`). Backups and device transfer are off for every domain. The token and address are in
  no tracked file; `prepare-release.sh` never prints the token, turns tracing off first, writes with `umask 077`,
  and its temporary file is git-ignored.
- **A save cannot be lost to the screen going away** (A48: `saveScope`, a mutex, the deleted check inside the lock).
- **Honest documentation.** The README and the device-pass document say plainly that the release APK has never been
  started and list what only a phone proves; I found no claim in either that the code contradicts.
- **Tests exercise behaviour, not mocks**: real Room in the store tests, MockWebServer for the transport, the shared
  protocol fixtures for the reducer. The five Review Focus cases each have named tests (focus 1: `OnboardingTest`
  306–383; 2: `SessionClientTest` 213–260, 437–462; 3: `ConversationViewModelTest` 312–366, 594–629 and
  `AudioRouterTest`; 4: 186–213, 428, 870; 5: goldens and the font-scale tests).

## Issues

### Critical (Must Fix)

None.

### Important (Should Fix)

**I1. After the process is killed (or the activity is destroyed in the background), the app re-opens an old saved
conversation on the conversation screen and appends to it.**
`ui/nav/AppNav.kt:153-161` and `205-207`.
- What happens: `saved.continue` leaves the back stack as one entry, `conversation?saved=<id>`. The guard against
  continuing twice (`SavedContinuation`) is a view-model, so it does not survive process death; the route argument
  does (Navigation saves it). When Android later re-creates the task — from recents or from the launcher, hours or
  days later — a new view-model sees `saved = id`, calls `continueSaved(id)` again, and the whole saved conversation
  is back on screen, with new lines saved into it.
- Why it matters: spec §5 says "The screen starts empty when the app starts" and clears the screen after 30 minutes
  hidden so that "a new guest must not read the last guest's conversation". With the process alive the 30-minute rule
  clears the screen; with the process killed (the more common case after a long gap) the old conversation is shown
  to whoever sits opposite. The iPhone app starts empty. Task 12's review called the re-run "correct"; that was
  before this interplay with A27 could be seen.
- A conversation that was not continued from history is not affected (it restores empty).
- Fix: make the "already continued" mark survive with the entry (`rememberSaveable` in the entry's composable, or a
  `SavedStateHandle` in `SavedContinuation`). Add a test that re-creates the route from saved state with a fresh
  view-model store and expects no `continueSaved`.

**I2. A settings file that cannot be read or written crashes the app; a corrupt one crashes every launch.**
`data/SettingsStore.kt:53-56` (read), `58-70` (write); `AppContainer.kt:82-84` (no corruption handler). Callers with
no handler: `ConversationViewModel.kt:178, 307, 311, 339`; `AppNav.kt:112-114, 134-135`;
`SettingsScreen.kt:84, 89`; `ReplayController.kt:155-156`. Also `ConversationViewModel.continueSaved` (333-341):
a history read that throws is not caught there, while the iPhone's uses `try?`.
- Why it matters: this is ledger line 209 (with 218, 309 and the last part of 354), left for this review. A corrupt
  preferences file makes DataStore throw at every read, so the app dies at start until the user clears its data —
  which also deletes every saved conversation. A full disk makes any settings switch, the layout button or the guest
  language crash the app. The user this app is for cannot diagnose either.
- Fix, in one place: `corruptionHandler = ReplaceFileCorruptionHandler { emptyPreferences() }` in `AppContainer`;
  in `DataStoreSettingsStore`, `store.data.catch { if (it is IOException) emit(emptyPreferences()) else throw it }`
  and an `IOException` caught in `update` (the setting stays as it was). Wrap the two history reads of
  `continueSaved` as `isDeleted` already does. Tests: a store whose read throws, a store whose write throws.

**I3. A microphone that dies after it started gives no signal; the screen shows "listening" for good.**
`audio/MicCapture.kt:95-108` (the capture thread returns on a negative `read`, line 100; a `read` of 0 loops with no
pause, line 101).
- What happens: the session stays `running`, no audio flows, the engine closes it after 120 s without audio (4408),
  the client reconnects at once, and this repeats every two minutes; each round archives the lines (their flags can
  no longer be fixed). Nothing tells the user.
- Why it matters: ledger lines 164/167/182. The iPhone app reports this case (`Mic.onStopped` →
  `ConversationController.onMicStopped`: the session is held with "no microphone" and the seam shows Paused until a
  tap), so the two apps differ where spec §1 asks them to behave alike. It is rare, but silent, and the fix is small.
- Fix: give `Mic.start` an `onStopped` callback, posted to the caller's thread when the capture thread ends by
  itself (a negative read, or a run of zero-length reads); the view-model sets `noMicrophone` and calls `reconcile()`
  as `failToListen` does. One fake-driven test in `ConversationViewModelTest`, one in `MicCaptureTest`.

### Minor (Nice to Have)

- **M1. The pressed look of a talk button is the screen's state, the accepted press is the view-model's, and they can
  disagree.** `ConversationScreen.kt:94-105` sets `held` before `talk()` decides; `ConversationViewModel.talk`
  (256-272) ignores the press when not online or when audio focus is refused, and forgets it on a drop (418). The
  button then shows "release to translate" while nothing is recorded; after a reconnect with the finger still down
  the rest of the sentence is lost. Fix: publish `pressed` in `ConversationUi` and draw from it.
- **M2. Saving switched off and on again within one conversation writes the lines spoken while it was off.**
  `ConversationViewModel.save` (600-619) always writes everything on screen. Someone who turned saving off to say
  something unkept would not expect it in the history later. Same on the iPhone (`ConversationController.swift:585-590`):
  decide once for both.
- **M3. A replay whose speech fails shows nothing.** `ReplayController` clears `asked` only at `Started` or at the
  60 s idle close, so after `tts_failed` (or the engine's "three replays waiting" refusal) the saved line's button
  stays lit for up to a minute. The iPhone's controller is the same; decide once for both.
- **M4. Work on the main thread that grows with the conversation.** `HistoryRepository.save` (`:31-43`) computes
  `searchKey` for every exchange on the caller's thread (main) at every newly translated utterance, and each save
  deletes and re-inserts every exchange; `SavedConversationScreen.kt:185` rebuilds the copy text and the title's date
  formatter at every recomposition. Small today (a few milliseconds at some hundreds of lines); a continued
  conversation has no upper bound. `withContext(Dispatchers.Default)` around the key computation and `remember`
  around the two texts would do.
- **M5. `Ended` depends on `playbackHeadPosition` reaching exactly the frames written** (`PcmPlayer.kt:211`). If a
  phone's position stalls a few frames short, `playback ended` is never sent and the engine stays in `speaking`.
  Device-pass item 5 checks it; a guard (complete, and no progress for about 500 ms → ended) would make it safe
  without the check.
- **M6. `check-release.py` restores names with the mapping, so it proves the Room classes exist, not that they kept
  their names.** Room finds `HistoryDb_Impl` by name. Room's own consumer rule keeps it today; one more check
  (`HistoryDb_Impl` maps to itself in `mapping.txt`) would make the proof match its description.
- **M7. A hand-written `APP_TOKEN` with a non-ASCII or control character throws in `Request.Builder.header`**
  (`OkHttpTransport.kt:80`) on the main thread at the first connect. The release script cannot produce one; a
  developer's `local.properties` can. Catch `IllegalArgumentException` in `open` and report it as the no-address case.
- **M8. `ws://` is accepted by `engineUrl` but cleartext is off by default**, so a debug build pointed at a local
  `ws://` engine shows "No connection. Trying again…" for ever. Say so in the README (or report it as ended).
- **M9. Copy gives no feedback on Android 12 and older** (`SavedConversationScreen.kt:305-308`); Android 13+ shows
  its own. Needs one string, so it belongs on the owner's list.
- **M10. Share and copy of a very long conversation** (several hundred kilobytes of text) can exceed the binder
  limit and throw (`SavedConversationScreen.kt:305-316`). Far from today's sizes; a `try/catch` around both is enough.
- **M11. A translation that arrives in the same main-loop turn as a drop is not saved until the next save trigger**
  (`newlyTranslated` skips archived ids, `ConversationViewModel.kt:697-700`). In practice each transport event is its
  own turn, and hiding the screen saves anyway; noted because the state flow conflates.

### On the rulings (A1–A73)

I found none wrong against the spec or harmful as built. Three notes:
- A2/A27 are right, and I1 above is where the navigation layer (Task 12) does not yet honour them.
- A42/A43 (a headset connecting pauses with no automatic resume; the router lets go after a permanent loss) are
  sound in code; their risk is device behaviour (device-pass items 13, 14, 16).
- A36's optional mirror of Maven Central is not in `settings.gradle.kts` at the head; nothing to remove.

## Triage of the deferred minors

**Fix before merge**
- 164, 167, 182 (no failure signal from a started microphone; a zero-length read spins) — **I3**; the iPhone reports it.
- 209, 218, 309, and the "settings write or read that throws" part of 354 (unhandled exceptions; no corruption
  handler) — **I2**; a crash loop that costs the user their history.
- 385 (device-pass document, Task 9 item 4 looser than check 4) — one sentence, and the owner works from this
  document; fix it in the same wave.

**May stay**
- 50 — closed by A72 (CI uploads nothing; the pipeline supplies the values).
- 337, third part (no in-memory fallback when the database cannot be opened) — translation still works; after I2
  every store call that can throw is caught; SQLite replaces a corrupt file by itself.
- 180 (start threshold) — speech shorter than 200 ms is not a real utterance; device-pass item 17 stays. (An
  optional `setStartThresholdInFrames` on API 31+ is one line.)
- 177/178, 179, 183, 187 — guards for cases the engine or the platform does not produce; device-pass items 9, 15, 19.
- 188 (writer thread's clean exit not pinned) — the code is right; a test gap.
- 58 (unknown enum value drops the frame) and 91 (caption while `connecting`) — the iPhone app does the same; change
  both together or neither.
- 120 (nothing shows a failed translation), 133 (seam bars at 20 dp), 239 (jump to the newest line), 272 (replay icon
  on every handheld exchange), 310 (`mic.body` wraps in two lines) — owner's list; no spec text to build from.
- 147 — settled by A53. 245 (a hyphenated date can break after a hyphen) — same on the iPhone (`drawnText` protects
  spaces only on both); fix both together.
- 134–139, 143, 246, 247, 271, 273 (accessibility: optional descriptions, 40 dp targets, fixed heights above scale
  1.6, the scrim, the search placeholder read twice, talk button actions) — the design fixes the sizes and Review
  Focus 5 asks for scale 1.3; device check 8 (TalkBack) decides which of these to raise.
- 212, 274, 278, 282 (two quick language changes; typed word lost on a layout switch; one frame of a held button;
  a guest sheet shown as the owner's after a switch) — rare, self-correcting, nothing lost that was sent.
- 354, first parts (the list stops following the store after a failed read; the swiped row snaps back) — needs a
  failing database to see; the next search or visit reads again.
- 210, 211, 216 (a second `pause`; close without a code reported as a failure; a stray `onOpen`) — harmless, same
  outcome for the user.
- 48, 49 (an empty key in `local.properties` shadows the environment; Java 17 typed twice) — build hygiene;
  `check-release.py` catches a build that got the wrong values.
- 214, 337 first parts (DataStore's one-instance check in tests; real-time polling in `DeletedConversationTest`; the
  two clocks of the replay age) — act if a test flakes.
- Test gaps: 59, 74, 97, 113, 140, 181, 213, 217, 236, 237, 238, 258/277, 270, 354 (dialogs follow the mode), 376.
- Hygiene and wording: 38, 57, 75, 90, 98, 114, 152, 184, 189, 235, 275, 276, 284, 307, 308, 315, 361.

## For the device pass (not named there today)

1. **Loudness.** The translation plays on the voice-call stream through the loudspeaker: is it loud enough across a
   table, do the volume keys change it while the conversation is open, and what happens with the phone on silent.
2. **After I1 is fixed:** continue a saved conversation, press Home, kill the process (`adb shell am kill`, or
   "Don't keep activities"), open the app: the screen is empty and the earlier lines are in the history.
3. **A network that fades without closing** (a lift, a tunnel — not airplane mode): how long until the offline
   caption appears. By design up to about 40 s (20 s pings). Say whether that is acceptable.
4. **Another app playing music when the conversation opens:** it pauses; after leaving the conversation it can play
   again, at normal media volume.
5. **Item 17, made concrete:** a one-word reply as the very first utterance after opening the app, and again as the
   first after a pause and resume.
6. **The Play (R8) build specifically:** a conversation is saved, listed, searched and replayed, and a settings
   change survives a restart — Room and DataStore both work after shrinking.
7. **Copy on Android 12 or older:** nothing confirms it (M9); say whether that matters.
8. **A conversation left open for more than 30 minutes:** the engine ends the session and the app reconnects at
   once; lines stay, flags on older lines can no longer be tapped. Say whether anything is visible.

## Declined to judge

- An unattended open conversation keeps the screen awake, keeps streaming, and can use up the day's 120 minutes —
  spec §5 ("the screen stays awake", reconnect at once after 4408); the same on the iPhone; a product decision.
- Large screens: with target SDK 36 or newer Android ignores the portrait lock on screens 600 dp or wider (tablets,
  unfolded foldables) — the plan says phones only and the spec excludes tablet layouts.
- The shared app token readable from the APK, and no certificate pinning — accepted by A9 for v1.
- The four native voices (spec §1 item 10 as amended) — stage 2 of the voices plan, stated as not required yet.
- No visible sign of a failed translation (`Line.failed` is unused on both platforms) — the spec and Figma define
  no look and no copy; already on the owner's list.
- An unknown enum value inside a known server message drops the frame — spec §3 promises tolerance for unknown
  types and fields only; identical on the iPhone.
- Whether a headset connecting should pause with no automatic resume — ruled (A42) and named by plan Review Focus 3.
- Welcome drawn half Porcelain against "always Ink" — ruled (A59), on the owner's list.
- Turkish and English copy marked † — native review, not code.
- Engine behaviour seen from the client (whether a replay is spoken with `speak` off, the three-replay cap) — the
  engine is not under review.
- Pixel fidelity to Figma — the goldens are compared byte for byte in CI; I did not open them.
- The `record` job with `contents: write` and the scratch branches `shots/android`, `shots/android-out` — the ledger
  already owes their deletion after the merge.

## Recommendations

1. One fix wave for I1, I2, I3 and ledger line 385; each is a few lines with one or two tests, and one CI run covers
   them. M1 fits the same wave if the owner wants it.
2. Carry M2, M3, 58, 91 and 245 to a short list of "decide once for both apps", since the iPhone app shares them.
3. Add the eight device checks above to `docs/reports/android-device-pass.md`.

## Assessment

**Ready to merge?** With fixes.

**Reasoning:** The architecture is sound — one arbiter for the session and audio, a single reconcile function, a
client that matches the iPhone's rule for rule, clean privacy and an honest release path — and I found nothing
Critical. Three Important items should go in first: a saved conversation reappearing after process death (against
spec §5's empty start and the 30-minute rule), a settings store whose failure crashes or crash-loops the app, and a
dead microphone that the iPhone app reports and this one does not.
