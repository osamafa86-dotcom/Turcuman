# Tercüman iOS App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native iPhone app that runs a two-person translated conversation against the Tercüman engine and matches the Figma design.

**Architecture:** A Swift package `TercumanCore` (Foundation only: wire codec, reducer, half-view derivation, strings, reconnecting session client) proven against the shared fixtures and testable on Linux, plus a SwiftUI app target with thin adapters (`URLSessionWebSocketTask`, `AVAudioEngine` with voice processing, SwiftData, `UserDefaults`). All translation logic lives on the engine. Behaviour is identical to the Android app because both replay the same fixtures to the same snapshots.

**Tech Stack:** Swift 6 toolchain, SwiftUI, Observation, SwiftData, AVFAudio, XcodeGen, Swift Testing / XCTest, `swift-snapshot-testing`.

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` — sections 1, 3, 5, 6, 7, 8.
**Depends on:** Plan 01 Tasks 1–2 (`protocol/fixtures/`, `design/`). Device testing needs the deployed engine of Plan 01 Task 13.

## Where each part can be built

- `ios/TercumanCore` builds and tests with `swift test` on Linux (the cloud session, after installing the Swift toolchain from `download.swift.org`) and on macOS.
- The app target (Tasks 6–14) needs macOS with Xcode: either GitHub Actions macOS runners (`.github/workflows/ios.yml`, simulator build, tests and snapshots) or the user's Mac. It cannot be built in the Linux cloud session.
- Running on a real iPhone needs an Apple Developer account for signing (Task 14).

## Global Constraints

- All paths are relative to the repository root; the iOS root is `ios/`.
- Bundle identifier `org.emdatra.tercuman` (confirmed by the owner 2026-12-15; Apple team Y4R9ZHWK9Y). Deployment target iOS 17.0. iPhone only, portrait only.
- `TercumanCore` imports `Foundation` only — no SwiftUI, UIKit, AVFoundation, Combine or Observation — so it builds on Linux.
- The Xcode project is generated from `ios/project.yml` with XcodeGen; `*.xcodeproj` is not committed.
- Colours, spacing, radii and type come from `design/tokens.json`; interface copy from `design/strings.json`. Both files are bundled as resources and read at run time; Swift constants that repeat a token are covered by a parity test.
- Font: Readex Pro variable TTF bundled and listed in `UIAppFonts`, with its OFL licence. Western digits everywhere.
- Inside the conversation the owner half is always Ink and right-to-left; the guest half is always Porcelain, left-to-right and rotated 180°. Screens outside the conversation follow the system appearance; Welcome is always Ink. Halves take their palette from an explicit `Mode`, never from the system `colorScheme`.
- Sheets inside the conversation are drawn inside their half (never `.sheet`, which would not rotate).
- Audio: capture converted to PCM s16le mono 16 000 Hz in 40 ms frames (1280 bytes); play PCM s16le mono 24 000 Hz converted to the engine's output format.
- The microphone runs only while the conversation screen is visible and the session is not paused. No background audio mode.
- `ENGINE_URL` and `APP_TOKEN` come from `ios/Secrets.xcconfig` (git-ignored) into `Info.plist`; neither is committed.
- `NSMicrophoneUsageDescription` is the Arabic `mic.body` string.
- Commit after every task. Do not push or open a pull request unless the user asks.

## Review Focus

1. **Microphone permission denied or restricted.** Expected: the Microphone screen with a button that opens Settings once the system will no longer ask; no crash; conversation opens as soon as permission exists. Tests: Task 12.
2. **Audio session interruption or route change.** An incoming call, Siri, AirPods connecting, `AVAudioEngineConfigurationChange`. Expected: the session pauses, the engine is rebuilt for the new route, resume works. Tests: Task 8, Task 9.
3. **Network drops mid-sentence.** Expected: offline caption on both halves, finished lines stay, the open partial line disappears, reconnect with back-off, no duplicated lines. Tests: Task 5.
4. **The app goes to the background or the phone locks mid-conversation.** Expected: recording stops at once, the conversation so far is saved, returning shows the conversation ready to resume. Tests: Task 9, Task 13.
5. **Rotated half and large text.** Taps in the 180°-rotated guest half land on the right control; an Arabic line with a Latin name and digits and a long Turkish word at the largest non-accessibility Dynamic Type size are not clipped; the flagged underline sits on the right glyphs. Tests: Task 7, Task 10.

---

## File Structure

```
ios/
  project.yml  Secrets.xcconfig (ignored)  Secrets.example.xcconfig
  TercumanCore/Package.swift
  TercumanCore/Sources/TercumanCore/
    Model.swift  WireProtocol.swift  Reducer.swift  HalfView.swift  Strings.swift  SessionClient.swift  FrameChunker.swift
  TercumanCore/Tests/TercumanCoreTests/…Tests.swift
  App/
    TercumanApp.swift  AppContainer.swift  Info.plist
    Net/URLSessionTransport.swift
    Audio/AudioEngine.swift  Audio/PCMPlayer.swift  Audio/AudioSessionController.swift
    Data/HistoryStore.swift  Data/SettingsStore.swift
    UI/Theme/Tokens.swift  Theme.swift  Typography.swift  Icons.swift
    UI/Components/Seam.swift  UtteranceText.swift  StatusCaptionView.swift  LanguageChip.swift  Buttons.swift  HalfSheet.swift  Rows.swift  ExchangeBlock.swift
    UI/Conversation/ConversationModel.swift  ConversationScreen.swift  HalfView.swift  FixWordSheet.swift  LanguageSheets.swift  HandheldLayout.swift
    UI/Onboarding/WelcomeScreen.swift  MicPermissionScreen.swift
    UI/History/HistoryScreen.swift  SavedConversationScreen.swift
    UI/Settings/SettingsScreen.swift
    UI/AppNavigation.swift
    Resources/ReadexPro.ttf  OFL.txt  Assets.xcassets  tokens.json  strings.json
  AppTests/…Tests.swift  AppTests/__Snapshots__/
.github/workflows/ios.yml
```

---

### Task 1: Package and project skeleton

**Files:**
- Create: `ios/TercumanCore/Package.swift`, `Sources/TercumanCore/Model.swift` (empty namespace), `Tests/TercumanCoreTests/SmokeTests.swift`, `ios/project.yml`, `ios/App/TercumanApp.swift`, `ios/App/Info.plist`, `ios/Secrets.example.xcconfig`, `.github/workflows/ios.yml`

- [ ] **Step 1: Swift toolchain on Linux.** Install the current release toolchain for Ubuntu 24.04 from `download.swift.org` into the build machine and put it on `PATH`; `swift --version` prints 6.x.
- [ ] **Step 2: Package.** `TercumanCore` library, platforms `.iOS(.v17)`, `.macOS(.v14)`; the test target locates the repository root from `#filePath` (five directories up) to read `protocol/` and `design/`.
- [ ] **Step 3: Smoke test** — `#expect(FileManager.default.fileExists(atPath: repoRoot.appending(path: "protocol/fixtures/rent-dialogue.jsonl").path))`.
- [ ] **Step 4: Run** `swift test --package-path ios/TercumanCore` — expected: `Test run with 1 test passed`.
- [ ] **Step 5: Project.** `project.yml`: app target `Tercuman` (sources `App`, resources including `design/tokens.json` and `design/strings.json` referenced from the repository, local package `TercumanCore`, `TARGETED_DEVICE_FAMILY = 1`, portrait only, config file `Secrets.xcconfig` when present) and test target `TercumanTests` with `swift-snapshot-testing`. `TercumanApp` shows an empty view.
- [ ] **Step 6: Workflow** `.github/workflows/ios.yml` on a macOS runner, for changes under `ios/`, `protocol/`, `design/`: `swift test --package-path ios/TercumanCore`; `brew install xcodegen`; `cd ios && xcodegen generate`; `xcodebuild test -scheme Tercuman -destination 'platform=iOS Simulator,name=<an iPhone with a 402×874 pt screen>'`; upload failed snapshot images as artifacts.
- [ ] **Step 7: Verify on macOS** — the workflow (or the same commands on a Mac) ends with `** TEST SUCCEEDED **`.
- [ ] **Step 8: Commit** — `git add ios .github && git commit -m "ios: core package and project skeleton"`

---

### Task 2: Models and wire codec

**Files:**
- Create: `Sources/TercumanCore/Model.swift`, `WireProtocol.swift`
- Test: `Tests/TercumanCoreTests/WireProtocolTests.swift`

**Interfaces:**
- Produces:

```swift
public enum Lang: String, Codable, Sendable { case ar, tr, en }
public enum Who: String, Codable, Sendable { case me, guest }
public enum Phase: String, Codable, Sendable { case idle, hearing, translating, speaking, paused }
public enum Connection: String, Codable, Sendable { case connecting, online, reconnecting, offline }
public enum ListenMode: String, Codable, Sendable { case auto, ptt }
public enum Voice: String, Codable, Sendable { case calm, clear }
public struct Flag: Codable, Equatable, Sendable { public let n: Int, start: Int, end: Int }     // UTF-16 offsets
public struct LanguagePair: Equatable, Sendable { public let mine: Lang, guest: Lang }

public enum ServerMsg: Equatable, Sendable { /* one case per spec §3 server message, associated values as its fields */ }
public enum ClientMsg: Equatable, Sendable { /* one case per spec §3 client message */ }
public enum Wire {
    public static func decodeServer(_ json: String) -> ServerMsg?      // nil for unknown type or malformed JSON
    public static func encodeClient(_ msg: ClientMsg) -> String        // keys in the order of spec §3, type first
}
```

- [ ] **Step 1: Write the failing tests**

```swift
@Test func everyServerLineOfEveryFixtureDecodes() throws {
    let lines = try Fixtures.allLines()
    #expect(Set(lines.map(\.file)).count == 7)
    for line in lines where line.dir == "s2c" && line.msg != nil { #expect(Wire.decodeServer(line.msg!) != nil, "\(line.msg!)") }
}
@Test func everyClientLineReencodesToTheSameJSON() throws {
    for line in try Fixtures.allLines() where line.dir == "c2s" {
        let msg = try #require(TestDecode.client(line.msg!))
        #expect(try JSONValue(Wire.encodeClient(msg)) == JSONValue(line.msg!))
    }
}
@Test func unknownTypeUnknownFieldMalformed() {
    #expect(Wire.decodeServer(#"{"type":"future","x":1}"#) == nil)
    #expect(Wire.decodeServer(#"{"type":"unflagged","id":"u1","extra":true}"#) == .unflagged(id: "u1"))
    #expect(Wire.decodeServer("{") == nil)
}
@Test func flagOffsetsAreUTF16() {
    let text = "ممكن أشوفه اليوم بعد القصر؟"
    #expect(text.substring(utf16: 21..<26) == "القصر")
    #expect("😀 saraydan".substring(utf16: 3..<11) == "saraydan")      // emoji is two UTF-16 units
    #expect("abc".substring(utf16: 2..<9) == nil)                       // out of range is nil, not a trap
}
```

- [ ] **Step 2: Run** `swift test --package-path ios/TercumanCore --filter WireProtocolTests` — expected: FAIL to compile, `Wire` undefined.
- [ ] **Step 3: Implement** with `JSONDecoder` / `JSONSerialization` available in swift-corelibs-foundation; add `extension String { func substring(utf16: Range<Int>) -> Substring? }` in `Model.swift`. `Fixtures`, `TestDecode` and `JSONValue` are test helpers; `JSONValue` compares numbers by value (`1` equals `1.0`).
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "ios core: models and wire codec"`

---

### Task 3: Reducer and fixture conformance

**Files:**
- Create: `Sources/TercumanCore/Reducer.swift`
- Test: `Tests/TercumanCoreTests/ReducerTests.swift`, `FixtureConformanceTests.swift`

**Interfaces:**
- Produces:

```swift
public struct Utterance: Equatable, Sendable {
    public var id: String, who: Who
    public var sourceLang: Lang, source: String, sourceFlags: [Flag], final: Bool
    public var targetLang: Lang, target: String, targetFlags: [Flag], translated: Bool
    public var options: [Int: [String]], failed: String?
}
public struct ConversationState: Equatable, Sendable {
    public var connection: Connection = .connecting, phase: Phase = .idle, who: Who? = nil, playing: String? = nil
    public var utterances: [Utterance] = []
    public init() {}
    public func snapshotJSON() -> String          // keys sorted, same shape as *.expected.json
}
public func reduce(_ state: ConversationState, _ msg: ServerMsg, pair: LanguagePair) -> ConversationState
```

- [ ] **Step 1: Write the failing tests**

```swift
@Test(arguments: ["rent-dialogue", "fix-a-word", "keep-a-word", "ptt", "pause-resume", "echo-and-noise", "failures"])
func replayingServerLinesGivesTheExpectedSnapshot(name: String) throws {
    var state = ConversationState()
    for line in try Fixtures.lines(name) where line.dir == "s2c" {
        if let json = line.msg, let msg = Wire.decodeServer(json) { state = reduce(state, msg, pair: .init(mine: .ar, guest: .tr)) }
    }
    #expect(try JSONValue(state.snapshotJSON()) == JSONValue(Fixtures.expected(name)))
}
@Test func revisedClearsTheTranslation() { /* target "", targetFlags [], options [:], translated false, failed nil */ }
@Test func deltaForAnUnknownIdIsIgnored() { /* unchanged */ }
@Test func fatalErrorSetsOfflineNonFatalMarksTheUtterance() { /* … */ }
```

- [ ] **Step 2: Run** `swift test --package-path ios/TercumanCore --filter Reducer --filter Fixture` — expected: FAIL.
- [ ] **Step 3: Implement `reduce`** as one `switch` following the table in spec §5; a pure function.
- [ ] **Step 4: Run** the same command — expected: PASS, seven fixtures.
- [ ] **Step 5: Commit** — `git commit -am "ios core: reducer, conformance with shared fixtures"`

---

### Task 4: Half views, captions and strings

**Files:**
- Create: `Sources/TercumanCore/HalfView.swift`, `Strings.swift`
- Test: `Tests/TercumanCoreTests/HalfViewTests.swift`

**Interfaces:**
- Produces:

```swift
public enum Side: Sendable { case owner, guest }
public enum Level: Sendable { case live, recent, old }
public struct Line: Equatable, Identifiable, Sendable { public let id: String, role: Who, lang: Lang, text: String, flags: [Flag], level: Level, failed: Bool }
public func halfLines(_ state: ConversationState, side: Side) -> [Line]                     // oldest first
public struct Caption: Equatable, Sendable { public let title: String, body: String? }
public func statusCaption(_ state: ConversationState, side: Side, pair: LanguagePair, strings: Strings) -> Caption?
public struct Strings: Sendable {
    public init(json: Data) throws
    public func get(_ key: String, _ lang: Lang, _ args: [String: String] = [:]) -> String   // missing key returns the key and asserts in debug
    public func languageName(of: Lang, in: Lang) -> String
}
```

- [ ] **Step 1: Write the failing tests** — the same cases and exact strings as Plan 02 Task 4 Step 1, in Swift Testing form: owner half shows the four Arabic lines of `rent-dialogue`; guest half ends with `Tabii, beşte olur mu?`; levels `[.old, .recent, .recent, .live]`; a line with no text yet is absent from that half; flags follow the side (`fix-a-word` before the fix: owner `21..<26`, guest `6..<14`); captions for idle (`تكلّم متى شئت` / `أترجم كلامك إلى التركية فور سماعه.` and `İstediğiniz zaman konuşun` / `Söylediklerinizi anında Arapçaya çeviririm.`), hearing-me (`أسمعك…` / `Çeviriyorum…`), hearing-guest (`Dinliyorum…` on the guest half), speaking-me (`أقرأ الترجمة…` on the owner half, `nil` on the guest half), paused (`متوقف مؤقتاً`), offline wins over the phase, and pair `ar`/`en` gives `Listening…`.
- [ ] **Step 2: Run** `swift test --package-path ios/TercumanCore --filter HalfViewTests` — expected: FAIL.
- [ ] **Step 3: Implement** following spec §5.
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "ios core: half views, captions, strings"`

---

### Task 5: Session client

**Files:**
- Create: `Sources/TercumanCore/SessionClient.swift`, `FrameChunker.swift`
- Test: `Tests/TercumanCoreTests/SessionClientTests.swift`, `FrameChunkerTests.swift`

**Interfaces:**
- Produces:

```swift
public protocol Transport: Sendable {
    func open() -> AsyncStream<TransportEvent>          // .opened, .text(String), .binary(Data), .closed(code: Int)
    func send(text: String) async -> Bool
    func send(binary: Data) async -> Bool
    func close() async
}
public enum AudioEvent: Equatable, Sendable { case start(id: String, sampleRate: Int), chunk(id: String, pcm: Data), end(id: String), stop(id: String?) }
public actor SessionClient {
    public init(newTransport: @escaping @Sendable () -> Transport, hello: @escaping @Sendable () -> ClientMsg,
                pair: @escaping @Sendable () -> LanguagePair,
                initial: [Utterance] = [],                                   // saved lines when a conversation is continued
                onTiming: @escaping @Sendable (ServerMsg) -> Void = { _ in },
                sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                jitter: @escaping @Sendable () -> Double = { Double.random(in: 0.8...1.2) })
    public nonisolated var states: AsyncStream<ConversationState> { get }
    public nonisolated var audio: AsyncStream<AudioEvent> { get }
    public func start(); public func stop()
    @discardableResult public func send(_ msg: ClientMsg) async -> Bool     // false when offline; nothing is queued
    public func sendAudio(_ frame: Data) async                              // dropped silently when offline
}
public struct FrameChunker { public init(frameBytes: Int = 1280); public mutating func push(_ data: Data) -> [Data]; public mutating func reset() }
```

- [ ] **Step 1: Write the failing tests** — the same cases as Plan 02 Task 5 Step 1 with a `FakeTransport`, an injected `sleep` that records the requested durations and returns at once, and `jitter = { 1.0 }`: hello on open and `online` on `ready`; recorded retry delays `[0.5, 1, 2, 4, 8, 8]` seconds with a hello after each; jitter 1.2 gives 0.6 s; on disconnect the screen is archived as in spec §5 "Connection" (u1 final and translated with a flag and options plus u2 partial → one utterance with id `1/u1`, same texts, no flags, no options; connection `reconnecting`, phase `idle`, `who` nil, `playing` nil; `.stop(id:)` emitted); after reconnect the new session's `u1` is a new line after the archived one (ids `["1/u1", "u1"]`, and `["1/u1", "2/u1"]` after a second drop); `initial` utterances (`h/1`, `h/2`) are on screen before the first connection and stay first; a `timing` message goes to `onTiming` and leaves the state unchanged; back-off restarts at 0.5 s after a successful `ready`; close codes 4400, 4401, 4409 and 4429 end `offline` with no retry; close code 4408 reconnects at once (delay 0) and archives the screen (no non-zero `sleep` recorded before the new transport, a hello on it, ids `["1/u1"]`); a close event from a socket the client already abandoned is ignored (the client gives up on transport A and opens B; after B's `ready`, A reports 4409 → still `online`, no `.stop`, no retry); binary frames become `.chunk` for the id of the last `audio.start`; `revised` for the playing id emits `.stop`; `send` returns false and `sendAudio` is ignored while offline; `stop()` closes the transport and never reconnects; the chunker returns 1280-byte frames across uneven pushes (1000 → 0 frames, +2000 → 2 frames, +840 → 1 frame).
- [ ] **Step 2: Run** `swift test --package-path ios/TercumanCore --filter SessionClientTests --filter FrameChunkerTests` — expected: FAIL.
- [ ] **Step 3: Implement.** The actor owns the state; the reducer is only entered from the actor.
- [ ] **Step 4: Run** `swift test --package-path ios/TercumanCore` — expected: every core test PASS (on Linux and on macOS).
- [ ] **Step 5: Commit** — `git commit -am "ios core: reconnecting session client"`

---

### Task 6: Theme

**Files:**
- Create: `App/UI/Theme/Tokens.swift`, `Theme.swift`, `Typography.swift`, `Icons.swift`; `App/Resources/ReadexPro.ttf`, `OFL.txt`, `Assets.xcassets` (25 icon symbols as template SVGs, app icon 1024 px exported from Figma node `3:16`)
- Test: `AppTests/ThemeParityTests.swift`

**Interfaces:**
- Produces:

```swift
enum Mode { case porcelain, ink }
struct Palette { /* one Color per token of spec §6, camelCase */ static func of(_ mode: Mode) -> Palette; func hex(_ token: String) -> String }
extension EnvironmentValues { var palette: Palette { get set }; var mode: Mode { get set } }
enum Typo { static let displayHero: Font; static let displayLive: Font /* … ten styles */; static func lineSpacing(_ style: String) -> CGFloat }
struct ThemeScope<Content: View>: View { init(_ mode: Mode, @ViewBuilder content: () -> Content) }
struct Icon: View { init(_ name: String) }          // name as in design/icons, tinted by foregroundStyle
```

- [ ] **Step 1: Write the failing tests** — every colour token in the bundled `tokens.json` equals `Palette.of(.porcelain).hex(name)` and `Palette.of(.ink).hex(name)`; the ten type styles match weight, size and line; all 25 icon names resolve to an image in the asset catalogue; `UIFont(name: "ReadexPro-Regular", size: 16)` is not nil.
- [ ] **Step 2: Run** `xcodebuild test -scheme Tercuman -only-testing:TercumanTests/ThemeParityTests …` — expected: FAIL.
- [ ] **Step 3: Implement.** Fonts are created with `UIFontDescriptor` weight variation on the variable font and scale with Dynamic Type through `UIFontMetrics`.
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: theme, type, icons with parity tests"`

---

### Task 7: Components

**Files:**
- Create: `App/UI/Components/Seam.swift`, `UtteranceText.swift`, `StatusCaptionView.swift`, `LanguageChip.swift`, `Buttons.swift`, `HalfSheet.swift`, `Rows.swift`, `ExchangeBlock.swift`
- Test: `AppTests/ComponentsSnapshotTests.swift`, `AppTests/UtteranceTextTests.swift`

**Interfaces:**
- Consumes: Task 4 (`Line`, `Caption`), Task 6.
- Produces:

```swift
enum SeamState: CaseIterable { case idle, me, guest, paused, off }
struct Seam: View { init(state: SeamState, onTap: @escaping () -> Void) }               // the whole band pauses / resumes
struct ListenButton: View { init(state: SeamState, onTap: @escaping () -> Void) }       // Button/Listen, handheld mode
struct UtteranceText: View { init(line: Line, onFlagTap: ((Int) -> Void)?) }
struct StatusCaptionView: View { init(caption: Caption?, role: Who) }
struct LanguageChip: View; struct PrimaryButton: View; struct SecondaryButton: View; struct QuietButton: View
struct IconButton: View { init(icon: String, tonal: Bool, label: String, action: @escaping () -> Void) }
struct TalkButton: View { init(role: Who, held: Bool, onHold: @escaping (Bool) -> Void) }
struct ChoiceChip: View { init(label: String, selected: Bool, action: @escaping () -> Void) }
struct HalfSheet<Content: View>: View { init(isPresented: Binding<Bool>, @ViewBuilder content: () -> Content) }   // overlay inside its parent half
struct SessionRow: View; struct SettingRow: View; struct LanguageRow: View; struct SearchField: View; struct NavBar: View
struct ExchangeBlock: View { init(role: Who, text: String, otherLanguage: String, live: Bool, onReplay: (() -> Void)?) }
func flaggedAttributedString(_ line: Line, palette: Palette) -> AttributedString
```

- [ ] **Step 1: Write the failing tests** — snapshots: seam in all five states; `UtteranceText` for me/guest × live/recent/old × `ar`/`tr` in both modes; the flagged pair (`ممكن أشوفه اليوم بعد القصر؟` 21..<26 and `Bugün saraydan sonra görebilir miyim?` 6..<14); the mixed-direction line `اتصل بـ Mehmet Yılmaz على 0532 555 12 34` at Dynamic Type `.xxxLarge`; every control once per mode. Unit tests: `flaggedAttributedString` puts the underline and `flagText` colour on exactly the flagged characters; a flag whose offsets are outside the text is ignored without a trap; tapping the flagged word calls `onFlagTap(0)` and tapping elsewhere does not.
- [ ] **Step 2: Run** `xcodebuild test … -only-testing:TercumanTests/UtteranceTextTests` — expected: FAIL.
- [ ] **Step 3: Implement** each component against its Figma component (node ids in spec §8; read exact paddings, sizes and states with the Figma design-context tool). The owner marker is a diamond, the guest marker a circle. Flag taps use a link attribute on the flagged run handled through `OpenURLAction`. `TalkButton` uses a zero-distance `DragGesture` so release and cancellation both end the hold.
- [ ] **Step 4: Record and review snapshots** with `withSnapshotTesting(record: .all)` once, compare every image with the Figma component boards, fix, then run the suite in verify mode — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: components with snapshot tests"`

---

### Task 8: Audio

**Files:**
- Create: `App/Audio/AudioEngine.swift`, `PCMPlayer.swift`, `AudioSessionController.swift`
- Test: `AppTests/PCMPlayerTests.swift`, `AppTests/AudioConversionTests.swift`

**Interfaces:**
- Consumes: `FrameChunker`, `AudioEvent` (Task 5).
- Produces:

```swift
protocol PCMSink: AnyObject { func schedule(_ pcm24k: Data, onPlayed: @escaping @Sendable () -> Void); func flush() }
enum PlaybackEvent: Equatable { case started(String), ended(String) }
@MainActor final class PCMPlayer { init(sink: PCMSink); var events: AsyncStream<PlaybackEvent> { get }; func handle(_ event: AudioEvent); func stopAll() }
@MainActor final class AudioEngine: PCMSink {
    func start(onFrame: @escaping @Sendable (Data) -> Void) throws      // 1280-byte frames, PCM s16le 16 kHz mono
    func stop()
}
@MainActor final class AudioSessionController {
    var interruptions: AsyncStream<Void> { get }                        // interruption began, route lost, media services reset, engine configuration change
    func activate() throws; func deactivate()
}
enum PCMConvert {
    static func toInt16Mono16k(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter) -> Data
    static func bufferFromInt16Mono24k(_ data: Data, to format: AVAudioFormat, using converter: AVAudioConverter) -> AVAudioPCMBuffer?
}
```

- [ ] **Step 1: Write the failing tests** (a `FakeSink` that calls `onPlayed` when the test says so) — `.started(u1)` when the first buffer of an id has played and `.ended(u1)` when its last has, after `.end`; two utterances queue with `.ended(u1)` before `.started(u2)`; `.stop` flushes and emits `.ended` for the playing id exactly once; chunks for a stopped id are discarded; conversion: one second of a 440 Hz sine at 48 kHz stereo float converts to 32 000 bytes of 16 kHz mono, and 48 000 bytes of 24 kHz mono converts to a buffer of one second in the output format.
- [ ] **Step 2: Run** `xcodebuild test … -only-testing:TercumanTests/PCMPlayerTests -only-testing:TercumanTests/AudioConversionTests` — expected: FAIL.
- [ ] **Step 3: Implement.** `AudioSessionController.activate`: category `.playAndRecord`, mode `.voiceChat`, options `.defaultToSpeaker` and Bluetooth. `AudioEngine`: one `AVAudioEngine`; `inputNode.setVoiceProcessingEnabled(true)` before starting (this is the platform echo canceller); a tap on the input node converted with `AVAudioConverter` and framed by `FrameChunker`; an `AVAudioPlayerNode` attached to the main mixer, buffers scheduled with `completionCallbackType: .dataPlayedBack`. On an interruption or configuration change the engine is torn down; the next `start` builds it again.
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: audio engine, PCM player, audio session"`

---

### Task 9: Conversation model and transport

**Files:**
- Create: `App/Net/URLSessionTransport.swift`, `App/AppContainer.swift`, `App/Data/SettingsStore.swift`, `App/UI/Conversation/ConversationModel.swift`
- Test: `AppTests/ConversationModelTests.swift`, `AppTests/URLSessionTransportTests.swift`

**Interfaces:**
- Consumes: Tasks 4, 5, 8.
- Produces:

```swift
struct Settings: Codable, Equatable { var speak = true; var voice = Voice.calm; var rate = 1.0; var mode = ListenMode.auto; var guest = Lang.tr
                                      var layoutHandheld = false; var saveHistory = true; var onboarded = false }
@MainActor @Observable final class SettingsStore { var settings: Settings; init(defaults: UserDefaults = .standard) }
struct FixUI: Equatable { let id: String, flag: Int, heard: String, options: [String] }
@MainActor @Observable final class ConversationModel {
    private(set) var owner: [Line]; private(set) var guest: [Line]
    private(set) var ownerCaption: Caption?; private(set) var guestCaption: Caption?
    private(set) var seam: SeamState; private(set) var pair: LanguagePair; private(set) var fix: FixUI?
    private(set) var mode: ListenMode; private(set) var handheld: Bool; private(set) var canReplayForGuest: Bool
    func onVisible(); func onHidden()
    func toggleListening()
    func talk(_ who: Who, down: Bool)
    func openFix(id: String, flag: Int); func chooseFix(_ replacement: String); func keepWord(); func dismissFix()
    func setGuestLanguage(_ lang: Lang); func setHandheld(_ on: Bool)
    func replay(text: String, lang: Lang)          // speak with the next id r1, r2, …
    func replayForGuest()                          // the latest translation that was spoken to the guest
    func continueSaved(id: Int)                    // seed the saved lines as h/1, h/2, …; use the saved pair; save into the same id
}
final class URLSessionTransport: Transport { init(url: URL, token: String, installId: String, session: URLSession = .shared) }
```

- [ ] **Step 1: Write the failing tests** — the same behaviours as Plan 02 Task 9 Step 1 with fakes for every collaborator: `onVisible` starts session and microphone, `onHidden` sends `pause` first and stops both; frames reach the session only while not paused; player `.started` / `.ended` become `playback` messages; seam state (Idle; Me and Guest follow `who` while hearing, translating or speaking; Paused; Off in push-to-talk mode and when not online); `replayForGuest` after `rent-dialogue` sends `speak(id: "r1", text: "Bugün ikindiden sonra görebilir miyim?", lang: .tr)` and the next replay uses `r2`; `canReplayForGuest` is false until an utterance of `me` is translated; `continueSaved` shows the saved lines first (`h/1` …), uses the saved pair and saves into the same conversation; an audio interruption pauses and releases the microphone; `chooseFix("العصر")` sends `fix(id: "u1", flag: 0, replacement: "العصر")` and closes the sheet; `keepWord` sends `keep`; the fix sheet model carries the heard word and the two options once they arrive; changing the guest language sends `config`; push-to-talk sends `ptt` only in push-to-talk mode; the transport sets `Authorization` and `X-Install-Id` and maps close codes (tested against a local `NWListener` WebSocket server).
- [ ] **Step 2: Run** `xcodebuild test … -only-testing:TercumanTests/ConversationModelTests -only-testing:TercumanTests/URLSessionTransportTests` — expected: FAIL.
- [ ] **Step 3: Implement.** `AppContainer` is a hand-written object graph owned by `TercumanApp`; the install id is a UUID stored in `UserDefaults`. `onHidden` is driven by `scenePhase != .active` and by the screen disappearing. While visible, `UIApplication.shared.isIdleTimerDisabled = true`. Debug builds pass an `onTiming` that writes the numbers of each `timing` message with `Logger(subsystem: "app.tercuman.ios", category: "timing")` (numbers only, never text).
- [ ] **Step 4: Run** the full test scheme — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: conversation model and WebSocket transport"`

---

### Task 10: Conversation screen

**Files:**
- Create: `App/UI/Conversation/ConversationScreen.swift`, `HalfView.swift`
- Test: `AppTests/ConversationSnapshotTests.swift`, `AppTests/ConversationScreenTests.swift`

- [ ] **Step 1: Write the failing tests** — snapshots at 402×874: `ready` (Figma 03), `i_speak` (`rent-dialogue` to u3 partial, Figma 04), `guest_replies` (full `rent-dialogue`, Figma 05), `offline` (seam Off, offline captions), `long_xxxLarge` (twelve utterances at Dynamic Type `.xxxLarge`). Behaviour: the guest half is rotated 180° and a tap at the on-screen position of its language chip calls `openGuestLanguage` once; tapping the seam toggles listening and the owner's `history`, `layout-facing` and `settings` buttons call their actions; the guest's `speaker` button calls `replayForGuest` and is disabled when `canReplayForGuest` is false; the newest line is nearest the seam on both halves and stays there when a line is added; tapping the flagged word opens the fix sheet from the owner half only; VoiceOver: each half is a container labelled with its language and each line reads speaker then text.
- [ ] **Step 2: Run** `xcodebuild test … -only-testing:TercumanTests/ConversationScreenTests` — expected: FAIL.
- [ ] **Step 3: Implement.** A `VStack(spacing: 0)` of guest half, seam band (112 pt), owner half inside the safe area; the halves share the remaining height equally. Guest half: `.rotationEffect(.degrees(180))`, `ThemeScope(.porcelain)`, `.environment(\.layoutDirection, .leftToRight)`. Owner half: `ThemeScope(.ink)`, `.environment(\.layoutDirection, .rightToLeft)`. Each half is a controls row at its outer edge and, between that row and the seam, a `ScrollView` anchored to its seam edge (`defaultScrollAnchor(.bottom)`); older lines fade to the surface colour under the controls row. Controls rows as in spec §5 "Controls": owner — language chip at the leading edge, then `history`, `layout-facing`, `settings` icon buttons at the trailing edge; guest — language chip at the leading edge, `speaker` icon button at the trailing edge. The screen takes a `ConversationModel` and closures for navigation (`openHistory`, `openSettings`, `openMyLanguage`, `openGuestLanguage`). Compare each snapshot with `design/reference/ios/` before accepting it.
- [ ] **Step 4: Run** record once, review, then verify — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: conversation screen"`

---

### Task 11: Fix sheet, language sheets, push-to-talk, handheld

**Files:**
- Create: `App/UI/Conversation/FixWordSheet.swift`, `LanguageSheets.swift`, `HandheldLayout.swift`
- Modify: `ConversationScreen.swift`
- Test: `AppTests/SheetsSnapshotTests.swift`, `AppTests/SheetsTests.swift`

- [ ] **Step 1: Write the failing tests** — snapshots `fix_a_word` (Figma 06), `languages_mine` (07), `languages_guest` (08, inside the rotated half, native names `Türkçe` / `English`), `push_to_talk` (09), `handheld` (10). Behaviour: choosing an alternative calls `chooseFix` with it; "type it myself" shows a field, confirming sends the typed word, an empty field cannot be confirmed; the sheet shows a progress row until the two options arrive; holding the guest talk button calls `talk(.guest, down: true)`, releasing or sliding off calls `talk(.guest, down: false)`; tapping outside a sheet closes it.
- [ ] **Step 2: Run** `xcodebuild test … -only-testing:TercumanTests/SheetsTests` — expected: FAIL.
- [ ] **Step 3: Implement** with `HalfSheet`. The owner's sheets open in the owner half in Ink; the guest language sheet opens in the guest half in Porcelain and inherits its rotation. Handheld mode replaces the split layout with one Ink, right-to-left screen: a controls row (`settings`, `layout-handheld`, `history`, then both language chips), a list of `ExchangeBlock`s with replay, and `ListenButton` at the bottom.
- [ ] **Step 4: Run** record once, review against `design/reference/ios/`, then verify — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: fix sheet, language sheets, push-to-talk, handheld mode"`

---

### Task 12: Welcome, microphone permission, navigation

**Files:**
- Create: `App/UI/Onboarding/WelcomeScreen.swift`, `MicPermissionScreen.swift`, `App/UI/AppNavigation.swift`
- Modify: `TercumanApp.swift`
- Test: `AppTests/OnboardingTests.swift`, `AppTests/OnboardingSnapshotTests.swift`

**Interfaces:**
- Produces: `protocol MicPermission { var status: MicStatus { get }; func request() async -> Bool }` (`MicStatus`: `undetermined`, `granted`, `denied`) with the real implementation over `AVAudioApplication`, and `enum Route: Hashable { case welcome, mic, conversation(saved: Int?), history, saved(Int), settings }`.

- [ ] **Step 1: Write the failing tests** — snapshots `welcome` (Figma 01, always Ink) and `microphone` (02). Behaviour with a fake `MicPermission`: first launch starts at Welcome, later launches at the conversation; Start leads to the Microphone screen when status is `undetermined` or `denied`, straight to the conversation when `granted`; Allow calls `request()` when `undetermined` and opens `UIApplication.openSettingsURLString` when `denied`; "Not now" leaves history and settings usable and the conversation route shows the Microphone screen; status changing to `denied` while in the background shows the Microphone screen on return, no crash.
- [ ] **Step 2: Run** `xcodebuild test … -only-testing:TercumanTests/OnboardingTests` — expected: FAIL.
- [ ] **Step 3: Implement** with `NavigationStack` and a path of `Route`; the conversation route checks the permission whenever the scene becomes active.
- [ ] **Step 4: Run** record once, review, then verify — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: welcome, microphone permission, navigation"`

---

### Task 13: History and settings

**Files:**
- Create: `App/Data/HistoryStore.swift`, `App/UI/History/HistoryScreen.swift`, `SavedConversationScreen.swift`, `App/UI/Settings/SettingsScreen.swift`
- Modify: `ConversationModel.swift` (save on change)
- Test: `AppTests/HistoryStoreTests.swift`, `HistoryScreensTests.swift`, `SettingsScreenTests.swift`, snapshot tests

**Interfaces:**
- Produces:

```swift
struct SavedConversation: Identifiable, Equatable { let id: Int; let startedAt: Date; let mine: Lang; let guest: Lang; let title: String; let count: Int }
struct SavedExchange: Equatable { let who: Who; let source: String; let target: String }
@MainActor final class HistoryStore {
    init(container: ModelContainer)
    func list(query: String) throws -> [SavedConversation]                 // newest first; query matches source or target
    func exchanges(id: Int) throws -> [SavedExchange]
    @discardableResult func save(id: Int?, startedAt: Date, pair: LanguagePair, exchanges: [SavedExchange]) throws -> Int
    func delete(id: Int) throws; func deleteAll() throws
}
```

- [ ] **Step 1: Write the failing tests** (in-memory `ModelContainer`) — the same cases as Plan 02 Task 13 Step 1: title is the first source line and count 4 for `rent-dialogue`; saving again with the same id updates in place; search finds `ايجار` and `KİRALIK`; delete one and delete all; a conversation with no translated utterance is not saved and nothing is saved when the setting is off; the conversation is saved when the screen is hidden and after each translated utterance; snapshots `history` (Figma 11), `saved` (12), `settings` (13, Ink); replay on a saved line sends `speak(id: "r1", text: "Merhaba, ev hâlâ kiralık mı?", lang: .tr)`; delete-all asks for confirmation; swiping a history row to its trailing edge deletes that conversation and VoiceOver is offered the same action; copy puts the source and translation of every exchange on the pasteboard (it starts with `مرحبا، البيت لسّا للإيجار؟\nMerhaba, ev hâlâ kiralık mı?\n\n`); continue opens `.conversation(saved: id)`; each settings row writes through to `SettingsStore`.
- [ ] **Step 2: Run** `xcodebuild test … -only-testing:TercumanTests/HistoryStoreTests …` — expected: FAIL.
- [ ] **Step 3: Implement.** SwiftData models `ConversationRecord` and `ExchangeRecord` (cascade delete); each exchange stores a normalised search string (Arabic diacritics and tatweel removed, `أ إ آ ٱ` folded to `ا`, lower-cased with the Turkish locale); the query is normalised the same way. The saved-conversation screen opens a short session only to replay.
- [ ] **Step 4: Run** record once, review, then the full scheme — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A ios && git commit -m "ios: history and settings"`

---

### Task 14: Signing, device build and device pass

Needs from the user: an Apple Developer account, the team id, and either a Mac with Xcode or signing secrets for the macOS runner.

**Files:**
- Modify: `ios/project.yml` (team, signing, version), `.github/workflows/ios.yml` (optional archive job)
- Create: `docs/reports/ios-device-pass.md`

- [ ] **Step 1: Device build.** Set `DEVELOPMENT_TEAM` from an untracked config, `xcodegen generate`, build and run on the user's iPhone from Xcode, or archive and upload to TestFlight from the runner. Expected: the app launches and reaches the conversation screen against the deployed engine.
- [ ] **Step 2: Device pass with the user**; write each result in `docs/reports/ios-device-pass.md`:
  1. A two-minute `ar`↔`tr` conversation with the phone flat on a table: both texts appear, both voices are heard, nothing is translated back (echo).
  2. Median delay from end of speech to first translated word and to first sound, from the `timing` log lines of the debug build in Console (`firstTextMs − endpointMs` and `firstAudioMs − endpointMs`).
  3. Airplane mode on and off mid-sentence.
  4. An incoming call and Siri mid-conversation.
  5. AirPods connected and disconnected mid-conversation.
  6. Home, lock, and app-switcher kill mid-conversation, then reopening.
  7. Push-to-talk in a noisy place.
  8. VoiceOver on: a full exchange can be followed. Largest non-accessibility text size.
- [ ] **Step 3: Fix** what the pass finds, each fix with a test in the task that owns the code; repeat the failed checks.
- [ ] **Step 4: Run** `swift test --package-path ios/TercumanCore` and the full `xcodebuild test` — expected: both succeed.
- [ ] **Step 5: Commit** — `git add -A && git commit -m "ios: signing, device pass report"`
