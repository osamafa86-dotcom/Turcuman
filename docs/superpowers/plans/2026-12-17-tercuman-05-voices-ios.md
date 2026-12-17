# Tercüman voices, stage 2 on iPhone — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In the iPhone app's settings the owner chooses one of four voices (two women, two men), and each choice plays a short sample in that voice: first in the guest's language, then in Arabic.

**Architecture:** The engine already takes the four voice kinds (stage 1, deployed 2026-12-17). The core's `Voice` gets the four kinds and reads the two old names; the saved-conversation replay logic (`ReplayController`) learns to play several lines in a row, and a small `VoiceSample` in the core uses it to play the sample on a fresh short-lived session. The app shows the four rows, keeps the list open after a choice, and closes the sample when the settings screen is left.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, `swift-snapshot-testing`; `TercumanCore` builds on Linux, the app on GitHub macOS runners.

**Spec:** `docs/superpowers/specs/2026-12-17-tercuman-voices-design.md` (section "Apps … stage 2"), amending `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` §5 "Controls" and §7.

**Branch:** `claude/tercuman-05-voices-ios`, from `main` at `265d5e6`. Android is not touched except one count in a shared-strings test (Task 2).

## Where each part is tested

- `ios/TercumanCore`: `swift test --package-path ios/TercumanCore` on Linux. Install the current Swift 6 release toolchain for Ubuntu 24.04 from `download.swift.org` once if `swift` is missing.
- The app (`ios/App`, `ios/AppTests`): force-push the branch head to `shots/ios` (`git push -f origin HEAD:shots/ios`). The workflow's `record` job builds, runs every core and app test, records every snapshot, and pushes the results as one commit to `shots/ios-out`. Read the results with `git fetch origin shots/ios-out` and `git show FETCH_HEAD:tests.txt`, plus `build-errors.txt` and the PNGs under `ios/AppTests/__Snapshots__/`. Copy back only the snapshots your task changed, after you have looked at them. Do not push again while a run of the same branch is in progress. The real branch's `app` job then compares snapshots with record mode `never`.

## Global Constraints

- Voice kinds on the wire, exactly: `woman-calm`, `woman-clear`, `man-calm`, `man-clear`. The app sends only these four.
- A stored `calm` is read as `man-calm` and a stored `clear` as `woman-clear`, for good (builds 1–4 stored them).
- The settings row «صوت الترجمة» (`settings.voiceKind`) offers four choices, in this order: `settings.voice.womanCalm` «امرأة هادئة», `settings.voice.womanClear` «امرأة واضحة», `settings.voice.manCalm` «رجل هادئ», `settings.voice.manClear` «رجل واضح». These are Arabic only, because the screen is the owner's. `settings.voice.calm` and `settings.voice.clear` stay in `design/strings.json` (the Android app still shows them until its own stage 2) and are no longer shown on iPhone.
- The sample sentence is `settings.voice.sample`, exactly: ar «مرحباً، ستسمع الترجمة بهذا الصوت.», tr «Merhaba, çeviriyi bu sesle duyacaksınız.», en «Hello, you will hear the translation in this voice.»
- Choosing a voice plays the sample: first in the guest's language as set, then in Arabic. It uses the same kind of short-lived session the saved conversation's replay uses (`speak`, no microphone, the 30 s age rule I60, the 60 s idle stop). Leaving the screen, or choosing another voice, stops the sample.
- `TercumanCore` imports `Foundation` only.
- Interface copy comes from `design/strings.json` only. No literal Arabic, Turkish or English copy in Swift code.
- Commit after every task, with the session's trailer lines. Push only to `shots/ios` (results) and to the task branch.

## Review Focus

1. **Several voices chosen quickly.** The owner taps «امرأة واضحة» and then «رجل هادئ» before the first sample ends. Expected: the first sample stops at once, the second plays from its start in the man's voice, and no audio of the first one is heard after that. Tested in Task 1 (`playAgainReplacesTheSampleWithTheNewVoice`).
2. **A call, Siri or another app takes the audio mid-sample.** Expected: the sample stops and its Arabic half is not played afterwards. Tested in Task 1 (`anInterruptionEndsTheSequence`).
3. **Leaving settings mid-sample** (back, swipe back, app sent to the background). Expected: silence at once, and the session says `bye`. Tested in Task 3 (`sampleClosesWhenSettingsLeavesThePath`, `sampleClosesWhenTheSceneLeaves`).
4. **An install from builds 1–4** with `settings.voice` = `calm` or `clear`. Expected: the row reads «رجل هادئ» or «امرأة واضحة», that row is checked, and the next `hello` carries `man-calm` or `woman-clear`. Tested in Task 2 (`legacyVoiceNamesReadAsTheirKinds`).
5. **Guest language English.** Expected: the sample's first half is the English sentence, voiced with `lang: en`. Tested in Task 1 (`sampleUsesTheGuestLanguageAsSet`).

---

### Task 1: Play several saved lines in a row, and the voice sample (core)

**Files:**
- Modify: `ios/TercumanCore/Sources/TercumanCore/ReplayController.swift`
- Create: `ios/TercumanCore/Sources/TercumanCore/VoiceSample.swift`
- Test: `ios/TercumanCore/Tests/TercumanCoreTests/ReplayControllerTests.swift`, `ios/TercumanCore/Tests/TercumanCoreTests/VoiceSampleTests.swift` (new)

**Interfaces:**
- Produces: `ReplayController.replay(lines: [Int])`. `replay(line:)` stays and means `replay(lines: [line])`.
- Produces:
  ```swift
  @MainActor public final class VoiceSample {
      public init(guest: Lang, mineText: String, guestText: String, newSession: @escaping SessionFactory,
                  slot: SessionSlot, player: any Player, route: any AudioRoute, settings: any SettingsSource,
                  scheduler: any Scheduler)
      /// Plays the sample from its start in the current settings' voice, on a fresh session: `guestText` in `guest`,
      /// then `mineText` in Arabic. A sample still playing or waiting stops first.
      public func play()
      /// Stops the sample and closes its session; calling it again does nothing.
      public func shutDown()
  }
  ```

Rules for `replay(lines:)`. Add them to the type's doc comment.
- The enabled lines among `lines` are played in the given order. A line that is hidden or disabled is skipped.
- The first line is asked exactly as `replay(line:)` asks today.
- Each next line is sent as a new `speak` when the player reports `ended` for the line sent before it, and only for that one. An `ended` caused by a newer tap's `stop` does not advance the list, because `current` is already nil then.
- A newer `replay(lines:)` or `replay(line:)` replaces what is left of the list.
- The list is emptied before the player is stopped in `close()` (every path: `shutDown`, idle, a lost slot, an ended connection) and in `onInterruption(.began)`. A `stopAll` there must never send the next line.
- After a drop, a line that was sent and has not started waits again (the existing I39 rule), and the rest of the list stays behind it.

`VoiceSample` holds one `ReplayController` with:
- pair `LanguagePair(mine: .ar, guest: guest)`;
- exchanges `[SavedExchange(who: .me, source: mineText, target: guestText), SavedExchange(who: .guest, source: guestText, target: mineText)]`.

`play()` calls `shutDown()` on that controller and then `replay(lines: [0, 1])`. A fresh session is always opened this way, so its `hello` carries the voice in the settings at that moment.

- [ ] **Step 1: Write the failing tests in `ReplayControllerTests.swift`.** Use the existing `Rig` and `rent` lines.
  - `replayLinesPlaysThemInOrder`:
    1. `rig.vm.replay(lines: [0, 1])`, then `rig.serve(ready)`.
    2. `rig.speaks == [.speak(id: "r1", text: rent[0].target, lang: .tr)]`.
    3. `rig.player.report(.started("r1"))`. `rig.speaks.count == 1`.
    4. `rig.player.report(.ended("r1"))`. `rig.speaks.last == .speak(id: "r2", text: rent[1].target, lang: .ar)`.
    5. After `.started("r2")` and `.ended("r2")`, `rig.speaks.count == 2`.
  - `aNewReplayReplacesTheRestOfTheList`:
    1. `replay(lines: [0, 1])`, online, `.started("r1")`.
    2. `rig.vm.replay(line: 0)`. `rig.player.handled` contains `.stop(id: "r1")`, and `rig.speaks.last` is `r2` with `rent[0].target`.
    3. After `.started("r2")` and `.ended("r2")`, nothing more is sent.
  - `shutDownMidListSendsNothingMore`:
    1. `replay(lines: [0, 1])`, online, `.started("r1")`.
    2. `rig.vm.shutDown()`.
    3. `rig.transports.count == 1`, and the last transport is closed.
    4. `rig.speaks.count == 1`.
  - `anInterruptionEndsTheSequence`:
    1. `replay(lines: [0, 1])`, online, `.started("r1")`.
    2. `#expect(rig.route.interrupt(.began))`, the fake route's existing way to deliver an interruption.
    3. `rig.speaks.count == 1`, and `rig.ui.playing == nil`.
  - `skippedLinesAreNotSent`: with exchanges `[hidden (empty target), rent[1]]`, `replay(lines: [0, 1])` and online. The first `speak` carries `rent[1].target`.
- [ ] **Step 2:** Run `swift test --package-path ios/TercumanCore --filter ReplayControllerTests`. Expected: the new tests fail to compile (`replay(lines:)` is missing).
- [ ] **Step 3:** Implement `replay(lines:)` and the rules above in `ReplayController.swift`. Use a private `queue: [Int]`. Keep `ReplayUi` unchanged.
- [ ] **Step 4:** Run the same command. Expected: every ReplayController test passes, old and new.
- [ ] **Step 5: Write `VoiceSampleTests.swift`.** It needs a rig like `ReplayControllerTests`' (scripted transports, `FakePlayer`, `FakeRoute`, `MemorySettings`, `ManualScheduler`). Copy the rig into this file, or move it into `Support.swift` and have both files use it.
  - `playsTheGuestLanguageThenArabic`:
    1. Settings are `Settings(voice: .clear, rate: 1.15)`, guest `.tr`, `mineText` "A", `guestText` "T".
    2. `play()`, then serve `ready`.
    3. The first sent message is `.hello(mine: .ar, guest: .tr, mode: .ptt, speak: true, voice: .clear, rate: 1.15)`.
    4. The first `speak` is `text "T", lang .tr`.
    5. After `.started("r1")` and `.ended("r1")`, the next `speak` is `text "A", lang .ar`.
  - `sampleUsesTheGuestLanguageAsSet`: guest `.en`. The first `speak` has `lang: .en` and `text` = `guestText`.
  - `playAgainReplacesTheSampleWithTheNewVoice`:
    1. `play()`, online, `.started("r1")`.
    2. `settings.update { $0.voice = .calm }`, then `play()`.
    3. The first transport is closed, and `player.handled` holds a `stop` for "r1" (or `stopAlls` grew).
    4. A second transport exists, and its `hello` has `voice: .calm`.
    5. Audio `audio.start` for "r1" served on the first transport after that does not reach `player.handled`.
  - `shutDownSilencesAndCloses`: `play()`, online, started. `shutDown()` closes the transport. `shutDown()` again changes nothing.

  Task 2 renames `.calm` and `.clear`. Write these tests with today's names, and Task 2 updates them.
- [ ] **Step 6:** Run `swift test --package-path ios/TercumanCore --filter VoiceSampleTests`. Expected: FAIL, `VoiceSample` is not defined.
- [ ] **Step 7:** Implement `VoiceSample.swift` with the interface above. Doc comments state the rules. No other logic: everything else is `ReplayController`'s.
- [ ] **Step 8:** Run `swift test --package-path ios/TercumanCore`. Expected: all core tests pass.
- [ ] **Step 9: Commit:** `ios core: play saved lines in a row, and a voice sample on a fresh session`.

---

### Task 2: Four voice kinds, end to end, and their copy

**Files:**
- Modify: `ios/TercumanCore/Sources/TercumanCore/Model.swift` (`Voice`), `ios/TercumanCore/Sources/TercumanCore/Settings.swift` (default)
- Modify: `ios/App/Data/SettingsStore.swift`, `ios/App/UI/Settings/SettingsScreen.swift` (`SettingsPanel.voices`, `voiceKey`)
- Modify: `design/strings.json`, `design/test/design.test.ts`, `ios/TercumanCore/Tests/TercumanCoreTests/StringsTests.swift`, `android/core/src/test/kotlin/org/emdatra/tercuman/core/StringsTest.kt` (the count only)
- Modify: `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` (§5 "Controls", §7 table)
- Test: every core and app test that names `.calm` or `.clear`; `ios/AppTests/SettingsStoreTests.swift`; `ios/AppTests/SettingsScreenTests.swift`; snapshots `settings.*`, `settings_voice.ink_rtl`, and a new `settings_voice.ink_rtl_xxxLarge`

**Interfaces:**
- Produces:
  ```swift
  public enum Voice: String, Codable, Sendable, CaseIterable {
      case womanCalm = "woman-calm", womanClear = "woman-clear", manCalm = "man-calm", manClear = "man-clear"
      /// A kept name: one of the four, or `calm` (= .manCalm) or `clear` (= .womanClear) as builds 1–4 kept them.
      public init?(name: String)
  }
  ```
- The `Settings()` default voice is `.manCalm`, the same voice as today's default `calm`.
- `SettingsPanel.voices` holds the four kinds in the order of the Global Constraints, each with its key.
- `SettingsStore` reads the voice with `Voice(name:)` and writes `rawValue`.

- [ ] **Step 1: Copy.** Add the five keys to `design/strings.json` with the exact texts from the Global Constraints. In `design/test/design.test.ts`, change the key count to 80 and add the five keys to the `added` map with their exact values. In the iOS `StringsTests`, change the count to 80. In the Android core `StringsTest`, change the count to 80 and rename the test to say 80. Then run `cd design && npx vitest run` (expected: pass) and `cd android && ./gradlew :core:test` (expected: pass).
- [ ] **Step 2: Failing tests.**
  - In the core: `WireProtocolTests` expects `"voice":"man-calm"` in the hello example and `"voice":"woman-clear"` in the config example.
  - New core test `voiceNamesOldAndNew`: `Voice(name: "calm") == .manCalm`, `Voice(name: "clear") == .womanClear`, `Voice(name: "woman-calm") == .womanCalm`, `Voice(name: "loud") == nil`.
  - `StoresTests`' default check expects `.manCalm`.
  - In the other tests, replace `.calm` with `.manCalm` and `.clear` with `.womanClear`. Per ruling V6 these are the same voices.
  - App `SettingsStoreTests.legacyVoiceNamesReadAsTheirKinds`: `UserDefaults` with `settings.voice` = "calm" reads `.manCalm`, and with "clear" reads `.womanClear`. After any `update` the key holds the new raw value.
  - App `SettingsScreenTests`: the voice row's value is `text("settings.voice.manCalm")` by default. The sheet has exactly the four rows, in order. Choosing «امرأة واضحة» writes `.womanClear`.
- [ ] **Step 3:** Run `swift test --package-path ios/TercumanCore`. Expected: compile failures where `Voice` lacks the new cases.
- [ ] **Step 4:** Implement `Voice` and `init?(name:)`, the default, the store's read, `SettingsPanel.voices` and `voiceKey`. The fallback key in `voiceKey` is `settings.voice.manCalm`.
- [ ] **Step 5:** Run `swift test --package-path ios/TercumanCore`. Expected: all pass.
- [ ] **Step 6: Spec.**
  - §5 "Controls": add one bullet, **Settings, voice:** four rows, as the voices design says. Choosing writes the voice, keeps the list open, and plays `settings.voice.sample` in the guest's language and then in Arabic, through the replay's kind of session. Leaving the screen or choosing again stops it.
  - §7: add the five keys with their texts.
  - Mark `settings.voice.calm` and `settings.voice.clear` as "Android only until its voices stage 2".
- [ ] **Step 7: App run.**
  - Push to `shots/ios` and read `shots/ios-out`. Expected: `build-errors.txt` empty, and every test in `tests.txt` passed except the snapshot tests that record.
  - Look at the recorded `settings.ink_rtl.png`, `settings.porcelain_rtl.png`, `settings.ink_rtl_xxxLarge.png`, `settings_voice.ink_rtl.png` and the new `settings_voice.ink_rtl_xxxLarge.png`. Add that new snapshot test next to `settings_voice` in the same style. Check that the row says «رجل هادئ», the sheet lists the four in order with the check on «رجل هادئ», and nothing is clipped at the largest size.
  - Copy those five PNGs into `ios/AppTests/__Snapshots__/` and nothing else.
- [ ] **Step 8: Commit:** `voices: four kinds in the iOS app and their copy; old names read as their kinds`.

---

### Task 3: The sample plays when a voice is chosen, and stops when the screen is left

**Files:**
- Modify: `ios/App/UI/Settings/SettingsScreen.swift`, `ios/App/UI/PushedScreens.swift`, `ios/App/UI/AppNavigation.swift`
- Test: `ios/AppTests/SettingsScreenTests.swift`, and the hosted tests that cover `PushedScreens` (`HistoryScreensTests.swift`, or a new `PushedScreensTests.swift` that uses the same fakes)

**Interfaces:**
- Consumes: `VoiceSample` (Task 1) and `Voice` (Task 2).
- Produces:
  - `SettingsPanel.init(settings:history:playSample:)`, where `playSample: @escaping @MainActor () -> Void` defaults to `{}`. `SettingsScreen` gets the same parameter and passes it through.
  - `PushedScreens.voiceSample(strings: Strings) -> VoiceSample`. It returns the sample of the settings screen on the path, and makes it on the first call after a push. It is made with `settings.current.guest`, with `strings.get("settings.voice.sample", .ar)` as `mineText` and the guest language's text as `guestText`, and with the container's session factory, slot, player, route, settings and scheduler (ruling I37: nothing sets the player's or route's listeners but the slot holder).

Rules:
- `SettingsPanel.setVoice(_:)` writes the voice, calls `playSample()`, and leaves the sheet open, so the owner can compare voices. This is a ruling, recorded below. Choosing the voice already chosen plays the sample again.
- The rate sheet still closes on a choice.
- `pathChanged(_:)`: when the path no longer holds `.settings`, it calls the sample's `shutDown()` and drops the sample.
- `sceneActive(false)` calls the sample's `shutDown()` and keeps the sample. The next choice opens a session again.
- `AppNavigation`'s `.settings` destination passes `playSample: { sample.play() }` with `sample = screens.voiceSample(strings: strings)`.
- The sample takes the session slot, as the saved conversation's replay does: the conversation's session says `bye`, and when the owner goes back, the conversation reconnects. This is the existing behaviour of I37, not a new one.

- [ ] **Step 1: Failing tests.**
  - `SettingsScreenTests.choosingAVoicePlaysTheSampleAndKeepsTheList`: open the voice sheet and tap «امرأة واضحة». The voice is `.womanClear`, the `playSample` counter is 1, and the four rows are still shown with «امرأة واضحة» selected. Tap it again: the counter is 2 and the voice is unchanged.
  - `SettingsScreenTests`: the existing rate test still sees its sheet close.
  - `sampleClosesWhenSettingsLeavesThePath`:
    1. Push `.settings`, call `voiceSample(strings:).play()`, and bring the fake session online.
    2. `pathChanged([])`. The sample's transport is closed and the fake route's release count grew by one.
    3. A later `voiceSample(strings:)` returns a new instance.
  - `sampleClosesWhenTheSceneLeaves`: same setup. `sceneActive(false)` closes the transport. `voiceSample(strings:)` returns the same instance.
- [ ] **Step 2:** Push to `shots/ios`. Expected: the new tests fail. They need the new parameter and method, so the failure can be a compile failure in `build-errors.txt`.
- [ ] **Step 3:** Implement the rules above.
- [ ] **Step 4:** Push to `shots/ios` again. Expected: `build-errors.txt` empty and all tests passed. No snapshot changed, because the sheet's look is the same as in Task 2. If `shots/ios-out` shows a changed settings PNG, find out why before you go on.
- [ ] **Step 5: Commit:** `ios: choosing a voice plays its sample; leaving settings stops it`.

---

## Rulings made while writing this plan (controller's calls, not the owner's words)

- The voice list stays open after a choice so the owner can hear the voices one after another. The spec says only that choosing plays the sample. If this is wrong, it costs one line: close the sheet as the rate sheet does.
- The settings screen shows no status caption for the sample. While offline, the sample waits and plays once online, if the screen is still open. A session that ends for good plays nothing. The replay rules already cover both. If this is wrong, a caption is to be added later.
- The sample plays even when «نطق الترجمة بصوت» is off. A replay session always has `speak: true`, and the owner asked to hear each voice.
- Default voice for a new install: `man-calm`, the voice today's default `calm` already plays (ruling V6).
- The sample's three sentences are the controller's wording. The owner can change the text at any time in `design/strings.json`.

## After the tasks

Final whole-branch review, the Arabic decisions report (`docs/reports/2026-12-17-voices-ios-decisions-ar.md`), merge to `main`, then a TestFlight build by the release repository's `testflight/tercuman` trigger for the owner to try.
