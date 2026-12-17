# Tercüman for iPhone

What is here:

- `TercumanCore/` is a Swift package with the app's logic. It imports Foundation only, so it builds and
  tests on Linux as well as on a Mac. Its tests read the shared fixtures in `protocol/` and the design
  files in `design/` from the repository.
- `App/` is the SwiftUI app and `AppTests/` its tests. They need a Mac with Xcode.
- `UITests/` holds the UI tests (`TercumanUITests`), which drive the app in the simulator through the debug-only
  launch arguments below. They need a Mac with Xcode too.
- `ci/` holds `prepare-release.sh`, which readies a checkout for a Release archive (see "Release builds"), and
  `prepare-release-tests.sh`, its tests.
- `project.yml` describes the Xcode project for [XcodeGen](https://github.com/yonaskolb/XcodeGen).
  The generated `Tercuman.xcodeproj` is not committed.
- `Config/Base.xcconfig` is the build settings file; `Secrets.example.xcconfig` shows the two secret
  build values the app needs.
- `Package.resolved` pins every Swift package the project uses, the indirect ones included.

## Testing the core (Linux or macOS)

With Swift 6.3 on `PATH` (the Swift that Xcode 26.6 ships; the Linux job in the workflow uses the same),
from the repository root:

```sh
swift test --package-path ios/TercumanCore
```

## Generating and testing the app (macOS)

With Xcode and XcodeGen 2.49.1 installed:

```sh
cd ios
xcodegen generate
mkdir -p Tercuman.xcodeproj/project.xcworkspace/xcshareddata/swiftpm
cp Package.resolved Tercuman.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/
xcodebuild -resolvePackageDependencies -project Tercuman.xcodeproj -scheme Tercuman \
  -onlyUsePackageVersionsFromResolvedFile
xcodebuild test -project Tercuman.xcodeproj -scheme Tercuman \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5'
```

The `ios` workflow in `.github/workflows/ios.yml` runs the same steps on GitHub's macOS runners. To change
a package version, change `project.yml`, resolve without `-onlyUsePackageVersionsFromResolvedFile`, and
commit the new `Package.resolved` from the generated project.

## The theme's resources

`App/UI/Theme/` holds the colours, spacing, radii and type of `design/tokens.json` (the tests in
`AppTests/ThemeParityTests.swift` hold them equal to the file) and the icon view. Its resources are in
`App/Resources/`:

- `ReadexPro.ttf` is the variable font from Google Fonts (`ofl/readexpro/ReadexPro[HEXP,wght].ttf` in
  github.com/google/fonts; sha256 `268bba7e1e8f3b14d798b3fb0e40ebaa3fc39308c9ac0020e2faf6df181cc30e`), with its
  licence `OFL.txt`. `Info.plist` lists it under `UIAppFonts`.
- `Assets.xcassets` has one template vector image per icon of `design/icons/`, under the same name. Each is the
  design file with `currentColor` written as black, for example
  `sed 's/currentColor/#000000/g' ../design/icons/mic.svg > App/Resources/Assets.xcassets/mic.imageset/mic.svg`.
- The two wordmarks of `design/brand/` (`wordmark-ar.svg`, `wordmark-latin.svg`), drawn on Welcome in the colours
  of the surrounding theme, are three template vector images each, of the design file's canvas: `<name>-letters`
  (its `#0B1423` paths), `<name>-me` (`#E4472B`) and `<name>-guest` (`#0FA596`), each path's fill written as black.
  `AppTests/OnboardingTests.swift` holds them equal to the design files.
- `AppIcon.appiconset/AppIcon.png` is `design/brand/app-icon.svg` drawn at 1024 by 1024 pixels with the whole
  square filled in the icon's background colour `#0B1423` and no alpha channel: iOS rounds the corners itself.

Snapshot tests draw through `AppTests/Snapshot.swift` and keep their images in `AppTests/__Snapshots__/`.

## The UI tests' launch arguments (Debug only)

The UI tests start the app with launch arguments that `App/Debug/` reads. That code is compiled only in Debug
builds (`#if DEBUG`), so a Release app knows none of these arguments:

- `--ui-test-conversation`: the conversation screen fed with a fixed state, with no socket, no microphone and no
  audio session (`UITestLaunch`).
- `--ui-test-ptt`: with `--ui-test-conversation`, that state in push-to-talk mode.
- `--ui-test-fix`: with `--ui-test-conversation`, the fix sheet of the owner's flagged word open.
- `--ui-test-navigation`: the app's real navigation with no container, as on a first launch, over a microphone
  permission that is never granted, settings in memory and an empty history (`UITestNavigationLaunch`).
- `--ui-test-seeded`: with `--ui-test-navigation`, onboarded, the permission granted, and two saved conversations
  in a history store in memory, so that history, a saved conversation and settings can be walked.

The workflow's Release archive check (on scratch branches) searches every file of the archived app for
`--ui-test-` and fails if one is found; as a control, the same search must find the arguments in the Debug build.

## The build values

The app reads three values from its `Info.plist`: `EngineHost` (the engine's host name, with no scheme or
path), `EnginePath` (`/v1/session`, committed in `Config/Base.xcconfig`) and `AppToken`. The app builds
the `wss://` address itself from the host and the path. The values come from the build settings
`ENGINE_HOST`, `ENGINE_PATH` and `APP_TOKEN`. `Config/Base.xcconfig` sets the host and the token to
nothing and includes
`ios/Secrets.xcconfig` when that file exists. To build an app that can connect, copy
`Secrets.example.xcconfig` to `Secrets.xcconfig`, put in the real values and generate the project again.
`Secrets.xcconfig` is git-ignored; never commit it. Without it the project still builds, with the host
and the token empty.

An xcconfig file is not plain text, and it changes some values without any error:

- It cuts a value at `//`: everything from there on is taken as a comment.
- It expands `$(NAME)`, `${NAME}` and `$NAME` as references to other build settings.
- It drops spaces at the start and the end of a value.

So the host must be a bare host name: letters, digits, `.` and `-` only, with no `wss://`, no path and
no port. The token must use only ASCII letters, digits and the symbols `- _ . ~ ! @ % ^ * + = , : ?`: the
characters the workflow's archive check proves to reach the app unchanged (its placeholder token holds each of
them, with symbols at both ends, and must come out of the archived app exactly). Anything else is refused by
`ci/prepare-release.sh`, among them `/`, `$`, `\`, `;`, `#`, quotes, brackets, spaces and every non-ASCII
character. A standard base64 token can contain `/` and must not be used; hex or base64url can.

The token is compiled into the app, so anyone who holds a build can read it. This is accepted for
version 1, where every install shares one token. To change the token, change it on the engine, then
rebuild the app with the new value.

## Release builds

TestFlight builds are made by the owner's release pipeline, not from this repository's workflow. On its own Mac
runner, in `ios/` of a checkout of this repository, it:

1. runs `bash ci/prepare-release.sh` with `TERCUMAN_ENGINE_HOST` (the engine's host name) and `TERCUMAN_APP_TOKEN`
   (the app password) in the environment, after fetching XcodeGen 2.49.1 by version, checking its checksum and
   putting it first on `PATH`. The script writes `Secrets.xcconfig` from those two values, runs `xcodegen generate`
   (it installs nothing itself) and copies `Package.resolved` into the generated project. It stops with a message when a value is missing or breaks the rules of "The build values"
   above (a leading `https://` or `wss://`, in any letter case, and a trailing `/` on the host are dropped). It
   prints the accepted host and never the token; an error message names the variable and the kind of problem,
   never the rejected value. It turns off command tracing inherited from its caller;
2. archives the scheme `Tercuman` in the Release configuration for `generic/platform=iOS`, passing
   `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` (the Info.plist's `CFBundleShortVersionString` and
   `CFBundleVersion`) on the command line;
3. exports and uploads it, signed with the distribution certificate and the provisioning profile
   `Tercuman AppStore CI`.

`project.yml` signs the Release configuration of the app manually with that profile (`Apple Distribution`, team
`Y4R9ZHWK9Y`); Debug and the simulator builds are not signed. `ci/prepare-release-tests.sh` tests the script with
a stub `xcodegen` (the workflow's Linux job runs it). On a scratch branch the workflow also runs the script with
placeholder values and archives the Release configuration with signing turned off, and writes what it found to
`archive.txt` in the results.

`App/PrivacyInfo.xcprivacy` is the app's privacy manifest: no tracking; `UserDefaults` read and written by the app
itself (reason `CA92.1`); audio collected for the app's function (it is sent to the engine to be translated), not
linked to the user and not used for tracking.
