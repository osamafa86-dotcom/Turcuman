# Android device pass

The checks that need a real phone, written in advance. Every result line below reads "waiting for the owner's phone":
nothing here has been run, because no phone, no emulator and no engine could be reached while the app was built. The
code and its tests run on a computer; what a phone does with them is what this document is for.

## How the build reaches a phone

An installable build does not come from this repository's CI: the repository is public, so its CI holds no secret
and uploads no APK or bundle (ruling A72). The build reaches a phone through the owner's release pipeline (another
repository), which builds `android/` of this repository with the engine's address and the app password from its own
secrets (`bash ci/prepare-release.sh`, then `:app:bundleRelease` signed with the pipeline's key; `android/README.md`,
"Release builds") and uploads the bundle to Google Play's internal testing. That pipeline is not set up yet, so no
check below has a build to run on.

Until it is, a phone on a cable can run a debug build made on a computer with the Android SDK: put `ENGINE_URL` and
`APP_TOKEN` in `android/local.properties` (`android/README.md`, "Engine address and token"), run
`./gradlew :app:installDebug` with the phone's USB debugging on. Only the debug build logs the timing lines of check
2. A release build from Google Play proves the other checks and, above all, that R8 left the app working: the release
APK has never been started (`android/README.md`, "What the release build proves, and what it does not").

## Before you start

- A phone on Android 8 or newer (say which version; Android 11 and 12 and 13 or newer each matter below). Phones only,
  portrait.
- The engine running at the address the build was given, and its app password.
- Two people for the checks that need a second voice, and a Bluetooth headset for check 5.
- Write each result under its "Result" line, with the phone's make and Android version once at the top of your notes.

## The eight checks

### 1. A two-minute Arabic and Turkish conversation, phone flat on a table

- **Do:** Open a conversation with `ar` as your language and `tr` as the guest's. Put the phone flat on a table at normal speaking distance. Talk in Arabic, then have someone answer in Turkish, for two minutes in all.
- **Must see:** Both texts appear on both halves; both translations are spoken aloud; and the phone never translates its own spoken translation back (no echo: no line that you did not say, no loop).
- Result: waiting for the owner's phone.

### 2. Delay from end of speech to first translated word and to first sound

- **Do:** Use a debug build on a phone connected by cable (the release build does not log timings; see "Reading the timing lines" below). Hold the conversation of check 1 and keep the `adb logcat` output of at least ten exchanges.
- **Must see:** The median of `firstText - endpoint` and the median of `firstAudio - endpoint`, in milliseconds, written in the result line with the number of exchanges they come from.
- Result: waiting for the owner's phone.

### 3. Airplane mode on and off in the middle of a sentence

- **Do:** Start a sentence, switch airplane mode on before you finish it, wait ten seconds, switch it off.
- **Must see:** Both halves show the offline caption; the lines already on screen stay; the half-finished line disappears; the app reconnects by itself after airplane mode ends; no line is shown twice.
- Result: waiting for the owner's phone.

### 4. An incoming call in the middle of the conversation

- **Do:** Have someone call the phone during a conversation. Once let it ring and reject it, once answer it and hang up.
- **Must see:** The session pauses (the seam shows Paused) as soon as the call comes in; the microphone indicator goes off. In both cases, rejected and answered, listening resumes by itself once the call has ended, with no tap on the seam: the seam leaves Paused, the microphone indicator comes back, and the conversation goes on with both microphone and sound working. The exception is a conversation you had paused yourself before the call: that one stays paused. (A tap made during the call is covered by item 4 of the Task 9 list.)
- Result: waiting for the owner's phone.

### 5. A Bluetooth headset connected and disconnected in the middle of the conversation

- **Do:** Connect a Bluetooth headset during a conversation, resume, talk and listen through it. Then switch it off.
- **Must see:** Connecting pauses the session; after a resume the sound goes to the headset and your voice comes from its microphone. Switching it off pauses the session again, and after a resume the loudspeaker is used.
- Result: waiting for the owner's phone.

### 6. Home button, screen lock and force-stop in the middle of the conversation

- **Do:** In a conversation, once press Home, once lock the screen, once force-stop the app from Settings. Each time wait a minute, then open the app again.
- **Must see:** The microphone indicator goes off at once in each case. After Home and after the lock the conversation screen is back and listening again by itself (unless you had paused it before). After the force-stop the conversation so far is in the history.
- Result: waiting for the owner's phone.

### 7. Push-to-talk in a noisy place

- **Do:** Switch to push-to-talk and hold the talk button while speaking in a noisy place (a street, a cafe).
- **Must see:** Only what you say while the button is held is translated; the noise around you is not; the held button's state is clear on the screen.
- Result: waiting for the owner's phone.

### 8. TalkBack on, and the system font scale at 1.3

- **Do:** Turn TalkBack on and carry out a full exchange with it. Then turn TalkBack off, set the system font size to the scale that matches 1.3, and look at every screen.
- **Must see:** With TalkBack, a full exchange can be followed: each pane, each line, the speaker, the status and the controls are announced in an order that makes sense. At 1.3 nothing is clipped or overlapping on any screen, and older lines fade and leave room.
- Result: waiting for the owner's phone.

## Reading the timing lines (check 2)

The debug build writes one line for each translated sentence, with the tag `tercuman.timing` and numbers only: nothing
that was said is logged. With the phone on a cable:

```
adb logcat -s tercuman.timing
```

A line looks like `endpoint=<ms> final=<ms> firstText=<ms> firstAudio=<ms>` (`firstAudio` is `null` when the
sentence had no sound, for example with speech turned off). The two delays of check 2 are
`firstText - endpoint` and `firstAudio - endpoint`, for each line. Collect the lines of at least ten exchanges, work
out both delays for each, and write the median of each, in milliseconds, in the result line.

## Proved only on a device

These lists come from the reports of the tasks that built each part, plus the questions their reviews left open. They
are the behaviours that no test on a computer can show. Each item has its own result line.

### Audio, routing and interruptions (Task 8)

1. `AudioRecord(VOICE_COMMUNICATION, 16 kHz mono 16-bit)` initialises and records on the phone. `AcousticEchoCanceler` and `NoiseSuppressor` attach and actually cancel the translation that is playing from the loudspeaker (no self-transcription of the spoken translation).
   - Result: waiting for the owner's phone.
2. `record.stop()` really ends a blocked `read` promptly, and `stop()` leaves no stuck `AudioRecord`: the mic indicator goes off and the next `start` succeeds. This includes after a call or after another app took the mic.
   - Result: waiting for the owner's phone.
3. What `read` returns when the input device goes away: an error, or reads that give nothing for about a second, end capture, and the conversation is held with the seam showing Paused until a tap (or until the screen is shown again). With an app that silences the mic (Android 10+ concurrent capture), you get silent frames, not an error.
   - Result: waiting for the owner's phone.
4. `AudioTrack` (stream mode, `USAGE_VOICE_COMMUNICATION`, 24 kHz) plays with no gaps between chunks and no clicks. `WRITE_NON_BLOCKING` plus the 10 ms sleep keeps it fed.
   - Result: waiting for the owner's phone.
5. `playbackHeadPosition` reaches exactly the total frames written once the queue drains, so `Ended` is sent at the true end of the audio and not too late or never.
   - Result: waiting for the owner's phone.
6. After `pause(); flush(); play()`, `playbackHeadPosition` restarts from 0 at once, as `PcmSink.framesPlayed`'s contract assumes. If it reset late or kept counting, `Started` and `Ended` after a `revised` stop would be mistimed.
   - Result: waiting for the owner's phone.
7. Timing of the `playback started` and `ended` reports against what is really heard: up to 20 ms of polling delay plus the device's output latency. This matters for the engine's echo guard.
   - Result: waiting for the owner's phone.
8. `MODE_IN_COMMUNICATION` with `setCommunicationDevice` (API 31+) sends audio to the loudspeaker with no headset, to a wired or USB headset when one is plugged in, and to a Bluetooth headset (SCO or BLE). `release()` restores normal media routing.
   - Result: waiting for the owner's phone.
9. Below API 31 (only phones on Android 8 to 11): `isSpeakerphoneOn`, and `startBluetoothSco` with `isBluetoothScoOn` for a Bluetooth headset. SCO start is asynchronous and not awaited. None of this ran in tests, which run on API 37.
   - Result: waiting for the owner's phone.
10. Focus behaviour: an incoming call (answered or rejected), a voice assistant, and another app playing music or video each produce the expected `LOSS` or `LOSS_TRANSIENT`, so the session pauses. The `GAIN` after a call or assistant produces `Ended`, so the session resumes. A notification sound only ducks and does not pause.
   - Result: waiting for the owner's phone.
11. Unplugging a wired headset or turning off a Bluetooth headset sends `ACTION_AUDIO_BECOMING_NOISY` to the receiver registered with `RECEIVER_NOT_EXPORTED`. On resume (`acquire()` again) the loudspeaker is used.
   - Result: waiting for the owner's phone.
12. `AudioTrack` re-creation after `stopAll()` (pause or resume) picks up the current communication route.
   - Result: waiting for the owner's phone.
13. A wired, USB or Bluetooth headset connecting mid-conversation pauses the session at once (the seam shows Paused), and resume plays and records through it. Devices already connected when the conversation opens do not pause it. Connecting an A2DP-only speaker or HDMI does not pause it.
   - Result: waiting for the owner's phone.
14. After a permanent interruption (another app takes audio for good, a headset is unplugged or connected), the phone leaves communication mode at once: the other app's audio plays normally and not through the voice-call path. After a call (transient), the session resumes by itself when the call ends.
   - Result: waiting for the owner's phone.
15. Below API 31, a Bluetooth headset with SCO: audio actually reaches the headset after `startBluetoothSco` (asynchronous). Robolectric only checks the flags.
   - Result: waiting for the owner's phone.
16. Entering `MODE_IN_COMMUNICATION`, `setCommunicationDevice(SCO/BLE)` or `startBluetoothSco` must not itself announce a new headset-type device (for example a Bluetooth headset's SCO or LE-audio *input* that appears only in call mode). If it does, every `acquire()` is followed by a pause: a pause loop. Check that no new headset-type *output* appears.
   - Result: waiting for the owner's phone.
17. An utterance shorter than the track's start threshold must still play, and so must the remainder rewritten after a flush. The default threshold is the buffer capacity, at least 200 ms. If it does not play, its `Started` and `Ended` never come until more audio is written.
   - Result: waiting for the owner's phone.
18. `AudioTrack.write` returning `ERROR_DEAD_OBJECT` (an audioserver restart, some route changes) silences the player until the next start of audio.
   - Result: waiting for the owner's phone.
19. No audible repeat at the rewrite after a `revised` stop.
   - Result: waiting for the owner's phone.

### Session, storage and the real connection (Task 9)

1. The real WebSocket to the deployed engine: TLS, headers through any proxy, the 20 s pings keeping a quiet connection open, and the 10 s connect timeout on a dead network.
   - Result: waiting for the owner's phone.
2. The main-thread ordering of the session under load (`Dispatchers.Main.immediate` plus the main-thread executor).
   - Result: waiting for the owner's phone.
3. DataStore on disk across process death: the install id must survive and must not be generated again.
   - Result: waiting for the owner's phone.
4. Interruption, resume and ended flows with the real audio route and microphone. In particular: a tap to resume during a phone call (focus is refused, the session stays held with no microphone, and a tap made during the call does not resume it; listening resumes when the call ends, or by a tap after it), and a Bluetooth connect followed by a tap.
   - Result: waiting for the owner's phone.
5. That `strings.json` is found at run time, in the release build with R8 as well as the debug build (that the file is in the release APK is checked by `ci/check-release.py`).
   - Result: waiting for the owner's phone.

### The conversation screen (Task 10)

1. With real system bars: the seam sits at the centre of the safe area, the two halves have equal height, and the owner's newest line clears the gesture bar.
   - Result: waiting for the owner's phone.
2. `keepScreenOn` in practice (the screen stays on during a conversation and may sleep afterwards), and the conversation's start and stop through the navigation entry.
   - Result: waiting for the owner's phone.
3. With TalkBack on: the order in which the guest's rotated half is read (Compose orders by on-screen position, so it is read from its newest line down to its controls, the reverse of the guest's own order), how the two pane titles are announced, that the `\n` between the speaker and the line is read as a pause, and the fix-a-word action menu.
   - Result: waiting for the owner's phone.
4. The Off seam in push-to-talk mode and while reconnecting is skipped by TalkBack.
   - Result: waiting for the owner's phone.
5. Scrolling feel: the list jumps back to the newest line on every new line, even if the reader had scrolled back. Say whether that is acceptable.
   - Result: waiting for the owner's phone.

### The fix sheet, handheld mode and touch (Task 11)

1. The real keyboard over the typed-word field of the fix sheet, in the facing layout and in handheld: the field, its confirm button and «الكلمة صحيحة» stay reachable (ruling A57 made the sheet scroll and set `adjustResize`). In facing mode the keyboard takes room from both halves, the guest's included; on a short phone the guest half becomes small while the owner types: say whether that is acceptable.
   - Result: waiting for the owner's phone.
2. TalkBack on a handheld exchange: the speaker and the stored text are read as one item, the "fix a word" action is offered and opens the sheet.
   - Result: waiting for the owner's phone.
3. Two fingers on the two talk buttons at once.
   - Result: waiting for the owner's phone.
4. The system back gesture, with its predictive animation, closing a sheet.
   - Result: waiting for the owner's phone.
5. Hold timing and haptics on a real touch screen.
   - Result: waiting for the owner's phone.
6. Scrolling a sheet by finger under its handle.
   - Result: waiting for the owner's phone.

### System bars and the microphone permission (Task 12)

1. In both system settings (light and dark): the clock and the status icons are readable on Welcome, on the facing conversation, in handheld mode, on the microphone screen, in history and in settings; the gesture bar is visible on each. The bar colours are still right after a theme change while a screen is open; the frame drawn during the navigation cross-fade is acceptable.
   - Result: waiting for the owner's phone.
2. "Not now" on the microphone screen, then the conversation's place shows the microphone screen with history and settings reachable.
   - Result: waiting for the owner's phone.
3. Microphone permission (ruling A63): dismiss the system dialog once, and the button still asks; refuse twice, and the next tap opens this app's system settings page; reset the permission in Settings to "ask every time", and the next tap asks again.
   - Result: waiting for the owner's phone.
4. The signal behind that rule: the app decides "the system showed its dialog" from the activity being paused between the request and the answer. On Android 11 or newer, after two refusals a third tap on the microphone button must open this app's settings page at that same tap. If it does not (the system paused the activity without drawing a dialog), the signal is wrong and needs another one, for example the time between request and answer.
   - Result: waiting for the owner's phone.
5. Revoking the microphone permission in Settings while the app is open: the system ends the process and the app, opened again, shows the microphone screen without a crash.
   - Result: waiting for the owner's phone.

### History, saved conversations and settings (Task 13)

1. The Room file on a real device: the first open, the schema, and a save while the app is killed.
   - Result: waiting for the owner's phone.
2. Opening a conversation with a saved id waits for one Room query before resuming: a few milliseconds in which the screen shows the conversation not yet listening. Say whether anything is visible.
   - Result: waiting for the owner's phone.
3. Continuing a saved conversation, and its replay session against the real engine: the hello age, the 60 s stop, the hand-over of the slot to the conversation, the route's focus and the player when the conversation comes back.
   - Result: waiting for the owner's phone.
4. The search field above the keyboard in history, with edge-to-edge and `adjustResize`.
   - Result: waiting for the owner's phone.
5. The history swipe's feel in both directions: a drag to the right deletes (threshold 96 dp, no fling) and a drag to the left does nothing; its interplay with the list's vertical scroll and with the system back gesture at the screen's edge.
   - Result: waiting for the owner's phone.
6. Restoring a saved conversation's screen after real process death (the `saved/<id>` destination restored by Android).
   - Result: waiting for the owner's phone.
7. Arabic day and month names from the phone's own calendar data (Android's ICU), against the goldens, which use the JVM's data through Robolectric.
   - Result: waiting for the owner's phone.
8. The share sheet and the clipboard's own UI (Android 13 and newer show a copy confirmation of their own).
   - Result: waiting for the owner's phone.
9. The shut-down of a replay on a real background and screen lock.
   - Result: waiting for the owner's phone.

### Phone numbers read by TalkBack (Task 7b)

1. With TalkBack on, a line holding a phone number is read with no extra sound or pause for the two invisible direction marks around the number, and the number is read in its written order (ruling A38).
   - Result: waiting for the owner's phone.

### The shade and system dialogs over the conversation (from the iPhone plan, ruling I61)

1. What the app does when the notification shade or a system dialog covers the conversation. Android's rule (A2) follows the activity's lifecycle: the shade alone does not pause the conversation, a dialog that pauses the activity does. The iPhone app (ruling I61) treats the conversation as hidden whenever the app is not fully in front, including the notification list and Control Center. Say what you saw and whether the two apps should agree.
   - Result: waiting for the owner's phone.
