# Tercüman for iPhone

What is here:

- `TercumanCore/` is a Swift package with the app's logic. It imports Foundation only, so it builds and
  tests on Linux as well as on a Mac. Its tests read the shared fixtures in `protocol/` and the design
  files in `design/` from the repository.
- `App/` is the SwiftUI app and `AppTests/` its tests. They need a Mac with Xcode.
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
- `AppIcon.appiconset/AppIcon.png` is `design/brand/app-icon.svg` drawn at 1024 by 1024 pixels with the whole
  square filled in the icon's background colour `#0B1423` and no alpha channel: iOS rounds the corners itself.

Snapshot tests draw through `AppTests/Snapshot.swift` and keep their images in `AppTests/__Snapshots__/`.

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
no port. The token must use only letters, digits, `-` and `_` (hex or base64url, for example), with no
`/`, `$`, quotes or spaces. A standard base64 token can contain `/` (and `//`) and must not be used.

The token is compiled into the app, so anyone who holds a build can read it. This is accepted for
version 1, where every install shares one token. To change the token, change it on the engine, then
rebuild the app with the new value.
