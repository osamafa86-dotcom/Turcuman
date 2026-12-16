# Tercüman for iPhone

What is here:

- `TercumanCore/` is a Swift package with the app's logic. It imports Foundation only, so it builds and
  tests on Linux as well as on a Mac. Its tests read the shared fixtures in `protocol/` and the design
  files in `design/` from the repository.
- `App/` is the SwiftUI app and `AppTests/` its tests. They need a Mac with Xcode.
- `project.yml` describes the Xcode project for [XcodeGen](https://github.com/yonaskolb/XcodeGen).
  The generated `Tercuman.xcodeproj` is not committed.
- `Config/Base.xcconfig` holds the build settings files; `Secrets.example.xcconfig` shows the two build
  values the app needs.

## Testing the core (Linux or macOS)

With a Swift 6 toolchain on `PATH`, from the repository root:

```sh
swift test --package-path ios/TercumanCore
```

## Generating and testing the app (macOS)

With Xcode and XcodeGen 2.49.1 installed:

```sh
cd ios
xcodegen generate
xcodebuild test -project Tercuman.xcodeproj -scheme Tercuman \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5'
```

The `ios` workflow in `.github/workflows/ios.yml` runs the same steps on GitHub's macOS runners.

## The two build values

The app reads two values from its `Info.plist`: `EngineHost` (the engine's host name, with no scheme or
path; the app builds the `wss://` address itself) and `AppToken`. They come from the build settings
`ENGINE_HOST` and `APP_TOKEN`. `Config/Base.xcconfig` sets both to nothing and includes
`ios/Secrets.xcconfig` when that file exists. To build an app that can connect, copy
`Secrets.example.xcconfig` to `Secrets.xcconfig`, put in the real values and generate the project again.
`Secrets.xcconfig` is git-ignored; never commit it. Without it the project still builds, with both values
empty.

The token is compiled into the app, so anyone who holds a build can read it. This is accepted for
version 1, where every install shares one token. To change the token, change it on the engine, then
rebuild the app with the new value.
