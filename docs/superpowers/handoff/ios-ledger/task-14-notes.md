# Task 14 — controller notes (decisions and facts the brief cannot know)

Read `ios-test-route.md` first, then the brief. Where these notes and the brief differ, these notes win.

## How a build reaches the owner's phone (ruling I11)

There is no Mac and no Xcode in anyone's hands. The owner already has a release pipeline for all their apps:
the public repository `osamafa86-dotcom/appstore-release`. A file `apps/<app>.yml` there describes an app; a
branch `testflight/<app>` pushed there builds the app from its source repository on a Mac runner, signs it
with the owner's distribution certificate, uploads it to TestFlight and gives it to the internal testers.
The controller writes `apps/tercuman.yml` and pushes the trigger branch; **you do neither** and you never
touch that repository. Your part is to make this repository buildable by that pipeline:

- **Release signing in `ios/project.yml`,** as that pipeline's manual signing expects (the owner's other
  XcodeGen app does the same): for the Release configuration only — `CODE_SIGN_STYLE = Manual`,
  `CODE_SIGN_IDENTITY = Apple Distribution`, `DEVELOPMENT_TEAM = Y4R9ZHWK9Y`,
  `PROVISIONING_PROFILE_SPECIFIER = Tercuman AppStore CI`. Debug and test builds for the simulator stay
  unsigned as they are. The team id is not a secret.
- **Versions from build settings.** The pipeline passes `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` on
  the `xcodebuild` command line: the Info.plist's `CFBundleShortVersionString` and `CFBundleVersion` must be
  those two settings.
- **One script the pipeline calls,** `ios/ci/prepare-release.sh` (run from `ios/`): it writes
  `Secrets.xcconfig` from the environment (see "The address and the token"), installs nothing, and runs
  `xcodegen generate`; it copies `Package.resolved` into the generated project as the CI workflow does. It
  prints what it did without printing any value. Its checks: it fails with a clear message when the address
  is missing; it never echoes the token.
- **The scheme** `Tercuman` archives the app target with the Release configuration.
- **A privacy manifest** `ios/App/PrivacyInfo.xcprivacy`: no tracking; the required-reason API the app uses
  (`UserDefaults`, reason `CA92.1`); collected data: audio, for app functionality, not linked to the user,
  not used for tracking. Say in your report exactly what you declared; the owner confirms it before any
  submission.
- The checks that this builds: a job in `.github/workflows/ios.yml`, on the scratch branch only, that runs
  the prepare script with placeholder values and archives the Release configuration with signing disabled
  (`CODE_SIGNING_ALLOWED=NO`), so an archive failure is seen here and not first in the owner's pipeline.

## The address and the token (owner's request of 2026-12-16: two secrets of this app's own in the pipeline)

`STORE_URLS` in the pipeline turned out to be a secret whose value cannot be read back, so this app does not
use it. At the owner's request the pipeline's TestFlight workflow now gives its prepare step two more
environment variables, and only when the app is `tercuman` (appstore-release `01a4e9b`):
`TERCUMAN_ENGINE_HOST` (a host name, e.g. `engine.example.org`, no scheme) and `TERCUMAN_APP_TOKEN` (the app
password, the same value the engine has). The owner adds both secrets there.

- The controller's `prepare:` text in `apps/tercuman.yml` is one line: `bash ci/prepare-release.sh` (run in
  `ios/`, with those two variables in the environment).
- **`ios/ci/prepare-release.sh`** reads exactly those two environment variables and knows nothing else about
  the pipeline. It writes `Secrets.xcconfig` with `ENGINE_HOST = <host>` and `APP_TOKEN = <token>`, then
  generates the project as the notes above say.
  - The host: a bare host name; one leading `https://` or `wss://` and one trailing `/` are accepted and
    dropped (people paste addresses); any other path, a port, a user part or a space is an error.
  - It fails, with a message that names the missing variable and no value, when either is empty.
  - It refuses a token that an xcconfig file cannot carry unchanged (a `//`, a `$(`, a quote, a space, a
    newline, a `#` at its start) with a message that says which kind of character, never the token.
  - It prints what it did without any value: the host is printed (it is public in this repository's
    documents), the token never is — not its length, not a part of it. No `set -x`.
  - `Secrets.xcconfig` stays git-ignored; the script never commits.
- Tests of the script (a shell test run by the Linux job, no Mac needed): both variables present → the file
  holds the two lines; each one missing → non-zero exit and its message; a host with a scheme, with a
  trailing slash, with a path, with a port; each refused kind of token; the output of every case holds no
  part of the token.
- Until the owner has added the two secrets, the scratch-branch archive check uses placeholder values.

## The device pass

Create `docs/reports/ios-device-pass.md` with the brief's eight checks as a table with empty results, each
with what to do and what to look for in plain words, and under them the items earlier tasks listed as "only a
phone can prove" (collect them from the reports of Tasks 6–13 in this directory: the sections with that
name). The owner does the pass on their phone from TestFlight; the controller fills the results in.

## Housekeeping

- Stage path-limited (`git add ios docs/reports .github/workflows/ios.yml`), one commit with the brief's
  message; never `git add -A` from the root (the brief's Step 5 says `git add -A`: do not); never `git stash`.
- No address, token, certificate or profile in any file.

## Device-pass items added by reviews after these notes were written

- **First launch, the permission dialog (Task 12A's review).** Only a phone shows which comes first after the
  system's dialog is answered: the permission's status changing, the answer to `request()` arriving, or the
  scene becoming active again. The router handles every order (its tests say so); the pass checks that after
  "Allow" the conversation appears once, with one session, and after "Don't Allow" the microphone screen stays
  with the "open Settings" button.
- **VoiceOver (Task 7's review, ruling I41).** With VoiceOver on: what is said for the talk button while it
  is held and when it is not (its state is carried by the system's toggle and selected traits), for a switch
  row of Settings when on and off, and for a line that holds Arabic and Turkish (one voice reads both today).
- **Audio on a real phone (Task 8B's review).** (1) After the user pauses or leaves the app, music from
  another app comes back (the audio session is really deactivated). (2) Speech plays whole and each line's
  replay button returns to idle at its end on: the loudspeaker, wired earphones, AirPods or another
  Bluetooth headset (call-quality route), a Bluetooth speaker — a line whose "playing" mark never ends is
  the defect to look for. (3) Plugging or unplugging a headset while the app listens pauses the session and
  a tap resumes it on the new route. (4) Starting to listen does not make the session pause by itself, and
  does not loop. (5) Right after "Allow", sound comes from the loudspeaker, not the earpiece.

## This task is dispatched in two parts (ruling I46)

- **Part A — the pipeline pieces, now**, on the second route (worktree `/home/user/turcuman-ios-core`, branch
  `claude/tercuman-03-ios-core`, scratch branch `shots/ios-b`; read `ios-test-route-b.md`), before the screens
  are finished, so that a first TestFlight build can be made as soon as the app can hold a conversation:
  the Release signing in `ios/project.yml`; the versions from build settings; `ios/ci/prepare-release.sh`
  with its shell tests (run by the Linux job); the scheme; the privacy manifest; the archive check on the
  scratch branch — everything under "How a build reaches the owner's phone" and "The address and the token"
  above. Commit message: `ios: release signing, the prepare script and the privacy manifest`.
  - **One small extra, because the next screen tasks on both routes need it and neither can wait for the
    other:** the helper that gives the theme mode for "screens outside the conversation" from the system
    colour scheme (light = Porcelain, dark = Ink), beside the theme in `ios/App/UI/Theme/` — a view modifier
    or wrapper that reads `colorScheme` and applies Task 6's theme scope for that mode — with one hosted test
    per scheme. Read Task 6's `Theme.swift` for the names; nothing else of the screens is yours.
  - Not yours in Part A: the device-pass document, anything in `appstore-release` (the controller writes
    `apps/tercuman.yml` and pushes the trigger branch), any screen.
- **Part B — at the end**, after the last screen task: `docs/reports/ios-device-pass.md` ("The device pass"
  above, with the items the reviews added) and the last checks of the brief. Commit message: the brief's.
- **History and saved conversations (Task 13B's review).** With VoiceOver on a history row: is "delete" offered
  once or twice (the swipe action and an explicit action both exist)? On the saved screen: after opening the
  share sheet and closing it, and after starting a swipe back and letting go, a replay button still plays.
  In Arabic the delete button appears at the left of a row when the row is drawn to the right.

## Device-pass items from Task 12B's review (rulings I52, I53)

- The system's permission dialog: shown once on Allow; the order of the scene going inactive and active around it; a
  grant opens the conversation and listening starts at once; a refusal turns the button into "open Settings".
- The jump to this app's page in Settings and back (the permission is read again on return).
- The status bar's rendering: dark content over Welcome and the conversation; over the microphone screen, history and
  settings it follows the system setting.
- Which edge the swipe back uses (the UIKit navigation controller's direction depends on the app's localisations,
  not on SwiftUI's layout direction), and that it works on glass.
- Pulling down Control Center or a notification banner pauses the session (inactive → hidden, by the notes' rule):
  note how it feels in a real conversation.
- **iOS 17 (ruling I53):** unproved on the deployment target — the window returning to the system appearance after
  the conversation's light preference is lifted (history and settings in dark mode), the live line staying in view
  while it grows, and the swipe back. If no iOS 17 phone is at hand, the final review decides between an iOS 17
  simulator run in CI and raising the minimum version.

## Owed by the wiring step (not Task 14): the swipe back (ruling I54)

Task 12B's `SwipeBack` gate was removed: the simulator's edge drag never popped a pushed screen with the system bar
hidden. The wiring step (real history, saved conversation and settings pushed) brings the edge swipe back with a
design that a UI test can prove — for example keeping the system navigation bar present but empty and transparent
instead of hidden, or one delegate owned by one long-lived object — and a UI test that is green. Which edge the swipe
uses in this right-to-left app is then checked on the phone.

## Added after Task 11's review (device pass)

- **The fix sheet and the keyboard**, in the facing layout and in handheld: tap "أكتبها بنفسي" — the field and its
  confirm button stay above the keyboard, the field keeps the focus, the sheet does not flip; with large text the
  sheet scrolls by a finger and "الكلمة صحيحة" can be reached. (The UI test proves the focus and the layout; whether
  the simulator showed a software keyboard is not recorded.)
- **A long sheet scrolls by a real finger** (the sheet's background now takes taps so that a tap on it does not close
  the sheet).
- **VoiceOver on a sheet**: no unnamed element on the sheet's background; the escape gesture closes it.
- **VoiceOver on a handheld exchange**: reading order (speaker, text, translation), the fix action, the replay
  button as its own element.
- **VoiceOver hold on a talk button**, then open history and return: the button must read "hold" again (I56).
- **Two fingers on the two talk buttons**: only the first is taken. **Hold timing** against the engine.
- **The status bar in handheld**: light content over the all-Ink screen; dark content again in the facing layout.

## Added after the wiring step (Task 13C; device pass)

- **The swipe back with a finger** (ruling I57: the plain form ships): from history, from a saved conversation and
  from settings, a drag from the **right** edge of the screen returns one screen; the screen leaves when the finger
  lifts after about a quarter of the width, not with the finger. Try it with the phone in Arabic and in English (the
  edge is the right one in both). On the conversation screen (the root) the same drag does nothing and nothing
  freezes. Ask the owner whether it feels natural; if not, the interactive form (the system's own recogniser, which
  sits on the right edge in this app) is one Mac run away.
- **The swipe does not fight other gestures**: a history row's swipe-to-delete still works; a vertical scroll that
  starts at the very right edge still scrolls (other pans wait for the edge recogniser to fail).
- **History on the device**: a conversation is saved, survives quitting the app, shows in history, opens, and
  "Continue" returns to the conversation with it; delete one and "delete all" empty the conversation screen too.
- **A saved conversation's replay** through the speaker: silenced at once by the back button, the swipe, Continue and
  by leaving the app; the conversation takes the audio back afterwards; a replay tap after returning to the app
  plays again.
- **VoiceOver**: the fix sheet's progress row says the system's own words (its Arabic when the phone is in Arabic);
  a hold of a talk button by VoiceOver is released when a screen is pushed or the app leaves the front.
- **The store that cannot be opened** cannot be provoked on a healthy phone: by reading and the fallback test only.

## The owner's first words from the phone (build 2, 2026-12-17)

- **The voices.** The owner tried the app and asks for: more than one speaker to choose from, men and women, each
  fully native in its language — "the Turkish speaker was clearly not Turkish". Cause found by the controller: the
  deployed engine has two voices only (`VOICE_CALM_ID`, `VOICE_CLEAR_ID` in `deploy/vps/engine.env`, marked there as
  placeholders "until the owner chooses them"), and the same two serve every language, so Turkish is spoken by a
  voice that is not a Turkish speaker's. Not an iOS defect: an engine and design change (per-language native voices;
  a wider choice in Settings), being designed with the owner apart from this plan.
- **Settings shows an empty page**: expected in build 2 (the placeholder); the wiring step (Task 13C) puts the real
  screen there in build 3.
- The conversation itself worked on the phone (the owner heard the Turkish voice), so the address, the password and
  the audio path are right on a real device.

## Added from the final whole-branch review (device pass)

- Replay the lines of a saved conversation for three minutes without a pause of a minute: no line is cut in the
  middle (ruling I60).
- Raise the volume from Control Center while a translation is being spoken: today that cuts the sentence and
  pauses listening until the reader returns (ruling I61) — does the owner accept it?
- After a full-screen call and after Siri, the conversation listens again without a tap; after more than a minute
  in the background it does not fall into "paused" a moment after returning.
- Hold a talk button while the phone is in airplane mode: does the button look held although nothing is recorded?
- Continue the longest saved conversation and watch typing in search, scrolling and the delay of speech.
- The loudness of the translation from the loudspeaker; the keyboard's colour under the dark half.
- Which iOS version the owner's phone runs (ruling I64: the app claims iOS 17, proved only on 26.5 so far).
- Check 2 of the plan (median delays) cannot come from a TestFlight build (no timing log in Release): from the
  engine's log if it holds the timings, otherwise recorded as not done.
