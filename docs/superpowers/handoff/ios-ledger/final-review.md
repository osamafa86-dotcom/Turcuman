# Final whole-branch review — Tercüman iOS (`bad8186..90e00ea`)

Reviewer's scope note. Read in full, at the head commit in the worktree (same content as the diff file): the plan;
the spec (whole file); the ledger extract; `task-14-notes.md`; all 22 files of `ios/TercumanCore/Sources`; all 41
Swift files of `ios/App`; `Info.plist`, `PrivacyInfo.xcprivacy`, `project.yml`, the xcconfig files, `.gitignore`;
`.github/workflows/ios.yml`; `ios/ci/prepare-release.sh`; `ios/README.md`; the branch's diff of the spec. Sampled:
the tests (the test lists of 14 files, the first 232 lines of `NavigationWiringTests`, the head of
`ConversationUITests` and `HostedAccessibility`, parts of `ReplayControllerTests`); `prepare-release-tests.sh`
(head read, and run here: 77 cases pass); `design/strings.json` by script (every key the app asks for exists in the
language it is asked in); `progress.md` by search; two places of the engine (`session.ts` idle rule, `limits.ts`)
to check two seams. Not read: snapshot images, `design/number-display.json`, most test bodies. Run: one probe test
in a scratch copy of the core, outside this checkout, to confirm Important 1. Mac results are taken from the ledger.

## Strengths

- **The core/app split (I27) paid off.** Every decision is in a Foundation-only package with 427 Linux tests; the
  adapters only carry out answers: `AudioEngine` asks `AudioEngineRules` and `PlaybackLedger`,
  `AudioSessionController` asks `RouteRules`, `ConversationModel` and `NavigationModel` mirror and forward. I found
  no rule hiding in an adapter.
- **One thread, synchronous, virtual time.** `SessionClient`, `ConversationController`, `ReplayController` and
  `PCMPlayer` share one `handling { }` shape with written re-entrancy contracts, so order is guaranteed and tests
  need no sleeps.
- **Audio ownership is designed, not assumed.** The session slot is the owner of the phone's audio (I37); whoever
  takes it sets the player's and the route's listeners; the route cannot be released by a non-owner (I traced every
  `release()`); `SharedAudioTests` and `everyExitShutsTheReplayDownAndReleasesTheRouteOnce` prove one release per
  session for back, swipe, Continue and the scene leaving.
- **The transport is careful where URLSession is not:** one terminal event, the server's close code wins and is
  reported only after the receive side is drained, open timeout, ping, a settle timer, and a blank host that ends
  instead of retrying.
- **Secrets and logs.** No address or token in the tree; logging exists only under `#if DEBUG` and carries numbers
  and error codes only; `EngineConfig` and the transport redact themselves under print, dump and reflection;
  `prepare-release.sh` is an allow-list with 77 shell cases; the archive check proves each allowed token character
  and that no `--ui-test-` text reaches a Release app, failing closed.
- **Review Focus 5 is proved with real touches** in the turned half, plus a hosted accessibility harness and 64
  snapshots that compare byte-identical across runners.
- **Fail-safe choices throughout:** checked UTF-16 flag slices, tolerant `UserDefaults` reads, ids never reused, a
  deleted conversation never written back (I33), a manual cascade that does not rely on SwiftData's.
- `ios/README.md` is accurate, including the xcconfig traps and the plain statement that the token can be read from
  a build.

## Issues

### Critical (Must Fix)

None found.

### Important (Should Fix)

**1. A saved conversation's replay is cut mid-sentence every 120 seconds of use (a seam between this plan and the
engine).**
`ios/TercumanCore/Sources/TercumanCore/ReplayController.swift:251-279, 329-339`; `SessionClient.swift:305-307`;
`engine/src/session/session.ts:626-631, 349-352`.
The replay session sends no microphone audio and is not paused, so the engine's idle rule (`lastAudioAt` is set only
by audio, by resume and at `hello`) closes it with 4408 about 120 s after `hello` (the default `IDLE_S`), whatever
is playing. The
controller's own stop comes 60 s after the last playback ended, so a user who replays lines with gaps under a minute
keeps the session past 120 s. At that moment `SessionClient` archives, silences the player and reconnects at once;
`requeueLost` resends only a replay that had not started (I39), so a line that is playing stops in the middle and is
not spoken again. Confirmed by a probe test in a scratch copy (replay playing, `.closed(code: 4408)` → `playing`
nil, a second transport, no `speak` after `ready`). Task 13's notes knew the 120 s rule and designed the 60 s stop
against a reconnect loop; this case fell between the two plans.
Why it matters: listening through a saved conversation is the screen's purpose; the cut repeats every two minutes.
Fix: on the client, bound the session's age (open a new session for a `speak` when the open one is older than about
30 s and nothing is playing), which covers every replay shorter than about 90 s; the complete fix is in the engine
(a queued or playing replay counts as activity for the idle rule) with one sentence in spec §4/§5. Pick one and
write it down; the client part is core-only and testable on Linux.

**2. A failed translation shows nothing on either half.**
`TercumanCore/Sources/TercumanCore/HalfView.swift:18, 80` carries `Line.failed`; nothing under `ios/App` reads it.
After `error{translation_failed|translation_declined}` the speaker's own half keeps the heard line, the other half
has no line at all (empty target), the phase returns to idle and both captions say "speak whenever you like". Nobody
is told. The preflight has this as row 108 ("no look and no copy; owner's list"), so it is known and undecided, not
overlooked. The spec is silent on the look; a person using the app expects to be told, and vendor errors (429, 503)
are ordinary. Needs a look and one shared string on both platforms: put it to the owner before the app goes to
anyone else.

**3. Ruling I12 and the shipped code disagree, with no ruling that reversed it.**
`progress.md:28` (I12: hidden by `.background` and by a pushed screen, not by `.inactive`) and `task-9-notes.md:183`
against `task-12-notes.md:122-123` and `ios/App/UI/AppNavigation.swift:106-109` (`setActive(phase == .active)`,
`sceneActive(phase == .active)`).
What ships: pulling down Control Center or Notification Center, or opening the app switcher, pauses the session,
stops the microphone, cuts the sentence being spoken (the engine aborts it; it is not spoken again), saves, and
releases the audio session; on a saved conversation it shuts the replay down. I12's reason was exactly this case.
The shipped behaviour follows the plan's Task 9 wording and is the safer one for privacy (no listening in the app
switcher), so I do not call it a defect; but a recorded decision was changed by a notes file, and Android parity is
argued from this ledger. Re-take the ruling in the ledger (keep the code, or implement I12), then make the device
pass answer it: raise the volume from Control Center while a translation is being spoken.

**4. Three paths do work proportional to the whole conversation or the whole history, on the main thread, with no
measurement.**
- `ios/App/UI/Conversation/HalfView.swift:249-253`: the transcript is a plain `VStack` of every line. Every server
  message rebuilds both halves' lines (`ConversationController.swift:620-643`); the owner half's rows carry fresh
  closures (`HalfView.swift:172`), so each row's `FlaggedText` runs its regular expression and builds its attributed
  string again (`UtteranceText.swift:102, 167-184`) on every partial and delta. `HandheldLayout.swift:120` adds a
  `firstIndex` per row (quadratic).
- `ConversationController.swift:396, 587-597` with `ios/App/Data/HistoryStore.swift:153-181`: each translated
  utterance deletes and re-inserts every exchange of the conversation and commits, synchronously.
- `HistoryStore.swift:127-139`: each keystroke of a search fetches every saved exchange and normalises each stored
  key twice more (the deferred minor of Task 13B).
A conversation is cleared only by a new guest language, Continue, or 30 minutes hidden, so a few hundred lines are
reachable; microphone frames and playback reports hop through the same main queue. Fix what is cheap (save only
what changed; search with a predicate on the stored keys and one query key; the index from `enumerated()`), and
measure the transcript with a 300-line conversation before deciding between `Equatable` rows, a cache of the drawn
text and a lazy stack.

**5. The branch is not finished against its plan, and three proofs are open.**
- Task 14 Steps 2-5 are not done: `docs/reports/ios-device-pass.md` does not exist (ruling I59 says why). Review
  Focus 2 and 4 have so far only been exercised by fakes. Merge with Task 14 recorded as open, not as complete.
- The verify-mode run of the head (49983634505 at 90e00ea) has no result in the ledger; the record-mode run does.
  Read it before merging.
- Device-pass check 2 (median delays from the `timing` log) cannot be done from a TestFlight build: `Log.timing` is
  compiled only in Debug (`AppContainer.swift:176-184`), and the pipeline archives Release. Take the numbers from
  the engine's own log lines, or record the check as not done with that reason.
- **Decision asked of this review (I53, iOS 17).** Prove it, do not raise the minimum: one manually started Mac job
  that installs the oldest simulator runtime Xcode 26.6 accepts (17.x if it does) and runs the hosted and UI tests
  without snapshot comparison. Do it before a build goes to any phone below iOS 26; it does not block the merge,
  because the only installs are the owner's TestFlight group. If that job cannot be run by then, set the deployment
  target to the oldest version a test has run on until it can: a build must not claim a system nobody has run it on.

### Minor (Nice to Have)

1. **A talk button can look held while nothing is being recorded.** `ConversationScreen.swift:98-107` sets `held`
   before the controller answers; `ConversationController.swift:231-247` takes the press only when running and the
   `ptt` frame was sent. While reconnecting the button fills and reads `ptt.release`. Drive the look from the
   controller (a `pressed` field in `ConversationUi`).
2. **Coming back from a full-screen call or Siri can leave the session paused.** On return `acquire()` may still be
   refused; `failToListen` (`ConversationController.swift:563-575`) then holds until a tap, and the interruption's
   `ended` is ignored because the route was released when hidden (`RouteRules.swift:84-87`). One retry a moment
   later would close it. Related hardening: `AudioSessionController.swift:104-111` treats every `began` alike; the
   system's delayed "app was suspended" interruption should be ignored.
3. **History store.** A `context.save()` that throws leaves its inserts in the context (`HistoryStore.swift:179`); if
   the first save of a conversation fails, a later one writes the conversation twice: roll back in a `catch`. No
   `VersionedSchema` (`HistoryStore.swift:82-84`): add one before the first schema change. When the store cannot be
   opened the app runs on memory (`AppContainer.swift:94-103`) and a Release build says so nowhere: the user sees an
   empty history and loses new conversations at the next start.
4. **A stored speech rate is sent as it is.** `SettingsStore.swift:61-63` accepts any positive number and `hello`
   sends it; the engine accepts 0.85, 1 and 1.15 only, so any other value ends every session with 4400. Snap to the
   nearest choice when reading (the settings screen already does so for its label).
5. **CI after the merge.** The Release archive and the "no UI-test code in Release" check run only on scratch
   branches (`ios.yml:257`), so nothing on `main` compiles the Release configuration. `progress.md:367, 386` say the
   archive check passed in verify-mode runs, where that step cannot run. The scratch and results branches
   (`shots/ios*`, `claude/tercuman-03-ios-core`) should be deleted after the merge.
6. **`ConversationModel` takes `ConversationUi` apart into 13 properties and `ConversationRoute` puts it together
   again** (`ConversationModel.swift:126-140`, `ConversationScreen.swift:322-328`). The route reads every field, so
   the split saves no redraw, and a field forgotten in `mirror` compiles. Keep one `ui` property.
7. **Leftovers.** The swipe's debug diagnostics, including a delegate method compiled into Release
   (`AppNavigation.swift:233-306`); `History.swift:36-37` still speaks of "from Task 13"; the README does not
   mention `UITests/`, `ci/` or the debug launch arguments; the saved screen is shut down from five places where
   `PushedScreens` alone owns it.
8. **History screen.** `HistoryList.init` fetches (`HistoryScreen.swift:26`) and `onAppear` fetches again (127); the
   explicit accessibility action (115) probably doubles the one SwiftUI makes from the swipe action.
9. **Privacy manifest.** Audio is declared, which matches the main flow. The typed fix word, the text sent for a
   replay and the install id also leave the phone and are not declared; defensible (held only for the session or the
   day, in memory), but the owner should confirm it with the App Store's own questions before any external build.

## Triage of the deferred minors

Line numbers are those of the ledger, as in the extract.

**Fix before merge**
- **54** (Task 1, `printf | grep -q` under `pipefail`, `ios.yml:97`): it fails open. A match can read as "no match",
  the Mac job is skipped, and that green run becomes the next base. One line; put it in the fix round's commit.

**Already closed at the head — strike**
- **230** (the sheet at the safe-area edge): `sheetBleed`. **342** (the archive check's missing `else`; the router's
  mention of a swipe): both true now. **169** (ids never reused): `HistoryCounter` and its test. **320**
  (is `acquire()` idempotent): yes, `RouteRules` counts nothing and one `release()` lets go; add that sentence to
  `AudioRoute`'s contract when the file is next touched.

**May stay — test plumbing and comments only**
- **68, 80, 81, 90, 95, 156, 181, 290**, and the test or comment parts of **253, 263, 283, 302, 332, 342, 383**.

**May stay — cannot happen with today's engine or data, and the result is correct**
- **73, 79, 89, 105, 363** (the cut at 200 units). **110** stays here only if Android's normaliser is held to the
  same order: check at Android's Task 13.

**May stay — only a phone can answer, and it is on the device-pass list**
- **137, 192, 225**, the rest of **263** and **283**, **315** (VoiceOver offered delete twice; wrapping), **332**
  (Control Center: see Important 3), **342** (a very slow drag; iOS 17/18), **383** (a flick), and the one voice for
  two languages in **213**.

**May stay — duplication without effect on a user**
- **213** (three buttons; `scrollAnchor`), **199** and **253** (to my knowledge `isolated deinit` needs iOS 18.4 or
  later, above the deployment target, so the main-thread hop stays the right tool; check before trying), **302**
  (see Minor 6), **332** (the keep-awake
  closure twice), **383** (the diagnostics: remove when the swipe's final form is chosen).
- **The typed ", " in three labels (213, 315, 363) — one decision:** leave the pause to punctuation; it is not a
  word of any language and needs no shared string. Build the label in one helper so the three places cannot drift.

**May stay, but scheduled**
- **315** (search and list fetches: Important 4), **320** (store failures shown to nobody: Minor 3), **55** (the
  README errs on the safe side).

## Rulings

- **I12**: contradicted by the code (Important 3). **I39**: right for a network drop, wrong when the "drop" is the
  engine's own 4408 on a replay session (Important 1). **I53**: decided above. **I59**: acceptable on one condition:
  if the device pass changes audio or session code, review that change against the whole of `ConversationController`,
  `ReplayController` and the engine adapter, not only against its own diff.
- I found no other ruling wrong against the spec or harmful to a user.

## Declined to judge

1. More voices, men and women, native in each language (the owner's first words from the phone) — an engine and
   design change outside this plan.
2. In push-to-talk the microphone stays open and audio goes to the engine between presses — spec §4 (the engine
   drops it; its idle rule needs audio).
3. No automatic pause after a long silence: an app left open in automatic mode listens until the day's 120 minutes
   are used — spec §4 and §5 (4408, reconnect at once).
4. The screen stays awake while the session is paused or ended — spec §5 says "during a conversation".
5. The app token can be read from the build — the plan's Global Constraints; the README says it is accepted for v1.
6. History is excluded from device backups, so it does not move to a new phone — ruling A8.
7. History rows without the conversation's length — ruling I35.
8. System texts in Arabic whatever the phone's language — ruling I21.
9. Text size capped at accessibility size 3 — ruling I29.
10. Bluetooth headsets get the call-quality route only — the plan's Task 8 names the options.
11. Copy puts the conversation on the general pasteboard, which may reach the user's other devices — the user's own
    action; the spec names copy.
12. A conversation continued today stays under its first day in History — the spec saves the start time only.
13. Swipe-to-delete has no confirmation and no undo — spec §5 as written.
14. The release pipeline in the other repository and the engine's deployed settings — not in this branch.
15. The merge order with the Android branch and the conflicts it may bring in `design/strings.json` and the spec —
    ruling I1, outside this diff.

## Recommendations

- **Add to the device pass:** replay the lines of a saved conversation for three minutes without a pause of a
  minute (Important 1); raise the volume from Control Center during a spoken translation (Important 3); after a
  full-screen call and after Siri the conversation listens again without a tap, and after more than a minute in the
  background it does not fall into "paused" a moment after returning (Minor 2); hold a talk button while the phone
  is in airplane mode (Minor 1); continue the longest saved conversation and watch typing, scrolling and the delay
  of speech (Important 4); the loudness of the translation from the loudspeaker with voice processing on; the
  keyboard's colour under the Ink half.
- **Plan and spec, not implementation:** spec §4's idle rule and §5's replay session collide (Important 1); the
  plan's Task 14 assumes a Debug build attached to a Mac, which this delivery route never produces; the plan names
  the log subsystem `app.tercuman.ios` while the code uses the bundle identifier (write the real one in the
  device-pass document); the plan has no closing section after Task 14, which is why I59 was needed.
- After the merge, run the Release archive check on `main` when `ios/App` or `project.yml` changes, or before each
  TestFlight trigger: it is the only thing that stands between Debug-only code and a release build.
- Give failures a face before the app leaves the owner's hands: a failed translation (Important 2), a history that
  cannot be saved (Minor 3). A Release build that degrades silently and logs nothing cannot be supported.

## Assessment

**Ready to merge? With fixes.**

**Reasoning:** The architecture is sound and I found nothing Critical: ownership of the session, the audio and the
store is single and tested, nothing Debug-only reaches Release, and no secret or conversation text reaches the
repository or a log. Before merging: fix the replay cut (Important 1, or record the engine-side decision), re-take
ruling I12 in the ledger, fix line 54 of the workflow, read the head's verify-mode run, and record Task 14 as open;
Important 2 and 4 and the minors can follow as their own tasks, before the app is given to anyone but the owner.
