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

The debug APK is `app/build/outputs/apk/debug/app-debug.apk`. CI (`.github/workflows/android.yml`) runs the
same line and uploads the APK as the artifact `tercuman-debug-apk`.

## Engine address and token

`ENGINE_URL` and `APP_TOKEN` are read at build time from `android/local.properties`, or else from environment
variables of the same names, and are compiled into the APK. When neither is set they are empty strings, so CI
builds without them.

Anyone who holds an APK can read the token from it. This is accepted for v1: the design uses one shared
token. To change the token, change it on the engine and rebuild the app.
