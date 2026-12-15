# Tercüman Android App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A native Android app that runs a two-person translated conversation against the Tercüman engine and matches the Figma design.

**Architecture:** Two Gradle modules. `:core` is plain Kotlin with no Android dependency: wire codec, reducer, half-view derivation, strings, and the reconnecting session client; it is proven against the shared fixtures. `:app` is Jetpack Compose plus thin adapters (OkHttp WebSocket, `AudioRecord`, `AudioTrack`, Room, DataStore). All translation logic lives on the engine; the app captures audio, renders state and plays audio.

**Tech Stack:** Kotlin, Gradle (Kotlin DSL, version catalog), Jetpack Compose, Navigation Compose, kotlinx.serialization, kotlinx.coroutines, OkHttp, Room (KSP), DataStore, JUnit 4 + kotlin.test, Turbine, Robolectric, Roborazzi.

**Spec:** `docs/superpowers/specs/2026-12-15-tercuman-v1-design.md` — sections 1, 3, 5, 6, 7, 8.
**Depends on:** Plan 01 Tasks 1–2 (`protocol/fixtures/`, `design/`). Device testing needs the deployed engine of Plan 01 Task 13.

## Global Constraints

- All paths are relative to the repository root; the Android project root is `android/`.
- `applicationId` and namespace `org.emdatra.tercuman` (confirmed by the owner 2026-12-15). `minSdk 26`. `compileSdk`/`targetSdk` = the newest stable platform `sdkmanager` offers at execution, never below 35. Phones only, portrait only (`android:screenOrientation="portrait"`), `android:supportsRtl="true"`.
- Use the newest stable version of every dependency at execution time and pin exact versions in `android/gradle/libs.versions.toml`.
- `:core` must not depend on `android.*` or `androidx.*`.
- Colours, spacing, radii and type come from `design/tokens.json`; interface copy comes from `design/strings.json`. No hex value, dimension from the token scale, or user-visible string is typed a second time in Kotlin without a parity test against those files.
- Font: Readex Pro variable TTF bundled in `res/font/` with its OFL licence file. Western digits everywhere.
- Inside the conversation the owner half is always Ink and right-to-left; the guest half is always Porcelain, left-to-right and rotated 180°. Screens outside the conversation follow the system light/dark setting; Welcome is always Ink.
- Sheets inside the conversation are drawn inside their half (never `ModalBottomSheet` or a dialog window, which would not rotate).
- Audio: capture PCM s16le mono 16 000 Hz in 40 ms frames (1280 bytes); play PCM s16le mono 24 000 Hz.
- The microphone runs only while the conversation screen is visible and the session is not paused. No foreground service, no background recording.
- `ENGINE_URL` and `APP_TOKEN` come from `android/local.properties` or environment variables into `BuildConfig`; neither is committed.
- Permissions: `INTERNET`, `RECORD_AUDIO`, `MODIFY_AUDIO_SETTINGS`. Nothing else.
- Commit after every task. Do not push or open a pull request unless the user asks.

## Review Focus

1. **Microphone permission denied, or revoked while the app is in the background.** Expected: the Microphone screen with a button that opens the app's system settings after a second denial; no crash; conversation opens as soon as permission exists. Tests: Task 12.
2. **Network drops mid-sentence (Wi-Fi to mobile data, lift, airplane mode).** Expected: offline caption on both halves, lines already on screen stay, the open partial line disappears, automatic reconnect with back-off, no duplicated lines. Tests: Task 5.
3. **Audio is taken away (incoming call, another app, Bluetooth headset connects or disconnects).** Expected: the session pauses, the seam shows Paused, resume works with the new route, no stuck `AudioRecord`. Tests: Task 8, Task 9.
4. **The app goes to the background, the screen locks, or the process is killed mid-conversation.** Expected: recording stops at once, the conversation so far is saved, returning shows the conversation screen ready to resume. Tests: Task 9, Task 13.
5. **Long and mixed-direction text at large font sizes.** An Arabic line with a Latin name and digits, a long Turkish word, system font scale 1.3. Expected: nothing clipped or overlapping, the flagged word still underlined on the right glyphs, older lines fade and leave room. Tests: Task 7, Task 10.

---

## File Structure

```
android/
  settings.gradle.kts  build.gradle.kts  gradle/libs.versions.toml  gradlew  local.properties (ignored)
  core/build.gradle.kts
  core/src/main/kotlin/app/tercuman/core/
    Model.kt  Protocol.kt  Reducer.kt  HalfView.kt  Strings.kt  SessionClient.kt  FrameChunker.kt
  core/src/test/kotlin/app/tercuman/core/…Test.kt
  app/build.gradle.kts  app/src/main/AndroidManifest.xml
  app/src/main/kotlin/app/tercuman/
    MainActivity.kt  AppContainer.kt
    net/OkHttpTransport.kt
    audio/MicCapture.kt  audio/PcmPlayer.kt  audio/AudioRouter.kt
    data/HistoryDb.kt  data/HistoryRepository.kt  data/SettingsStore.kt
    ui/theme/Tokens.kt  Theme.kt  Type.kt  Icons.kt
    ui/components/Seam.kt  UtteranceText.kt  StatusCaption.kt  LanguageChip.kt  Buttons.kt  HalfSheet.kt  Rows.kt  Exchange.kt
    ui/conversation/ConversationViewModel.kt  ConversationScreen.kt  Half.kt  FixWordSheet.kt  LanguageSheets.kt  HandheldLayout.kt
    ui/onboarding/WelcomeScreen.kt  MicPermissionScreen.kt
    ui/history/HistoryScreen.kt  SavedConversationScreen.kt  HistoryViewModel.kt
    ui/settings/SettingsScreen.kt
    ui/nav/AppNav.kt
  app/src/main/res/font/readex_pro.ttf  res/drawable/ic_*.xml  res/mipmap-anydpi-v26/ic_launcher.xml
  app/src/test/kotlin/app/tercuman/…      Robolectric, Roborazzi and view-model tests
  app/src/test/snapshots/                 golden images
.github/workflows/android.yml
```

---

### Task 1: Toolchain and project skeleton

**Files:**
- Create: everything under `android/` named `*.gradle.kts`, `gradle/libs.versions.toml`, the Gradle wrapper, `app/src/main/AndroidManifest.xml`, `MainActivity.kt` (empty Compose activity), `core/src/test/kotlin/app/tercuman/core/SmokeTest.kt`, `.github/workflows/android.yml`

- [ ] **Step 1: Install the Android SDK** in the build machine: command-line tools from `dl.google.com`, then `sdkmanager "platform-tools" "platforms;android-<N>" "build-tools;<latest>"`, accept licences, export `ANDROID_HOME`. Record `<N>` and every library version in `libs.versions.toml`.
- [ ] **Step 2: Create the two modules.** `:core` applies `org.jetbrains.kotlin.jvm` and `kotlinx.serialization`; `:app` applies the Android application, Kotlin Android, Compose compiler, KSP and Roborazzi plugins. `:app` reads `ENGINE_URL` and `APP_TOKEN` into `BuildConfig` (empty strings when absent, so CI builds). `core` tests get `systemProperty("repo.root", rootDir.parent)` so they can read `protocol/` and `design/`.
- [ ] **Step 3: Smoke test** `SmokeTest`: `assertTrue(File(System.getProperty("repo.root"), "protocol/fixtures/rent-dialogue.jsonl").exists())`.
- [ ] **Step 4: Run** `cd android && ./gradlew :core:test :app:assembleDebug` — expected: `BUILD SUCCESSFUL`, one test passed, `app/build/outputs/apk/debug/app-debug.apk` exists.
- [ ] **Step 5: Workflow** `.github/workflows/android.yml`: on changes under `android/`, `protocol/`, `design/` — set up JDK 17 or newer and the Android SDK, run `./gradlew :core:test :app:testDebugUnitTest :app:verifyRoborazziDebug :app:assembleDebug`.
- [ ] **Step 6: Commit** — `git add android .github && git commit -m "android: project skeleton and toolchain"`

---

### Task 2: Models and wire codec

**Files:**
- Create: `core/…/Model.kt`, `core/…/Protocol.kt`
- Test: `core/src/test/…/ProtocolTest.kt`

**Interfaces:**
- Produces:

```kotlin
enum class Lang { ar, tr, en }
enum class Who { me, guest }
enum class Phase { idle, hearing, translating, speaking, paused }
enum class Connection { connecting, online, reconnecting, offline }
enum class ListenMode { auto, ptt }
enum class Voice { calm, clear }
@Serializable data class Flag(val n: Int, val start: Int, val end: Int)
data class LanguagePair(val mine: Lang, val guest: Lang)

sealed interface ServerMsg   // Ready, State, Partial, Final, Delta, Translated, Options, Revised, Unflagged,
                             // AudioStart, AudioEnd, Dropped, Error, Timing — fields exactly as spec §3
sealed interface ClientMsg   // Hello, Config, Ptt, Pause, Resume, Playback, Fix, Keep, Speak, Bye

object Wire {
    fun decodeServer(json: String): ServerMsg?      // null for an unknown type or malformed JSON; unknown fields ignored
    fun encodeClient(msg: ClientMsg): String
}
```

- [ ] **Step 1: Write the failing tests**

```kotlin
class ProtocolTest {
    private val fixtures = File(System.getProperty("repo.root"), "protocol/fixtures").listFiles { f -> f.extension == "jsonl" }!!

    @Test fun `every server line of every fixture decodes`() {
        assertEquals(7, fixtures.size)
        fixtures.flatMap { it.readLines() }.map { Json.parseToJsonElement(it).jsonObject }
            .filter { it["dir"]!!.jsonPrimitive.content == "s2c" && "msg" in it }
            .forEach { assertNotNull(Wire.decodeServer(it["msg"].toString()), it.toString()) }
    }
    @Test fun `every client line re-encodes to the same JSON`() {
        fixtures.flatMap { it.readLines() }.map { Json.parseToJsonElement(it).jsonObject }
            .filter { it["dir"]!!.jsonPrimitive.content == "c2s" }
            .forEach { line ->
                val msg = decodeClientForTest(line["msg"].toString())
                assertJsonEquals(line["msg"].toString(), Wire.encodeClient(msg))
            }
    }
    @Test fun `hello carries every field of the spec`() = assertJsonEquals(
        """{"type":"hello","v":1,"mine":"ar","guest":"tr","mode":"auto","speak":true,"voice":"calm","rate":1}""",
        Wire.encodeClient(ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.auto, true, Voice.calm, 1.0)))
    @Test fun `unknown type, unknown field, malformed`() {
        assertNull(Wire.decodeServer("""{"type":"future","x":1}"""))
        assertEquals(ServerMsg.Unflagged("u1"), Wire.decodeServer("""{"type":"unflagged","id":"u1","extra":true}"""))
        assertNull(Wire.decodeServer("{"))
    }
}
```

- [ ] **Step 2: Run** `./gradlew :core:test --tests '*ProtocolTest'` — expected: FAIL, unresolved reference `Wire`.
- [ ] **Step 3: Implement** with kotlinx.serialization: `Json { ignoreUnknownKeys = true; classDiscriminator = "type"; encodeDefaults = true }`, `@SerialName` per message (`"audio.start"`, `"audio.end"`). `decodeClientForTest` and `assertJsonEquals` live in the test source set; `assertJsonEquals` compares parsed JSON and treats numbers as equal when their values are equal (`1` and `1.0`).
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "android core: models and wire codec"`

---

### Task 3: Reducer and fixture conformance

**Files:**
- Create: `core/…/Reducer.kt`
- Test: `core/src/test/…/ReducerTest.kt`, `core/src/test/…/FixtureConformanceTest.kt`

**Interfaces:**
- Consumes: Task 2.
- Produces:

```kotlin
data class Utterance(
    val id: String, val who: Who,
    val sourceLang: Lang, val source: String, val sourceFlags: List<Flag>, val final: Boolean,
    val targetLang: Lang, val target: String, val targetFlags: List<Flag>, val translated: Boolean,
    val options: Map<Int, List<String>>, val failed: String?)
data class ConversationState(
    val connection: Connection = Connection.connecting, val phase: Phase = Phase.idle,
    val who: Who? = null, val playing: String? = null, val utterances: List<Utterance> = emptyList())
fun reduce(state: ConversationState, msg: ServerMsg, pair: LanguagePair): ConversationState
fun ConversationState.toSnapshotJson(): String     // keys sorted, same shape as *.expected.json
```

- [ ] **Step 1: Write the failing tests**

```kotlin
@RunWith(Parameterized::class)
class FixtureConformanceTest(private val name: String) {
    companion object { @JvmStatic @Parameterized.Parameters(name = "{0}") fun names() =
        listOf("rent-dialogue", "fix-a-word", "keep-a-word", "ptt", "pause-resume", "echo-and-noise", "failures") }

    @Test fun `replaying the server lines gives the expected snapshot`() {
        val dir = File(System.getProperty("repo.root"), "protocol/fixtures")
        var state = ConversationState()
        val pair = LanguagePair(Lang.ar, Lang.tr)
        File(dir, "$name.jsonl").readLines().map { Json.parseToJsonElement(it).jsonObject }
            .filter { it["dir"]!!.jsonPrimitive.content == "s2c" && "msg" in it }
            .mapNotNull { Wire.decodeServer(it["msg"].toString()) }
            .forEach { state = reduce(state, it, pair) }
        assertEquals(Json.parseToJsonElement(File(dir, "$name.expected.json").readText()),
                     Json.parseToJsonElement(state.toSnapshotJson()))
    }
}
class ReducerTest {
    @Test fun `revised clears the translation and stops nothing else`() { /* target "", targetFlags empty, options empty, translated false, failed null */ }
    @Test fun `delta for an unknown id is ignored`() { /* state unchanged */ }
    @Test fun `fatal error sets connection offline, non-fatal with id marks the utterance`() { /* … */ }
    @Test fun `targetLang is the other language of the pair`() { /* who=guest → targetLang ar */ }
}
```

- [ ] **Step 2: Run** `./gradlew :core:test --tests '*Reducer*' --tests '*Fixture*'` — expected: FAIL.
- [ ] **Step 3: Implement `reduce`** as one `when (msg)` following the table in spec §5; pure, no side effects.
- [ ] **Step 4: Run** the same command — expected: PASS, seven fixtures.
- [ ] **Step 5: Commit** — `git commit -am "android core: reducer, conformance with shared fixtures"`

---

### Task 4: Half views, captions and strings

**Files:**
- Create: `core/…/HalfView.kt`, `core/…/Strings.kt`
- Test: `core/src/test/…/HalfViewTest.kt`

**Interfaces:**
- Produces:

```kotlin
enum class Side { owner, guest }
enum class Level { live, recent, old }
data class Line(val id: String, val role: Who, val lang: Lang, val text: String, val flags: List<Flag>, val level: Level, val failed: Boolean)
fun halfLines(state: ConversationState, side: Side): List<Line>        // oldest first
data class Caption(val title: String, val body: String? = null)
fun statusCaption(state: ConversationState, side: Side, pair: LanguagePair, strings: Strings): Caption?
class Strings(json: String) {
    fun get(key: String, lang: Lang, args: Map<String, String> = emptyMap()): String   // throws on a missing key
    fun languageName(of: Lang, inLang: Lang): String
}
```

- [ ] **Step 1: Write the failing tests** (state built by replaying `rent-dialogue`)

```kotlin
@Test fun `owner half shows Arabic for both speakers, guest half shows Turkish`() {
    assertEquals(listOf("مرحبا، البيت لسّا للإيجار؟", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.",
        "ممكن أشوفه اليوم بعد العصر؟", "طبعاً، هل الساعة الخامسة مناسبة لك؟"), halfLines(state, Side.owner).map { it.text })
    assertEquals("Tabii, beşte olur mu?", halfLines(state, Side.guest).last().text)
    assertEquals(listOf(Who.me, Who.guest, Who.me, Who.guest), halfLines(state, Side.guest).map { it.role })
}
@Test fun `levels - newest live, two before recent, the rest old`() =
    assertEquals(listOf(Level.old, Level.recent, Level.recent, Level.live), halfLines(state, Side.owner).map { it.level })
@Test fun `a line with no text yet is not shown on that half`() { /* me partial: owner has it, guest does not */ }
@Test fun `flags follow the side - source flags for the speaker's half, target flags for the other`() { /* fix-a-word before fix: owner 21..26, guest 6..14 */ }
@Test fun `captions`() {
    fun cap(phase: Phase, who: Who?, side: Side) = statusCaption(ConversationState(Connection.online, phase, who), side, pair, strings)
    assertEquals(Caption("تكلّم متى شئت", "أترجم كلامك إلى التركية فور سماعه."), cap(Phase.idle, null, Side.owner))
    assertEquals(Caption("İstediğiniz zaman konuşun", "Söylediklerinizi anında Arapçaya çeviririm."), cap(Phase.idle, null, Side.guest))
    assertEquals(Caption("أسمعك…"), cap(Phase.hearing, Who.me, Side.owner))
    assertEquals(Caption("Çeviriyorum…"), cap(Phase.hearing, Who.me, Side.guest))
    assertEquals(Caption("Dinliyorum…"), cap(Phase.hearing, Who.guest, Side.guest))
    assertEquals(Caption("أقرأ الترجمة…"), cap(Phase.speaking, Who.me, Side.owner))
    assertNull(cap(Phase.speaking, Who.me, Side.guest))
    assertEquals(Caption("متوقف مؤقتاً"), cap(Phase.paused, null, Side.owner))
}
@Test fun `offline caption wins over the phase`() { /* connection reconnecting → status.offline on both sides */ }
@Test fun `guest English uses the English strings`() { /* pair ar/en → "Listening…" */ }
```

- [ ] **Step 2: Run** `./gradlew :core:test --tests '*HalfViewTest'` — expected: FAIL.
- [ ] **Step 3: Implement.** `Strings` parses `design/strings.json`; `:core` copies that file into its resources at build time (a Gradle `Copy` into `processResources`), so the app and the tests read the same bytes.
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "android core: half views, captions, strings"`

---

### Task 5: Session client

**Files:**
- Create: `core/…/SessionClient.kt`, `core/…/FrameChunker.kt`
- Test: `core/src/test/…/SessionClientTest.kt`, `core/src/test/…/FrameChunkerTest.kt`

**Interfaces:**
- Produces:

```kotlin
interface Transport {
    fun open(listener: Listener); fun sendText(text: String): Boolean; fun sendBinary(bytes: ByteArray): Boolean; fun close()
    interface Listener { fun onOpen(); fun onText(text: String); fun onBinary(bytes: ByteArray); fun onClosed(code: Int) }
}
sealed interface AudioEvent {
    data class Start(val id: String, val sampleRate: Int) : AudioEvent
    data class Chunk(val id: String, val pcm: ByteArray) : AudioEvent
    data class End(val id: String) : AudioEvent
    data class Stop(val id: String?) : AudioEvent          // revised for the playing id, pause, or disconnect
}
class SessionClient(
    private val newTransport: () -> Transport, private val scope: CoroutineScope,
    private val hello: () -> ClientMsg.Hello, private val pair: () -> LanguagePair,
    private val initial: List<Utterance> = emptyList(),          // saved lines when a conversation is continued
    private val onTiming: (ServerMsg.Timing) -> Unit = {},
    private val jitter: () -> Double = { Random.nextDouble(0.8, 1.2) }) {
    val state: StateFlow<ConversationState>
    val audio: SharedFlow<AudioEvent>
    fun start(); fun stop()
    fun send(msg: ClientMsg): Boolean          // false when offline; nothing is queued
    fun sendAudio(frame: ByteArray)            // dropped silently when offline
}
class FrameChunker(private val frameBytes: Int = 1280) { fun push(bytes: ByteArray, length: Int): List<ByteArray>; fun reset() }
```

- [ ] **Step 1: Write the failing tests** (a `FakeTransport` and `runTest` virtual time; `jitter = { 1.0 }`)

```kotlin
@Test fun `sends hello on open and becomes online on ready`() { /* state.connection: connecting → online */ }
@Test fun `reconnects after 500, 1000, 2000, 4000, 8000, 8000 ms and sends hello each time`() {
    /* close the transport six times; assert the virtual-time gaps and six hellos */ }
@Test fun `jitter scales the delay`() { /* jitter 1.2 → first retry at 600 ms */ }
@Test fun `on disconnect the screen is archived`() {
    /* u1 final and translated with one flag and options, u2 partial; close the transport →
       utterances == [id "1/u1", same source and target, sourceFlags, targetFlags and options empty]; u2 is gone;
       connection reconnecting, phase idle, who null, playing null; AudioEvent.Stop was emitted */ }
@Test fun `after reconnect the new session's u1 is a new line after the archived one`() {
    /* reopen, ready, final u1 "Tabii" → ids ["1/u1", "u1"]; a second drop gives ["1/u1", "2/u1"] */ }
@Test fun `initial utterances are on screen before the first connection and stay first`() { /* ids h/1, h/2, then u1 */ }
@Test fun `timing goes to onTiming and leaves the state unchanged`() { /* … */ }
@Test fun `after reconnect the back-off starts again from 500 ms`() { /* … */ }
@Test fun `close codes 4400, 4401, 4409 and 4429 end in offline with no retry`() { /* advance 60 s, no new transport */ }
@Test fun `close code 4408 reconnects at once (delay 0) and archives the screen`() {
    /* u1 final; close 4408 → a new transport with no virtual time passing, a hello on it; ids ["1/u1"] */ }
@Test fun `a close event from a socket the client already abandoned is ignored`() {
    /* the client gives up on transport A and opens B; after B's ready, A reports close 4409 → still online, no Stop, no retry */ }
@Test fun `binary frames become AudioEvent Chunk for the id of the last audio start`() { /* Start(u1), Chunk(u1), End(u1) */ }
@Test fun `revised for the playing id emits Stop`() { /* … */ }
@Test fun `send returns false and sendAudio is ignored while offline`() { /* … */ }
@Test fun `stop closes the transport and never reconnects`() { /* … */ }
@Test fun `chunker - 1280-byte frames across uneven reads, remainder kept`() {
    val c = FrameChunker()
    assertEquals(0, c.push(ByteArray(1000), 1000).size)
    assertEquals(listOf(1280, 1280), c.push(ByteArray(2000), 2000).map { it.size })   // 440 bytes remain inside
    assertEquals(1, c.push(ByteArray(840), 840).size)
}
```

- [ ] **Step 2: Run** `./gradlew :core:test --tests '*SessionClientTest' --tests '*FrameChunkerTest'` — expected: FAIL.
- [ ] **Step 3: Implement.** All state changes run on one coroutine (a `Channel` of transport events) so the reducer is never entered concurrently. Archiving on disconnect follows spec §5 "Connection".
- [ ] **Step 4: Run** `./gradlew :core:test` — expected: every `:core` test PASS.
- [ ] **Step 5: Commit** — `git commit -am "android core: reconnecting session client"`

---

### Task 6: Theme

**Files:**
- Create: `app/…/ui/theme/Tokens.kt`, `Theme.kt`, `Type.kt`, `Icons.kt`; `app/src/main/res/font/readex_pro.ttf` (+ `OFL.txt` under `app/src/main/assets/licenses/`); `app/src/main/res/drawable/ic_<name>.xml` (25)
- Test: `app/src/test/…/ThemeParityTest.kt`

**Interfaces:**
- Produces:

```kotlin
enum class Mode { Porcelain, Ink }
@Immutable class Palette(/* one Color per token of spec §6, camelCase: surfaceBase, meSolid, flagText, … */)
object Tokens { val porcelain: Palette; val ink: Palette; val space: List<Dp>; val radius: Map<String, Dp> }
val LocalPalette: ProvidableCompositionLocal<Palette>
object Type { val displayHero: TextStyle; val displayLive: TextStyle; /* … the ten styles of spec §6 */ }
@Composable fun TercumanTheme(mode: Mode, content: @Composable () -> Unit)
@Composable fun TercumanIcon(name: String, tint: Color, modifier: Modifier = Modifier)   // name as in design/icons
```

- [ ] **Step 1: Write the failing test**

```kotlin
class ThemeParityTest {
    private val tokens = Json.parseToJsonElement(File(System.getProperty("repo.root"), "design/tokens.json").readText()).jsonObject
    @Test fun `every colour token equals tokens json in both modes`() {
        tokens["color"]!!.jsonObject.forEach { (name, v) ->
            assertEquals(v.jsonObject["porcelain"]!!.jsonPrimitive.content, Tokens.porcelain.hex(name), name)
            assertEquals(v.jsonObject["ink"]!!.jsonPrimitive.content, Tokens.ink.hex(name), name)
        }
    }
    @Test fun `type styles equal tokens json`() { /* weight, size, line for all ten */ }
    @Test fun `every icon in design icons has a drawable`() { /* 25 names → R.drawable.ic_<name> resolves */ }
}
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*ThemeParityTest'` — expected: FAIL.
- [ ] **Step 3: Implement.** Download Readex Pro (variable weight axis) from the Google Fonts repository; one `FontFamily` with weights 400, 500, 600 through `FontVariation.weight`. Convert each `design/icons/*.svg` to a vector drawable with stroke colour `#FF000000`, tinted at use. `app` tests get the same `repo.root` system property as `:core`.
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "android: theme, type, icons with parity tests"`

---

### Task 7: Components

**Files:**
- Create: `app/…/ui/components/Seam.kt`, `UtteranceText.kt`, `StatusCaption.kt`, `LanguageChip.kt`, `Buttons.kt`, `HalfSheet.kt`, `Rows.kt`, `Exchange.kt`
- Test: `app/src/test/…/ComponentsScreenshotTest.kt`, `app/src/test/…/UtteranceTextTest.kt`; goldens under `app/src/test/snapshots/components/`

**Interfaces:**
- Consumes: Task 4 (`Line`, `Caption`), Task 6.
- Produces:

```kotlin
enum class SeamState { Idle, Me, Guest, Paused, Off }
@Composable fun Seam(state: SeamState, onTap: () -> Unit, modifier: Modifier = Modifier)     // the whole band pauses / resumes
@Composable fun ListenButton(state: SeamState, onTap: () -> Unit)                             // Button/Listen, handheld mode
@Composable fun UtteranceText(line: Line, onFlagTap: ((flag: Int) -> Unit)?, modifier: Modifier = Modifier)
@Composable fun StatusCaption(caption: Caption?, role: Who, modifier: Modifier = Modifier)
@Composable fun LanguageChip(label: String, onClick: () -> Unit)
@Composable fun PrimaryButton(label: String, onClick: () -> Unit); @Composable fun SecondaryButton(…); @Composable fun QuietButton(…)
@Composable fun IconButton(icon: String, tonal: Boolean, contentDescription: String, onClick: () -> Unit)
@Composable fun TalkButton(role: Who, held: Boolean, onHold: (Boolean) -> Unit)
@Composable fun ChoiceChip(label: String, selected: Boolean, onClick: () -> Unit)
@Composable fun HalfSheet(visible: Boolean, onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit)   // overlay inside its parent half
@Composable fun SessionRow(…); @Composable fun SettingRow(…); @Composable fun LanguageRow(…); @Composable fun SearchField(…); @Composable fun NavBar(…)
@Composable fun ExchangeBlock(role: Who, text: String, otherLanguage: String, live: Boolean, onReplay: (() -> Unit)?)
```

- [ ] **Step 1: Write the failing tests**

```kotlin
@RunWith(RobolectricTestRunner::class) @GraphicsMode(GraphicsMode.Mode.NATIVE) @Config(qualifiers = "w412dp-h915dp-xxhdpi")
class ComponentsScreenshotTest {
    @get:Rule val rule = createComposeRule()
    @Test fun seam_all_states_ink() = shot("seam_ink") { Column { SeamState.entries.forEach { Seam(it, {}) } } }
    @Test fun utterance_levels_me_and_guest_rtl_and_ltr() = shot("utterance") { /* Me/Guest × live/recent/old × ar/tr, Ink and Porcelain */ }
    @Test fun utterance_flagged() = shot("utterance_flagged") { /* "ممكن أشوفه اليوم بعد القصر؟" 21..26 and "Bugün saraydan sonra…" 6..14 */ }
    @Test fun utterance_mixed_direction_scale_1_3() = shot("utterance_mixed") { /* "اتصل بـ Mehmet Yılmaz على 0532 555 12 34" at fontScale 1.3 */ }
    @Test fun buttons_chips_rows_both_modes() = shot("controls") { /* every control once per mode */ }
}
class UtteranceTextTest {
    @Test fun `tapping the flagged word calls onFlagTap with its n, tapping elsewhere does not`() { /* performTouchInput at the flag's bounds */ }
    @Test fun `the flagged range is underlined and uses flag text colour`() { /* inspect the AnnotatedString spans: 21..26 */ }
    @Test fun `flag offsets outside the text are ignored, not a crash`() { /* Flag(0, 90, 99) */ }
}
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*UtteranceTextTest'` — expected: FAIL.
- [ ] **Step 3: Implement** each component against its Figma component (node ids in spec §8; read exact paddings, sizes and states with the Figma design-context tool). The owner marker is a diamond, the guest marker a circle. `UtteranceText` builds an `AnnotatedString` with underline and `flagText` colour on flagged ranges and resolves taps with `TextLayoutResult.getOffsetForPosition`. `TalkButton` reports press and release through `pointerInput` and still fires release on cancellation.
- [ ] **Step 4: Record and review goldens.** Run `./gradlew :app:recordRoborazziDebug`, open every image under `app/src/test/snapshots/components/` beside the matching Figma component board, fix differences, record again. Then `./gradlew :app:testDebugUnitTest :app:verifyRoborazziDebug` — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A android && git commit -m "android: components with golden images"`

---

### Task 8: Audio

**Files:**
- Create: `app/…/audio/MicCapture.kt`, `PcmPlayer.kt`, `AudioRouter.kt`
- Test: `app/src/test/…/PcmPlayerTest.kt`, `app/src/test/…/AudioRouterTest.kt`

**Interfaces:**
- Consumes: `FrameChunker`, `AudioEvent` (Task 5).
- Produces:

```kotlin
class MicCapture(private val chunker: FrameChunker = FrameChunker()) {
    fun start(onFrame: (ByteArray) -> Unit): Boolean      // false if AudioRecord cannot initialise
    fun stop()
}
interface PcmSink { fun open(sampleRate: Int); fun write(pcm: ByteArray); fun framesPlayed(): Long; fun flush(); fun release() }
class PcmPlayer(private val sink: PcmSink, private val scope: CoroutineScope) {
    val events: SharedFlow<PlaybackEvent>                 // Started(id), Ended(id)
    fun handle(event: AudioEvent)
    fun stopAll()
}
class AudioRouter(context: Context) {
    val interruptions: Flow<Unit>                         // focus lost, call started, route removed
    fun acquire(): Boolean; fun release()
}
```

- [ ] **Step 1: Write the failing tests** (a `FakeSink` whose `framesPlayed` the test advances)

```kotlin
@Test fun `Started is emitted when the first frame of an id has played, Ended when all of its frames have`() { /* Start(u1), Chunk 4800 bytes ×2, End(u1); advance framesPlayed to 1 → Started; to 4800 → Ended */ }
@Test fun `two utterances queue - Ended u1 comes before Started u2`() { /* … */ }
@Test fun `Stop flushes the sink and emits Ended for the playing id only once`() { /* … */ }
@Test fun `chunks for an id that was stopped are discarded`() { /* Stop(u1) then late Chunk(u1) → sink.write not called */ }
@Test fun `router - focus loss and a becoming-noisy broadcast both emit one interruption`() { /* Robolectric shadows */ }
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*PcmPlayerTest' --tests '*AudioRouterTest'` — expected: FAIL.
- [ ] **Step 3: Implement.** `MicCapture`: `AudioRecord` with source `VOICE_COMMUNICATION`, 16 000 Hz, mono, 16-bit, on its own thread; enable `AcousticEchoCanceler` and `NoiseSuppressor` when available. The real `PcmSink` is an `AudioTrack` in stream mode, 24 000 Hz mono 16-bit, usage `USAGE_VOICE_COMMUNICATION`. `AudioRouter.acquire`: audio mode `MODE_IN_COMMUNICATION`, transient audio focus, route to the loudspeaker (`setCommunicationDevice` on API 31+, `isSpeakerphoneOn` below) unless a wired or Bluetooth headset is connected; `release` restores everything. Routing playback through the communication path is what gives the platform echo canceller its reference signal.
- [ ] **Step 4: Run** the same command — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "android: microphone capture, PCM player, audio routing"`

---

### Task 9: Conversation view-model and transport

**Files:**
- Create: `app/…/net/OkHttpTransport.kt`, `app/…/AppContainer.kt`, `app/…/data/SettingsStore.kt`, `app/…/ui/conversation/ConversationViewModel.kt`
- Test: `app/src/test/…/ConversationViewModelTest.kt`, `app/src/test/…/OkHttpTransportTest.kt`

**Interfaces:**
- Consumes: Tasks 4, 5, 8.
- Produces:

```kotlin
data class Settings(val speak: Boolean = true, val voice: Voice = Voice.calm, val rate: Double = 1.0, val mode: ListenMode = ListenMode.auto,
                    val guest: Lang = Lang.tr, val layoutHandheld: Boolean = false, val saveHistory: Boolean = true, val onboarded: Boolean = false)
class SettingsStore(context: Context) { val settings: Flow<Settings>; suspend fun update(f: (Settings) -> Settings) }

data class ConversationUi(val owner: List<Line>, val guest: List<Line>, val ownerCaption: Caption?, val guestCaption: Caption?,
                          val seam: SeamState, val pair: LanguagePair, val mode: ListenMode, val handheld: Boolean,
                          val canReplayForGuest: Boolean, val fix: FixUi?)
data class FixUi(val id: String, val flag: Int, val heard: String, val options: List<String>)
class ConversationViewModel(/* SessionClient factory, MicCapture, PcmPlayer, AudioRouter, SettingsStore, HistoryRepository, Strings */) : ViewModel() {
    val ui: StateFlow<ConversationUi>
    fun onVisible(); fun onHidden()
    fun toggleListening()                       // pause / resume
    fun talk(who: Who, down: Boolean)
    fun openFix(id: String, flag: Int); fun chooseFix(replacement: String); fun keepWord(); fun dismissFix()
    fun setGuestLanguage(lang: Lang); fun setHandheld(on: Boolean)
    fun replay(text: String, lang: Lang)        // speak with the next id r1, r2, …
    fun replayForGuest()                        // the latest translation that was spoken to the guest
    fun continueSaved(id: Long)                 // seed the saved lines as h/1, h/2, …; use the saved pair; save into the same id
}
class OkHttpTransport(client: OkHttpClient, url: String, token: String, installId: String) : Transport
```

- [ ] **Step 1: Write the failing tests** (fakes for every collaborator)

```kotlin
@Test fun `onVisible starts session and microphone, onHidden stops both and sends pause first`() { /* order of calls */ }
@Test fun `microphone frames go to the session only while not paused`() { /* … */ }
@Test fun `player Started and Ended are reported as playback messages`() { /* Playback("u1","started") then ("u1","ended") */ }
@Test fun `seam state - Idle, Me and Guest follow who while hearing, translating or speaking, Paused, Off in ptt mode and when not online`() { /* … */ }
@Test fun `replayForGuest sends speak r1 with the latest translation spoken to the guest, the next replay is r2`() {
    /* after rent-dialogue: Speak("r1", "Bugün ikindiden sonra görebilir miyim?", Lang.tr) */ }
@Test fun `canReplayForGuest is false until an utterance of me is translated`() { /* … */ }
@Test fun `continueSaved shows the saved lines first, uses the saved pair and saves into the same conversation`() { /* ids h/1.. */ }
@Test fun `an audio interruption pauses the session and releases the microphone`() { /* interruptions.emit(Unit) → Pause sent, mic.stop() */ }
@Test fun `chooseFix sends fix and closes the sheet, keepWord sends keep`() { /* Fix("u1",0,"العصر") */ }
@Test fun `fix sheet shows the heard word and the two options once they arrive`() { /* FixUi("u1",0,"القصر",["العصر","الظهر"]) */ }
@Test fun `changing the guest language sends config and updates settings`() { /* Config(guest = en) */ }
@Test fun `push-to-talk sends ptt down and up for the pressed side only in ptt mode`() { /* … */ }
@Test fun `transport sends Authorization and X-Install-Id headers and maps close codes`() { /* MockWebServer */ }
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*ConversationViewModelTest' --tests '*OkHttpTransportTest'` — expected: FAIL.
- [ ] **Step 3: Implement.** `AppContainer` is a hand-written object graph created in `Application.onCreate`; the install id is a random UUID stored in DataStore. `onHidden` is called from `Lifecycle.Event.ON_STOP`. Debug builds pass an `onTiming` that writes the numbers of each `timing` message to logcat under the tag `tercuman.timing` (numbers only, never text).
- [ ] **Step 4: Run** `./gradlew :app:testDebugUnitTest` — expected: PASS.
- [ ] **Step 5: Commit** — `git commit -am "android: conversation view-model and WebSocket transport"`

---

### Task 10: Conversation screen

**Files:**
- Create: `app/…/ui/conversation/ConversationScreen.kt`, `Half.kt`
- Test: `app/src/test/…/ConversationScreenshotTest.kt`, `app/src/test/…/ConversationScreenTest.kt`; goldens under `snapshots/conversation/`

**Interfaces:**
- Consumes: Task 7 components, Task 9 `ConversationUi`.
- Produces: `@Composable fun ConversationScreen(ui: ConversationUi, actions: ConversationActions)`, `@Composable fun Half(side: Side, lines: List<Line>, caption: Caption?, controls: @Composable RowScope.() -> Unit, onFlagTap: ((id: String, flag: Int) -> Unit)?)`, and `interface ConversationActions { fun toggleListening(); fun openHistory(); fun openSettings(); fun toggleLayout(); fun openMyLanguage(); fun openGuestLanguage(); fun replayForGuest(); fun openFix(id: String, flag: Int); fun talk(who: Who, down: Boolean) }`.

- [ ] **Step 1: Write the failing tests**

```kotlin
@Test fun ready() = shot("ready") { /* empty state, idle captions on both halves — Figma iOS 03 */ }
@Test fun i_speak() = shot("i_speak") { /* rent-dialogue replayed to u3 partial — Figma Android A1 */ }
@Test fun guest_replies() = shot("guest_replies") { /* full rent-dialogue — Figma iOS 05 */ }
@Test fun offline() = shot("offline") { /* connection reconnecting: seam Off, offline captions */ }
@Test fun long_conversation_font_scale_1_3() = shot("long_1_3") { /* twelve utterances, fontScale 1.3 */ }

@Test fun `the guest half is rotated 180 degrees and its controls still receive taps`() {
    /* tap the guest language chip at its on-screen position → openGuestLanguage called once */ }
@Test fun `tapping the seam toggles listening; history, layout and settings on the owner half call their actions`() { /* … */ }
@Test fun `the guest's speaker button calls replayForGuest and is disabled when canReplayForGuest is false`() { /* … */ }
@Test fun `the newest line is nearest the seam on both halves and the list sticks to it when a line is added`() { /* bounds of last line vs seam */ }
@Test fun `tapping the flagged word on the owner half opens the fix sheet, on the guest half it does nothing`() { /* … */ }
@Test fun `talkback - each half is a pane titled with its language, each line reads speaker then text`() { /* semantics assertions */ }
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*ConversationScreenTest'` — expected: FAIL.
- [ ] **Step 3: Implement.** A `Column` of guest half, seam band (112 dp), owner half; the two halves share the remaining height equally. Guest half: `Modifier.graphicsLayer { rotationZ = 180f }`, `TercumanTheme(Mode.Porcelain)`, `LayoutDirection.Ltr`. Owner half: `TercumanTheme(Mode.Ink)`, `LayoutDirection.Rtl`. Each half is a controls row at its outer edge and, between that row and the seam, a `LazyColumn` with `reverseLayout = true` so the newest line sits by the seam; older lines fade to the surface colour under the controls row. Controls rows as in spec §5 "Controls": owner — language chip at the leading edge, then `history`, `layout-facing`, `settings` icon buttons at the trailing edge; guest — language chip at the leading edge, `speaker` icon button at the trailing edge. The activity sets `keepScreenOn` while this screen is shown. Compare each golden with `design/reference/` before accepting it.
- [ ] **Step 4: Run** `./gradlew :app:recordRoborazziDebug` once, review, then `./gradlew :app:testDebugUnitTest :app:verifyRoborazziDebug` — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A android && git commit -m "android: conversation screen"`

---

### Task 11: Fix sheet, language sheets, push-to-talk, handheld

**Files:**
- Create: `app/…/ui/conversation/FixWordSheet.kt`, `LanguageSheets.kt`, `HandheldLayout.kt`
- Modify: `ConversationScreen.kt`
- Test: `app/src/test/…/SheetsScreenshotTest.kt`, `app/src/test/…/SheetsTest.kt`

- [ ] **Step 1: Write the failing tests**

```kotlin
@Test fun fix_a_word() = shot("fix_a_word") { /* Figma Android A2 / iOS 06: heard القصر, chips العصر الظهر أكتبها بنفسي, button الكلمة صحيحة */ }
@Test fun languages_mine() = shot("languages_mine") { /* iOS 07: Arabic selected, others as "soon" rows */ }
@Test fun languages_guest() = shot("languages_guest") { /* iOS 08: inside the rotated half, native names Türkçe / English */ }
@Test fun push_to_talk() = shot("push_to_talk") { /* iOS 09: seam Off, two talk buttons, hold captions */ }
@Test fun handheld() = shot("handheld") { /* iOS 10: single orientation, Exchange blocks, listen button */ }

@Test fun `choosing an alternative calls chooseFix with it`() { /* "العصر" */ }
@Test fun `type it myself shows a field, confirming sends the typed word, an empty field cannot be confirmed`() { /* … */ }
@Test fun `the sheet lists two options only after they arrive and shows a progress row before`() { /* … */ }
@Test fun `holding the guest talk button calls talk(guest,true), releasing or sliding off calls talk(guest,false)`() { /* … */ }
@Test fun `system back closes an open sheet before leaving the screen`() { /* BackHandler */ }
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*SheetsTest'` — expected: FAIL.
- [ ] **Step 3: Implement** with `HalfSheet` from Task 7. The owner's sheets open in the owner half in Ink; the guest language sheet opens in the guest half in Porcelain and inherits its rotation. Handheld mode replaces the split layout with one Ink, right-to-left screen: a controls row (`settings`, `layout-handheld`, `history`, then both language chips), a list of `ExchangeBlock`s with replay, and `ListenButton` at the bottom.
- [ ] **Step 4: Run** record, review against `design/reference/`, then `./gradlew :app:testDebugUnitTest :app:verifyRoborazziDebug` — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A android && git commit -m "android: fix sheet, language sheets, push-to-talk, handheld mode"`

---

### Task 12: Welcome, microphone permission, navigation

**Files:**
- Create: `app/…/ui/onboarding/WelcomeScreen.kt`, `MicPermissionScreen.kt`, `app/…/ui/nav/AppNav.kt`
- Modify: `MainActivity.kt`
- Test: `app/src/test/…/OnboardingTest.kt`, `OnboardingScreenshotTest.kt`

**Interfaces:**
- Produces: routes `welcome`, `mic`, `conversation?saved={id}` (`saved` optional), `history`, `saved/{id}`, `settings`; `@Composable fun AppNav(container: AppContainer)`.

- [ ] **Step 1: Write the failing tests**

```kotlin
@Test fun welcome() = shot("welcome") { /* iOS 01, always Ink */ }
@Test fun microphone() = shot("microphone") { /* iOS 02 */ }
@Test fun `first launch starts at welcome, later launches at conversation`() { /* settings.onboarded */ }
@Test fun `start leads to the microphone screen when permission is missing, straight to conversation when granted`() { /* shadow permission */ }
@Test fun `allow requests RECORD_AUDIO, granted opens the conversation`() { /* … */ }
@Test fun `after a permanent denial the allow button opens the app's system settings screen`() { /* intent ACTION_APPLICATION_DETAILS_SETTINGS */ }
@Test fun `not now leaves the app usable - history and settings open, conversation shows the microphone screen`() { /* … */ }
@Test fun `permission revoked while in background - returning to conversation shows the microphone screen, no crash`() { /* … */ }
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*OnboardingTest'` — expected: FAIL.
- [ ] **Step 3: Implement** with Navigation Compose; the conversation route checks the permission every time it becomes visible.
- [ ] **Step 4: Run** record, review, `./gradlew :app:testDebugUnitTest :app:verifyRoborazziDebug` — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A android && git commit -m "android: welcome, microphone permission, navigation"`

---

### Task 13: History and settings

**Files:**
- Create: `app/…/data/HistoryDb.kt`, `HistoryRepository.kt`, `app/…/ui/history/HistoryScreen.kt`, `SavedConversationScreen.kt`, `HistoryViewModel.kt`, `app/…/ui/settings/SettingsScreen.kt`
- Modify: `ConversationViewModel.kt` (save on change)
- Test: `app/src/test/…/HistoryRepositoryTest.kt`, `HistoryScreensTest.kt`, `SettingsScreenTest.kt`, screenshot tests

**Interfaces:**
- Produces:

```kotlin
data class SavedConversation(val id: Long, val startedAt: Long, val mine: Lang, val guest: Lang, val title: String, val count: Int)
data class SavedExchange(val who: Who, val source: String, val target: String)
class HistoryRepository(db: HistoryDb) {
    fun list(query: String): Flow<List<SavedConversation>>              // newest first; query matches source or target
    suspend fun exchanges(id: Long): List<SavedExchange>
    suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long   // upsert
    suspend fun delete(id: Long); suspend fun deleteAll()
}
```

- [ ] **Step 1: Write the failing tests**

```kotlin
@Test fun `save then list - title is the first source line, count is the number of exchanges`() { /* rent-dialogue → "مرحبا، البيت لسّا للإيجار؟", 4 */ }
@Test fun `saving again with the same id updates in place`() { /* one row */ }
@Test fun `search matches Arabic and Turkish text, ignoring Arabic diacritics and case`() { /* "ايجار" finds it, "KİRALIK" finds it */ }
@Test fun `delete one, delete all`() { /* … */ }
@Test fun `a conversation with no translated utterance is not saved, and nothing is saved when the setting is off`() { /* view-model test */ }
@Test fun `the conversation is saved when the screen is hidden and after each translated utterance`() { /* … */ }
@Test fun history() = shot("history") { /* Android A3 */ }
@Test fun saved_conversation() = shot("saved") { /* iOS 12 */ }
@Test fun settings_ink() = shot("settings") { /* iOS 13 */ }
@Test fun `replay on a saved line sends speak with the stored translation and its language`() { /* Speak("r1", "Merhaba, ev hâlâ kiralık mı?", tr) */ }
@Test fun `delete all asks for confirmation first`() { /* … */ }
@Test fun `swiping a row to its trailing edge deletes that conversation, and TalkBack is offered the same action`() { /* … */ }
@Test fun `copy puts the source and translation of every exchange on the clipboard`() {
    /* starts with "مرحبا، البيت لسّا للإيجار؟\nMerhaba, ev hâlâ kiralık mı?\n\n" */ }
@Test fun `continue opens the conversation route with saved = this id`() { /* … */ }
@Test fun `settings rows write through - speak, voice, rate, mode, save`() { /* SettingsStore values */ }
```

- [ ] **Step 2: Run** `./gradlew :app:testDebugUnitTest --tests '*History*' --tests '*Settings*'` — expected: FAIL.
- [ ] **Step 3: Implement.** Room entities `conversation` and `exchange` (foreign key, cascade delete); each exchange also stores a normalised search column (Arabic diacritics and tatweel removed, `أ إ آ ٱ` folded to `ا`, lower-cased with the Turkish locale) queried with `LIKE`; the query is normalised the same way. The saved-conversation screen opens a short session only to replay.
- [ ] **Step 4: Run** record, review, `./gradlew :app:testDebugUnitTest :app:verifyRoborazziDebug` — expected: PASS.
- [ ] **Step 5: Commit** — `git add -A android && git commit -m "android: history and settings"`

---

### Task 14: Release build and device pass

**Files:**
- Modify: `app/build.gradle.kts` (release type with R8, signing from environment), `app/proguard-rules.pro`, launcher icon from `design/brand/app-icon.svg`
- Create: `docs/reports/android-device-pass.md`

- [ ] **Step 1: Release build.** `./gradlew :app:assembleRelease` with `ENGINE_URL` and `APP_TOKEN` set — expected: `BUILD SUCCESSFUL`; install the APK and confirm it launches (serialization classes survive R8).
- [ ] **Step 2: Device pass with the user** on a real phone against the deployed engine; write each result in `docs/reports/android-device-pass.md`:
  1. A two-minute `ar`↔`tr` conversation with the phone flat on a table at normal speaking distance: both texts appear, both voices are heard, nothing is translated back (echo).
  2. Median delay from end of speech to first translated word and to first sound, from the `tercuman.timing` lines of the debug build in logcat (`firstTextMs − endpointMs` and `firstAudioMs − endpointMs`).
  3. Airplane mode on and off mid-sentence.
  4. An incoming call mid-conversation.
  5. Bluetooth headset connected and disconnected mid-conversation.
  6. Home button, screen lock, and force-stop mid-conversation, then reopening.
  7. Push-to-talk in a noisy place.
  8. TalkBack on: a full exchange can be followed. System font scale 1.3.
- [ ] **Step 3: Fix** what the pass finds, each fix with a test in the task that owns the code; repeat the failed checks.
- [ ] **Step 4: Run** `./gradlew :core:test :app:testDebugUnitTest :app:verifyRoborazziDebug :app:assembleRelease` — expected: `BUILD SUCCESSFUL`.
- [ ] **Step 5: Commit** — `git add -A && git commit -m "android: release build and device pass report"`
