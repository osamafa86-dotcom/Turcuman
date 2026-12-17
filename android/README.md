# Tercüman for Android

Two Gradle modules: `:core` (plain Kotlin, no Android) and `:app` (the Android app, Jetpack Compose).
`:core` tests read `protocol/` and `design/` from the repository root.

## Install the Android SDK

JDK 17 or newer. The command-line tools go to `/opt/android-sdk`:

```
curl -fsSLO https://dl.google.com/android/repository/commandlinetools-linux-17093898_latest.zip
mkdir -p /opt/android-sdk/cmdline-tools
unzip -q commandlinetools-linux-17093898_latest.zip -d /opt/android-sdk/cmdline-tools
mv /opt/android-sdk/cmdline-tools/cmdline-tools /opt/android-sdk/cmdline-tools/latest
export ANDROID_HOME=/opt/android-sdk
yes | /opt/android-sdk/cmdline-tools/latest/bin/sdkmanager --licenses
/opt/android-sdk/cmdline-tools/latest/bin/sdkmanager "platform-tools" "platforms;android-37.2" "build-tools;37.0.0"
```

Then tell Gradle where the SDK is, in `android/local.properties` (git-ignored):

```
sdk.dir=/opt/android-sdk
```

## Build and test

```
cd android
./gradlew :core:test :app:testDebugUnitTest :app:verifyRoborazziDebug :app:assembleDebug
```

The debug APK is `app/build/outputs/apk/debug/app-debug.apk`. CI (`.github/workflows/android.yml`) runs the same
line, then builds the release APK and bundle (below) to prove them, R8 included. This repository is public, so its CI
holds no secret and publishes no installable file: no APK or bundle is uploaded from it, and no build made there has
an engine address or an app password. An installable build comes from the owner's release pipeline ("Release
builds").

## Engine address and token

`ENGINE_URL` and `APP_TOKEN` are read at build time from `android/local.properties` (git-ignored), or else from
environment variables of the same names, and are compiled into the app. When neither is set they are empty strings,
and the app shows its "disconnected" caption. For a debug build on your own phone, either run the script of the next
section or add the two lines yourself:

```
ENGINE_URL=wss://<host>/v1/session
APP_TOKEN=<the app password>
```

Anyone who holds an APK can read the token from it. This is accepted for v1: the design uses one shared token. To
change the token, change it on the engine and rebuild the app.

## Release builds

Release builds are made by the owner's release pipeline, not by this repository's workflow. In `android/` of a
checkout of this repository, on a machine with JDK 17 or newer and the Android SDK of "Install the Android SDK",
it:

1. runs `bash ci/prepare-release.sh` with two environment variables:
   - `TERCUMAN_ENGINE_HOST`: the engine's host name. One leading `https://` or `wss://` (in any letter case) and one
     trailing `/` are dropped; any other scheme, a path, a port, a user part or a space is an error.
   - `TERCUMAN_APP_TOKEN`: the app password, made of ASCII letters, digits and the symbols `- _ . ~ ! @ % ^ * + = , : ?`
     only. Anything else is refused (among them `/`, `$`, `\`, `;`, `#`, quotes, brackets, spaces and every non-ASCII
     character). A standard base64 token can contain `/` and must not be used; hex or base64url can.

   The script writes `ENGINE_URL` (`wss://<host>/v1/session`) and `APP_TOKEN` into `local.properties`, keeping its
   other lines (`sdk.dir`), in the form `java.util.Properties` reads back unchanged: `ci/prepare-release-tests.sh`
   loads the written file with that call, for a token made of every allowed symbol. It stops with a message that
   names the variable and the kind of problem when a value is missing or breaks the rules, never the rejected value;
   it prints the accepted host and never the token; it turns off command tracing inherited from its caller; it
   installs nothing and commits nothing;
2. runs `./gradlew :app:bundleRelease` (and `:app:assembleRelease` for an APK) with four more variables, whose names
   are fixed by the store pipeline:

   | Variable | Meaning |
   | --- | --- |
   | `APP_VERSION_CODE` | the `versionCode`, a whole number of 1 or more; 1 when unset (`versionName` is `1.0.0`) |
   | `APP_KEYSTORE` | the path of the keystore file (absolute, or relative to `android/`); when unset the release build is left unsigned and still builds |
   | `APP_KEYSTORE_PASSWORD` | the password of the store and of the key |
   | `APP_KEY_ALIAS` | the key's alias; `upload` when unset |

3. uploads `app/build/outputs/bundle/release/app-release.aab` to Google Play's internal testing. That pipeline is
   not set up yet; `docs/reports/android-device-pass.md` says what waits for it.

No keystore, password or token is ever written to a file of this repository. The release build shrinks and
obfuscates the code and the resources with R8 (`app/proguard-rules.pro`); `kotlinx.serialization`, Room, DataStore
and OkHttp ship their own consumer rules, so the file holds no rule of its own.

## What the release build proves, and what it does not

`ci/check-release.py` (run by the workflow's `release` job after each of two release builds, and usable by hand
after `./gradlew :app:assembleRelease`) checks the release APK with `apkanalyzer`, run from `android/`:

```
python3 ci/check-release.py app/build/outputs/apk/release/app-release-unsigned.apk \
  app/build/outputs/mapping/release/mapping.txt \
  app/build/generated/source/buildConfig/release/org/emdatra/tercuman/BuildConfig.java --expect-empty
```

- The merged manifest asks for exactly `INTERNET`, `RECORD_AUDIO` and `MODIFY_AUDIO_SETTINGS`, plus androidx's own
  signature permission `org.emdatra.tercuman.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`; it has no `debuggable`,
  `allowBackup="false"`, version name `1.0.0`, a label and an icon.
- The release dex, with R8's names restored from `mapping.txt`, holds the serializer of every `ClientMsg` and
  `ServerMsg` message, the Room database and its generated classes, the DataStore classes and OkHttp's WebSocket.
- Built without the two values, `BuildConfig` holds two empty strings (`--expect-empty`); built with the output of
  `ci/prepare-release.sh` for a placeholder host and a placeholder token made of every allowed symbol, it holds
  exactly that address and that token (`--engine-url=... --token=...`), and the dex holds each as a whole string.

This does not launch the release app: no phone or emulator is reachable from the machines that build it, so that the
release APK starts, connects and works with R8 on is proved only by the device pass.

## The launcher label and icon

The launcher label is `app.name` of `design/strings.json`, generated at build time into the string `app_name`
(`app/build.gradle.kts`); the name is typed nowhere else. The icon is an adaptive icon: `ic_launcher_background`
(the colour of `design/brand/app-icon.svg`), `ic_launcher_foreground` (its three glyphs; the SVG's 240-unit square is mapped onto the 72 dp window a launcher shows, so the glyph is 53.6% of it, as in the SVG) and
`ic_launcher_monochrome` (`design/brand/symbol.svg`, for themed icons), in `app/src/main/res/drawable/`, put together
by `res/mipmap-anydpi-v26/`. `LauncherIconTest` holds them equal to the two SVG files and records the layers
composed as `app/src/test/snapshots/icon/launcher_layers.png`.
