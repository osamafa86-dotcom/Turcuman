# Final fix wave (F1–F4): scoped re-review, `29758b3..6f7e13d`

### Finding Verdicts

- **F1 (review I1): a continued saved conversation is continued once per navigation, never again by a restored route.** ADDRESSED.
  - `ui/nav/AppNav.kt:158` builds `SavedContinuation(createSavedStateHandle())` in the conversation entry's store. `AppNav.kt:211-222` keeps the mark in that handle under `"continued"`, which does not clash with the route's `id`. The guard at `AppNav.kt:159-164` is unchanged.
  - **Lifetime, not shorter than the entry.** The handle belongs to the back-stack entry's `SavedStateRegistry`. `NavController.saveState()` saves it with the entry, through `rememberNavController`'s `rememberSaveable`, and Android restores it with `conversation?saved=<id>`. This holds after process death and after "Don't keep activities". With the process alive, the view-model keeps it through configuration changes.
  - **Lifetime, not longer than the entry.** Each new "continue" (`AppNav.kt:191`: `navigate` with `popUpTo(CONVERSATION) { inclusive = true }`, no `saveState`) makes a new entry with an empty registry. The mark is null there, so the same id is continued again.
  - **A real Bundle carries the mark.** The mark is a boxed `Long`. `SavedStateHandle.set` accepts it (it is `Serializable`) and saves it in the handle's `values` `ArrayList`. `Parcel.writeValue` writes a `java.lang.Long` as `VAL_LONG` and reads it back as a `Long`. The test keeps the state as objects, with no Parcel round trip, but that does not hide a loss: everything around the mark is a Bundle (the NavController's saved state).
  - **Test.** `OnboardingTest.kt:491`:
    - First navigation: `asked == [id]`, the screen shows `h/1, h/2`.
    - After the kill: the route comes back with `id`, a new view-model is made, `owner` and `guest` are empty, and no line is shown.
    - The next utterance becomes a second conversation, and `exchanges(id)` is unchanged.
    - The emulation (`AppInProcess`, `killInBackgroundAndReopen`, `:211-245`) composes at the same place in the tree with a new `ViewModelStore`. It goes through the real Navigation and `SavedStateHandle` code. Only the Parcel step is skipped.
    - RED for the right reason (run 50033858149, `:512`, `ui.owner` held the seeded lines after the two assertions before it had passed). GREEN in runs 50032461062 and 50034738492.
    - The configuration-change and return test (`:468`) still passes.

- **F2 (review I2): a settings file that cannot be read or written never crashes the app.** ADDRESSED.
  - **Corrupt file.** `data/SettingsStore.kt:59-64` builds the store with `ReplaceFileCorruptionHandler { emptyPreferences() }`, and `AppContainer.kt:83` uses that builder.
  - **Read that throws.** `SettingsStore.kt:85` catches an `IOException` and emits `emptyPreferences()`. Both `settings` (`:87-90`) and `ensureInstallId` (`:108`) read through it.
  - **Write that throws.** `update` and the install-id write go through `write` (`:115-121`), which catches `IOException` and returns false: nothing changes and nothing is shown. `ensureInstallId` then falls back to this process's id (`:111`).
  - **History read in `continueSaved`.** `ConversationViewModel.kt:336-342` catches a failing read. It rethrows `CancellationException`, returns on any other `Exception`, and continues nothing.
  - **Every caller the review lists, checked at the head.** `ConversationViewModel.kt:178, 307, 311, 346`; `AppNav.kt:116, 138`; `SettingsScreen.kt:84, 89`; `ReplayController.kt:156`. None needs its own handler.
  - **When the flow ends after a failed read, nothing waits for a next value:**
    - `AppNav` takes `first()`.
    - The view-model, `ReplayController` and the settings screen keep the defaults they got. `ReplayController`'s deferred replay runs on that first value.
    - The conversation still starts, because `onSettings` starts it on the first value.
  - **History is kept.** Room is a separate file, and the handler replaces only the preferences file.
  - **Tests.**
    - `DataStoreSettingsStoreTest.kt:96` (corrupt file at start, through the app's builder): RED `CorruptionException`.
    - `:105` (read throws): RED `IOException: Permission denied`.
    - `:116` (write throws): RED `IOException: No space left on device`.
    - `ConversationViewModelTest.kt:901` (`conversation()` and `exchanges()` each throw): RED `IllegalStateException` escaping.
    - All GREEN in run 50032461062.

- **F3 (review I3): a microphone that stops after it started is reported.** ADDRESSED.
  - **The new contract.** `audio/MicCapture.kt:15-28`: `start(onFrame, onStopped)`. `onStopped` is called once, on the caller's thread, and never after a requested `stop()`.
  - **Negative read.** It ends capture and posts the report (`:119-126`).
  - **Read of 0.** The thread sleeps 20 ms (`:127-129`), so it never spins. 50 empty reads in a row end capture and are reported (`:149-152`). The KDoc (`:36-39`) and the report give the reason.
  - **Races, traced on both threads.**
    - The report runs only if `running === run` (`:121`). `running` is read and written only on the main thread, and `stop()` clears it before setting the volatile `active` to false (`:89-91`).
    - A `stop()` before the read returns: `:113` returns, and nothing is posted.
    - A `stop()` after the post, or a new `start()`: the identity check fails, and nothing is reported.
    - Otherwise: one post, the thread returns, and the runnable runs `stop()` (the join is immediate), then `onStopped()`. The app's later `mic.stop()` does nothing.
    - Frames posted before the report run first (FIFO). No frame comes after it.
  - **The view-model.** `ConversationViewModel.kt:596-601` matches the iPhone's `ConversationController.swift:378-382` (`guard running`, `noMicrophone = true`, `reconcile`).
    - `reconcile` (`:557-576`) sends `pause`, then `mic.stop`, then `player.stopAll`, then `route.release`.
    - The seam shows Paused (`:674`).
    - `onState` sends `pause` again on each new connection (`:422`).
    - A tap (`:245`), a push-to-talk press (`:261-265`) or `onVisible` (`:196`) tries again.
  - **Tests.**
    - `ConversationViewModelTest.kt:378` is a faithful port of Swift `ConversationControllerTests.swift:363`: the same expected call lists and the same count of two pauses.
    - `ConversationViewModelTest.kt:395` covers the reconnect and the push-to-talk press.
    - `MicCaptureTest.kt:109, 132, 144, 152` cover a failing read, empty reads ending capture, empty reads among audio, and a stop the app asked for.
    - REDs for the right reason as listed in the report. The two guard tests passed on the old code too, as guards should. GREEN in run 50032461062.

- **F4: the device-pass document.** ADDRESSED.
  - **Task 9 item 4 per A75** (`docs/reports/android-device-pass.md:202`):
    - A call with no tap during it resumes by itself (focus `GAIN` → `Ended`, `AudioRouter.kt:159-162`), unless the user had paused before.
    - A tap during the call: `toggleListening` clears the holds, `acquire()` is refused (`AudioRouter.kt:120`), and `failToListen` releases the route. No `Ended` can come after that, so the session is held until a tap or the next show.
    - The existing test `ConversationViewModelTest.kt:677` pins this.
  - **Eight checks added** (`:82-132`, checks 9–16). Each has **Do**, **Must see** and "Result: waiting for the owner's phone", and each matches the review's list item 1–8. Check 10 describes F1's behaviour. The `adb` package name `org.emdatra.tercuman` matches `app/build.gradle.kts:48`, which has no debug suffix. "Before you start" (`:27-29`) names what checks 10, 14 and 15 need.
  - **Task 8 item 3** (`:159`) was reworded and now matches F3 (but see Minor 2 below).
  - **No other line contradicts the code after F1–F3.** Task 9 item 3 (`:200`) concerns a healthy file. Task 13 items 3 and 6 (`:254, :260`) are unaffected.

### New Breakage in the Fix Diff

- **Minor 1: after a read that failed only once, the conversation can stay on the defaults while the settings screen shows the real settings** (`data/SettingsStore.kt:85, 87-90`).
  - When a read throws, `settings` emits the defaults and then completes. Every new collection reads the file again.
  - So if the conversation view-model's first read (`ConversationViewModel.kt:178`) fails once, the view-model stays on the defaults for the rest of the process. If a later read succeeds, the settings screen (`SettingsScreen.kt:84`) reads and writes the real file. The two then disagree. The example that matters: saving is shown off, but the conversation keeps saving, because `saveHistory` defaults to true.
  - This needs an `IOException` that happens once and then not again, on a small file in the app's own storage. When the file stays unreadable, writes fail too and the whole app stays consistently on the defaults, as the report's concern 4 says.
  - Not blocking. A `retryWhen` with a short delay before falling back would close it, if wanted.
- **Minor 2: Task 8 item 3 describes auto mode only** (`docs/reports/android-device-pass.md:159`). It says the seam shows Paused "until a tap". In push-to-talk the seam is Off (`ConversationViewModel.kt:673`), and a talk-button press resumes the session (`:261-265`). The rest of the document also assumes auto mode (check 4), so a short clause on push-to-talk would be enough.

### Out-of-Scope Observations

- **A corrupt or unreadable settings file has more effects than a new install id and Welcome.** These effects are what the brief's "defaults" require; this note is for the owner.
  - Every setting returns to its default, including `saveHistory = true` (`SettingsStore.kt:38`). A user who had turned saving off gets later conversations saved again. The only sign is Welcome: once for a corrupt file, at every launch for an unreadable file, because `onboarded` cannot be stored.
  - The engine sees a new install id.
  - The history is kept.
  - The iPhone's per-key defaults do the same (`ios/App/Data/SettingsStore.swift:72`), so this belongs on the "decide once for both" list, if anywhere.
- **Small test gap, not blocking.** After the restore, the F1 test does not check that `history.asked` is still `[id]`. It covers this indirectly: `ui.owner` would hold the seeded lines if the conversation had been continued again, as the RED run shows.

### Checks run

- `git status` was clean at `6f7e13d` on `claude/tercuman-02-android`, before and after this review.
- I read the diff file once. At the head I read `AppNav.kt`, `SettingsStore.kt`, `MicCapture.kt`, `ConversationViewModel.kt` and `android-device-pass.md` in full; the `OnboardingTest` emulation; the settings collectors in `ReplayController.kt`, `SettingsScreen.kt` and `AppNav.kt`; `AudioRouter.acquire`/`onFocusChange`; and `MainActivity` and the manifest (default state restoration).
- I compared F3 with the Swift `onMicStopped` (`ConversationController.swift:154-157, 378-382`) and its test (`ConversationControllerTests.swift:363-375`).
- No test was run. No doubt came up that the CI runs named in the report do not answer.

### Verdict

**Fix round:** all findings addressed, with no new Critical or Important breakage. Two Minor items are recorded above; neither blocks.
