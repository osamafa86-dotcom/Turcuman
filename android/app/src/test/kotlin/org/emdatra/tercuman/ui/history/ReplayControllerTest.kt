package org.emdatra.tercuman.ui.history

import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotSame
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.audio.AudioInterruption
import org.emdatra.tercuman.audio.PlaybackEvent
import org.emdatra.tercuman.core.AudioEvent
import org.emdatra.tercuman.core.CaptionKind
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.PlaybackState
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Transport
import org.emdatra.tercuman.core.Voice
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.data.MemorySettingsStore
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.data.SettingsStore
import org.emdatra.tercuman.ui.conversation.FakePlayer
import org.emdatra.tercuman.ui.conversation.FakeRoute
import org.emdatra.tercuman.ui.conversation.READY
import org.emdatra.tercuman.ui.conversation.audioEnd
import org.emdatra.tercuman.ui.conversation.audioStart
import org.emdatra.tercuman.ui.conversation.typeOf
import org.emdatra.tercuman.ui.conversation.wire
import org.junit.Test

private const val LIMIT_REACHED = """{"type":"error","code":"limit_reached","message":"m","fatal":true}"""
private val AR_TR = LanguagePair(Lang.ar, Lang.tr)

/** The first lines of `rent-dialogue`, as saved. */
internal val RENT = listOf(
    SavedExchange(Who.me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?"),
    SavedExchange(Who.guest, "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
)

internal fun helloText(guest: Lang = Lang.tr, mode: ListenMode = ListenMode.ptt, voice: Voice = Voice.calm, rate: Double = 1.0) =
    wire(ClientMsg.Hello(Lang.ar, guest, mode, true, voice, rate))

internal fun speakText(id: String, text: String, lang: Lang) = wire(ClientMsg.Speak(id, text, lang))

internal fun playbackText(id: String, state: PlaybackState) = wire(ClientMsg.Playback(id, state))

internal val BYE = wire(ClientMsg.Bye)

/** An audio event as text: ByteArray has no value equality. */
internal fun describe(e: AudioEvent): String = when (e) {
    is AudioEvent.Start -> "start ${e.id} ${e.sampleRate}"
    is AudioEvent.Chunk -> "chunk ${e.id} ${e.pcm.size}"
    is AudioEvent.End -> "end ${e.id}"
    is AudioEvent.Stop -> "stop ${e.id}"
}

/** A connection that opens at once, records what is sent and when (by [clock]); the test plays the server. */
internal class ScriptedTransport(private val clock: () -> Long) : Transport {
    lateinit var listener: Transport.Listener
    val texts = mutableListOf<String>()
    val times = mutableListOf<Long>()
    var closed = false

    override fun open(listener: Transport.Listener) {
        this.listener = listener
        listener.onOpen()
    }

    override fun sendText(text: String): Boolean {
        texts += text
        times += clock()
        return true
    }

    override fun sendBinary(bytes: ByteArray) = true

    override fun close() {
        closed = true
    }

    private fun of(type: String) = texts.filter { typeOf(it) == type }

    val speaks get() = of("speak")
    val playbacks get() = of("playback")

    /** When `hello` was sent on this connection. */
    val helloAt: Long? get() = texts.indices.firstOrNull { typeOf(texts[it]) == "hello" }?.let { times[it] }

    /** When each `speak` was sent on this connection. */
    val speakTimes: List<Long> get() = texts.indices.filter { typeOf(texts[it]) == "speak" }.map { times[it] }
}

/** One replay controller with fakes for everything around it, on the test's virtual time. */
@OptIn(ExperimentalCoroutinesApi::class)
private class Rig(
    val test: TestScope,
    exchanges: List<SavedExchange> = RENT,
    pair: LanguagePair = AR_TR,
    settings: Settings = Settings(),
    settingsStore: SettingsStore? = null,
) {
    val log = mutableListOf<String>()
    val player = FakePlayer(log)
    val route = FakeRoute(log)
    val store = MemorySettingsStore(settings)
    val slot = SessionSlot()
    val transports = mutableListOf<ScriptedTransport>()

    /** The scope each session was given. */
    val sessionScopes = mutableListOf<CoroutineScope>()

    /** The screen's scope: it runs at once, as `Dispatchers.Main.immediate` does on the main thread. */
    val scope = CoroutineScope(SupervisorJob(test.backgroundScope.coroutineContext.job) + UnconfinedTestDispatcher(test.testScheduler))
    val reported = mutableListOf<ReplayUi>()
    val clock: () -> Long = { test.testScheduler.currentTime }

    val vm = ReplayController(
        pair = pair,
        exchanges = exchanges,
        sessions = { s, hello, p, initial ->
            sessionScopes += s
            SessionClient({ ScriptedTransport(clock).also { transports += it } }, s, hello, p, initial, jitter = { 1.0 })
        },
        slot = slot,
        player = player,
        route = route,
        settingsStore = settingsStore ?: store,
        scope = scope,
        clock = clock,
    )

    init {
        scope.launch { vm.ui.collect { reported += it } }
        test.runCurrent()
    }

    val last get() = transports.last()
    val ui get() = vm.ui.value
    val speaks get() = last.speaks
    val playbacks get() = last.playbacks

    fun serve(vararg json: String) {
        json.forEach { last.listener.onText(it) }
        test.runCurrent()
    }

    fun tap(line: Int) {
        vm.replay(line)
        test.runCurrent()
    }

    /** Taps line [line] and lets the session come online. */
    fun replayOnline(line: Int) {
        tap(line)
        serve(READY)
    }

    fun advance(ms: Long) {
        test.advanceTimeBy(ms)
        test.runCurrent()
    }

    fun report(event: PlaybackEvent) {
        player.report(event)
        test.runCurrent()
    }

    fun binary(size: Int, t: ScriptedTransport = last) {
        t.listener.onBinary(ByteArray(size))
        test.runCurrent()
    }

    fun failed(t: ScriptedTransport = last) {
        t.listener.onFailure(null)
        test.runCurrent()
    }

    fun closed(code: Int, t: ScriptedTransport = last) {
        t.listener.onClosed(code)
        test.runCurrent()
    }

    /** Line [id] plays from start to end over [ms] on the newest connection. */
    fun play(id: String, ms: Long) {
        serve(audioStart(id))
        report(PlaybackEvent.Started(id))
        advance(ms)
        serve(audioEnd(id))
        report(PlaybackEvent.Ended(id))
    }

    /** Everything the player was asked to play, as text. */
    val handled get() = player.handled.map(::describe)
}

/**
 * Ported one for one from the iPhone core's `ReplayControllerTests` (rulings I37–I39, I50, I60), with Android's
 * shapes: virtual time instead of the Swift scheduler, a shared flow of player events instead of one listener.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class ReplayControllerTest {
    // --- opening the session ---

    @Test
    fun `a tap takes the slot and opens a push-to-talk session with the saved pair and the settings`() = runTest {
        val rig = Rig(this, pair = LanguagePair(Lang.ar, Lang.en), settings = Settings(voice = Voice.clear, rate = 1.15, mode = ListenMode.auto))
        // The conversation's session holds the slot and is online.
        val conversationTransport = ScriptedTransport(rig.clock)
        val conversation = SessionClient(
            { conversationTransport }, rig.scope, { ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.auto, true, Voice.calm, 1.0) }, { AR_TR },
        )
        rig.slot.take(conversation)
        conversation.start()
        runCurrent()
        conversationTransport.listener.onText(READY)
        runCurrent()
        assertTrue(rig.transports.isEmpty())
        assertFalse(BYE in conversationTransport.texts)

        rig.tap(0)

        assertEquals(BYE, conversationTransport.texts.last())
        assertTrue(conversationTransport.closed)
        assertEquals(1, rig.transports.size)
        assertEquals(listOf(helloText(guest = Lang.en, voice = Voice.clear, rate = 1.15)), rig.last.texts)
    }

    @Test
    fun `the replay is sent once the session is online`() = runTest {
        val rig = Rig(this)
        rig.tap(0)
        assertEquals(emptyList(), rig.speaks)
        rig.serve(READY)
        assertEquals(listOf(speakText("r1", "Merhaba, ev hâlâ kiralık mı?", Lang.tr)), rig.speaks)
    }

    @Test
    fun `a guest line is replayed in Arabic`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(1)
        assertEquals(listOf(speakText("r1", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.", Lang.ar)), rig.speaks)
    }

    @Test
    fun `settings are read when the session is built`() = runTest {
        val rig = Rig(this)
        rig.store.update { it.copy(voice = Voice.clear, rate = 0.85) }
        runCurrent()
        rig.tap(0)
        assertEquals(listOf(helloText(voice = Voice.clear, rate = 0.85)), rig.last.texts)
    }

    @Test
    fun `a tap before the first settings value waits for it, then opens the session with it`() = runTest {
        val settings = MutableSharedFlow<Settings>()
        val late = object : SettingsStore {
            override val settings: Flow<Settings> = settings
            override suspend fun update(f: (Settings) -> Settings) = Unit
        }
        val rig = Rig(this, settingsStore = late)
        rig.tap(1)
        assertEquals(1, rig.ui.waiting, "the tap is seen at once")
        assertTrue(rig.transports.isEmpty())
        assertEquals(0, rig.route.acquires)
        settings.emit(Settings(voice = Voice.clear))
        runCurrent()
        assertEquals(1, rig.transports.size)
        assertEquals(listOf(helloText(voice = Voice.clear)), rig.last.texts)
        rig.serve(READY)
        assertEquals(listOf(speakText("r1", RENT[1].target, Lang.ar)), rig.speaks)
        assertEquals(1, rig.ui.waiting)
    }

    @Test
    fun `a tap before the first settings value is forgotten by a shut-down`() = runTest {
        val settings = MutableSharedFlow<Settings>()
        val late = object : SettingsStore {
            override val settings: Flow<Settings> = settings
            override suspend fun update(f: (Settings) -> Settings) = Unit
        }
        val rig = Rig(this, settingsStore = late)
        rig.tap(1)
        assertEquals(1, rig.ui.waiting)
        rig.vm.shutDown()
        runCurrent()
        assertNull(rig.ui.waiting, "nothing is left marked as waiting")
        settings.emit(Settings())
        runCurrent()
        assertNull(rig.ui.waiting)
        assertTrue(rig.transports.isEmpty(), "no session is opened")
        assertEquals(0, rig.route.acquires)
    }

    @Test
    fun `further taps use the open session with the next ids`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.tap(1)
        rig.tap(0)
        assertEquals(1, rig.transports.size)
        assertEquals(
            listOf(speakText("r1", RENT[0].target, Lang.tr), speakText("r2", RENT[1].target, Lang.ar), speakText("r3", RENT[0].target, Lang.tr)),
            rig.speaks,
        )
    }

    @Test
    fun `one replay waits and a newer tap replaces it`() = runTest {
        val rig = Rig(this)
        rig.tap(0)
        rig.tap(1)
        rig.tap(1)
        assertEquals(1, rig.transports.size)
        rig.serve(READY)
        assertEquals(listOf(speakText("r1", RENT[1].target, Lang.ar)), rig.speaks)
    }

    @Test
    fun `a line with a grouped number is replayed with its stored text`() = runTest {
        val stored = "Numaram 0532 555 12 34, kira 25.000 lira."
        val rig = Rig(this, listOf(SavedExchange(Who.me, "رقمي 0532 555 12 34", stored)))
        rig.replayOnline(0)
        assertEquals(listOf(speakText("r1", stored, Lang.tr)), rig.speaks)
        assertTrue(rig.speaks.single().none { it.code in setOf(0x2066, 0x2069, 0x00A0) })
        assertFalse(rig.last.texts.joinToString("").contains("\\u2066"))
    }

    // --- the 2000-character limit ---

    @Test
    fun `a translation of 2000 characters can be replayed`() = runTest {
        val text = "a".repeat(2000)
        val rig = Rig(this, listOf(SavedExchange(Who.me, "س", text)))
        assertEquals(listOf(ReplayOffer.enabled), rig.ui.lines.map { it.replay })
        rig.replayOnline(0)
        assertEquals(listOf(speakText("r1", text, Lang.tr)), rig.speaks)
    }

    @Test
    fun `a translation of 2001 characters has its button disabled and a tap does nothing`() = runTest {
        val rig = Rig(this, listOf(SavedExchange(Who.me, "س", "a".repeat(2001)), SavedExchange(Who.guest, "x", "ب".repeat(2001))))
        assertEquals(listOf(ReplayOffer.disabled, ReplayOffer.disabled), rig.ui.lines.map { it.replay })
        rig.tap(0)
        rig.tap(1)
        assertTrue(rig.transports.isEmpty())
        assertEquals(0, rig.route.acquires)
    }

    @Test
    fun `the limit counts UTF-16 units`() = runTest {
        // 1000 characters outside the basic plane are 2000 UTF-16 units; one more is over the limit.
        val grin = String(Character.toChars(0x1F600)).repeat(1000)
        val rig = Rig(this, listOf(SavedExchange(Who.me, "س", grin), SavedExchange(Who.me, "س", grin + "a")))
        assertEquals(listOf(ReplayOffer.enabled, ReplayOffer.disabled), rig.ui.lines.map { it.replay })
    }

    @Test
    fun `a line without translation offers no replay`() = runTest {
        val rig = Rig(this, listOf(SavedExchange(Who.me, "مرحبا", "")) + RENT)
        assertEquals(listOf(ReplayOffer.hidden, ReplayOffer.enabled, ReplayOffer.enabled), rig.ui.lines.map { it.replay })
        rig.tap(0)
        rig.tap(7)
        assertTrue(rig.transports.isEmpty())
    }

    @Test
    fun `the lines carry the saved texts and their Arabic and other text`() = runTest {
        val rig = Rig(this)
        assertEquals(AR_TR, rig.ui.pair)
        assertEquals(listOf(Who.me, Who.guest), rig.ui.lines.map { it.who })
        assertEquals(RENT.map { it.source }, rig.ui.lines.map { it.source })
        assertEquals(RENT.map { it.target }, rig.ui.lines.map { it.target })
        assertEquals(listOf(RENT[0].source, RENT[1].target), rig.ui.lines.map { it.arabic })
        assertEquals(listOf(RENT[0].target, RENT[1].source), rig.ui.lines.map { it.other })
        assertNull(rig.ui.playing)
        assertNull(rig.ui.caption)
    }

    // --- audio ---

    @Test
    fun `audio reaches the player only after the route is acquired`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        assertTrue(rig.route.acquired)
        assertEquals(listOf("player.stopAll", "route.acquire"), rig.log)
        assertEquals(emptyList(), rig.handled)
        rig.serve(audioStart("r1"))
        rig.binary(960)
        rig.serve(audioEnd("r1"))
        assertEquals(listOf("start r1 24000", "chunk r1 960", "end r1"), rig.handled)
    }

    @Test
    fun `a route that cannot be had opens no session`() = runTest {
        val rig = Rig(this)
        rig.route.grants = false
        rig.tap(0)
        assertEquals(1, rig.route.acquires)
        assertTrue(rig.transports.isEmpty())
        rig.route.grants = true
        rig.tap(0)
        assertEquals(1, rig.transports.size)
    }

    @Test
    fun `player events are reported as playback and mark the playing line`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(1)
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        assertEquals(1, rig.ui.playing)
        rig.serve(audioEnd("r1"))
        rig.report(PlaybackEvent.Ended("r1"))
        assertNull(rig.ui.playing)
        assertEquals(listOf(playbackText("r1", PlaybackState.started), playbackText("r1", PlaybackState.ended)), rig.playbacks)
        assertTrue(rig.reported.map { it.playing }.contains(1))
        assertEquals(rig.ui, rig.reported.last())
    }

    @Test
    fun `a tap on the playing line stops it and plays it again`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        rig.tap(0)
        assertEquals("stop r1", rig.handled.last())
        assertNull(rig.ui.playing)
        assertEquals(listOf(playbackText("r1", PlaybackState.ended), speakText("r2", RENT[0].target, Lang.tr)), rig.last.texts.takeLast(2))
    }

    @Test
    fun `a tap on another line replaces the one that plays and its late audio is dropped`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        rig.tap(1)
        assertEquals("stop r1", rig.handled.last())
        assertEquals(speakText("r2", RENT[1].target, Lang.ar), rig.speaks.last())
        val before = rig.handled.size
        rig.binary(960) // still r1's audio
        rig.serve(audioEnd("r1"), audioStart("r2"))
        rig.binary(480)
        assertEquals(listOf("start r2 24000", "chunk r2 480"), rig.handled.drop(before))
    }

    @Test
    fun `a replay sent and not yet playing is replaced by a newer tap`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.tap(1)
        rig.serve(audioStart("r1"))
        rig.binary(960)
        rig.serve(audioEnd("r1"))
        assertFalse("start r1 24000" in rig.handled)
        rig.serve(audioStart("r2"))
        assertEquals("start r2 24000", rig.handled.last())
    }

    @Test
    fun `an interruption silences the player`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        val stops = rig.player.stopAlls
        assertTrue(rig.route.interrupt(AudioInterruption.Began))
        runCurrent()
        assertEquals(stops + 1, rig.player.stopAlls)
        assertNull(rig.ui.playing)
        assertEquals(playbackText("r1", PlaybackState.ended), rig.playbacks.last())
    }

    // --- closing the session when nothing plays ---

    @Test
    fun `the session is stopped 60 seconds after the last playback ended`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        rig.advance(90_000) // a long playback is not cut
        assertFalse(rig.last.closed)
        rig.serve(audioEnd("r1"))
        rig.report(PlaybackEvent.Ended("r1"))
        rig.advance(59_999)
        assertFalse(rig.last.closed)
        assertTrue(rig.route.acquired)
        rig.advance(1)
        assertEquals(BYE, rig.last.texts.last())
        assertTrue(rig.last.closed)
        assertFalse(rig.route.acquired)
        assertEquals(1, rig.route.releases)
    }

    @Test
    fun `the session is stopped 60 seconds after coming online when nothing played`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.advance(59_999)
        assertFalse(rig.last.closed)
        rig.advance(1)
        assertEquals(BYE, rig.last.texts.last())
        assertTrue(rig.last.closed)
    }

    @Test
    fun `a tap restarts the wait so a replay is not cut before it plays`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.advance(29_000) // a younger session than 30 s carries the replay (ruling I60)
        rig.tap(1)
        assertEquals(1, rig.transports.size)
        rig.advance(59_000)
        assertFalse(rig.last.closed)
        rig.advance(1_000)
        assertTrue(rig.last.closed)
    }

    @Test
    fun `the next tap after the stop opens a new session`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.advance(60_000)
        assertEquals(1, rig.transports.size)
        rig.tap(1)
        assertEquals(2, rig.transports.size)
        assertTrue(rig.route.acquired)
        rig.serve(READY)
        assertEquals(listOf(helloText(), speakText("r2", RENT[1].target, Lang.ar)), rig.last.texts)
    }

    @Test
    fun `no stop is due while the connection is down`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.play("r1", 0) // nothing waits to be sent again after the drop
        rig.advance(30_000)
        rig.failed()
        rig.advance(500) // the client reconnects
        assertEquals(2, rig.transports.size)
        rig.advance(40_000) // not online: nothing is due
        assertFalse(rig.last.closed)
        rig.serve(READY)
        rig.advance(59_999)
        assertFalse(rig.last.closed)
        rig.advance(1)
        assertTrue(rig.last.closed)
    }

    @Test
    fun `the scope each session was given is cancelled when the session is stopped`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        val first = rig.sessionScopes.single()
        assertTrue(first.coroutineContext[Job]!!.isActive)
        rig.advance(60_000)
        assertFalse(first.coroutineContext[Job]!!.isActive, "stopped after 60 s")
        rig.replayOnline(1)
        val second = rig.sessionScopes.last()
        rig.vm.shutDown()
        assertFalse(second.coroutineContext[Job]!!.isActive, "stopped when the screen is left")
        assertTrue(rig.scope.coroutineContext[Job]!!.isActive, "the screen's scope is not")
    }

    // --- the player and the route (ruling I37) ---

    @Test
    fun `the player is emptied when a session opens, and the replay reports only its own events`() = runTest {
        val rig = Rig(this)
        val conversationEvents = mutableListOf<PlaybackEvent>()
        rig.scope.launch { rig.player.events.collect { conversationEvents += it } }
        rig.report(PlaybackEvent.Started("u3")) // conversation audio still in the player
        assertEquals(0, rig.player.stopAlls)
        rig.tap(0)
        assertEquals(1, rig.player.stopAlls)
        assertEquals(listOf(PlaybackEvent.Started("u3"), PlaybackEvent.Ended("u3")), conversationEvents) // emptied first
        rig.serve(READY)
        rig.report(PlaybackEvent.Started("r1"))
        assertTrue(rig.route.interrupt(AudioInterruption.Began))
        runCurrent()
        assertEquals(listOf(playbackText("r1", PlaybackState.started), playbackText("r1", PlaybackState.ended)), rig.playbacks)
    }

    @Test
    fun `playback is reported only for the replays it sent`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.report(PlaybackEvent.Started("u7"))
        rig.report(PlaybackEvent.Ended("u7"))
        rig.report(PlaybackEvent.Started("r9"))
        assertEquals(emptyList(), rig.playbacks)
        assertNull(rig.ui.playing)
        assertEquals(0, rig.ui.waiting)
    }

    /** A session in which line 0 plays. */
    private fun TestScope.playing(): Rig {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        return rig
    }

    @Test
    fun `the ended that emptying the player reports at shut-down goes nowhere`() = runTest {
        val rig = playing()
        val stops = rig.player.stopAlls
        rig.vm.shutDown()
        runCurrent()
        assertEquals(stops + 1, rig.player.stopAlls)
        assertEquals(BYE, rig.last.texts.last())
        assertFalse(playbackText("r1", PlaybackState.ended) in rig.playbacks)
    }

    @Test
    fun `the ended that emptying the player reports after an ended connection goes nowhere`() = runTest {
        val rig = playing()
        val sent = rig.last.texts.size
        rig.closed(4401)
        assertFalse(rig.route.acquired)
        assertEquals(sent, rig.last.texts.size)
        assertNull(rig.ui.playing)
    }

    @Test
    fun `the ended that emptying the player reports at the idle stop goes nowhere`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.advance(60_000)
        assertTrue(rig.last.closed)
        rig.report(PlaybackEvent.Started("r1")) // a late report after the stop
        rig.report(PlaybackEvent.Ended("r1"))
        assertEquals(BYE, rig.last.texts.last())
        assertNull(rig.ui.playing)
    }

    // --- the line asked for (ruling I38) ---

    @Test
    fun `the line asked for is waiting until it plays`() = runTest {
        val rig = Rig(this)
        rig.tap(1)
        assertEquals(1, rig.ui.waiting) // connecting
        assertNull(rig.ui.caption, "no caption during the first connection")
        rig.serve(READY)
        assertEquals(1, rig.speaks.size)
        assertEquals(1, rig.ui.waiting) // the speech is being made
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        assertEquals(1, rig.ui.playing)
        assertNull(rig.ui.waiting)
        rig.report(PlaybackEvent.Ended("r1"))
        assertNull(rig.ui.waiting)
    }

    @Test
    fun `a newer tap moves the waiting mark`() = runTest {
        val rig = playing()
        rig.tap(1)
        assertNull(rig.ui.playing)
        assertEquals(1, rig.ui.waiting)
        rig.tap(0)
        assertEquals(0, rig.ui.waiting)
    }

    @Test
    fun `the waiting mark goes with an ended connection and at shut-down`() = runTest {
        val ended = Rig(this)
        ended.tap(0)
        assertEquals(0, ended.ui.waiting)
        ended.closed(4401)
        assertNull(ended.ui.waiting)
        assertEquals(CaptionKind.ended, ended.ui.caption)

        val sentNotPlayed = Rig(this)
        sentNotPlayed.replayOnline(0)
        sentNotPlayed.closed(4429)
        assertNull(sentNotPlayed.ui.waiting)

        val left = Rig(this)
        left.replayOnline(1)
        assertEquals(1, left.ui.waiting)
        left.vm.shutDown()
        runCurrent()
        assertNull(left.ui.waiting)
        assertNull(left.reported.last().waiting)
    }

    // --- a replay lost to a dropped connection (ruling I39) ---

    @Test
    fun `a replay sent and lost to a drop is sent again with the next id`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(1)
        val first = rig.last
        assertEquals(listOf(speakText("r1", RENT[1].target, Lang.ar)), rig.speaks)
        rig.failed(first)
        assertEquals(1, rig.ui.waiting)
        assertEquals(CaptionKind.offline, rig.ui.caption)
        rig.advance(500)
        assertEquals(1, rig.ui.waiting)
        rig.serve(READY)
        assertNotSame(first, rig.last)
        assertEquals(listOf(speakText("r2", RENT[1].target, Lang.ar)), rig.speaks)
        assertEquals(1, rig.ui.waiting)
        assertNull(rig.ui.caption)
        // What still arrives for the abandoned id is ignored; the new one plays.
        rig.serve(audioStart("r1"))
        rig.report(PlaybackEvent.Started("r1"))
        rig.report(PlaybackEvent.Ended("r1"))
        assertFalse("start r1 24000" in rig.handled)
        assertEquals(emptyList(), rig.playbacks)
        assertNull(rig.ui.playing)
        rig.serve(audioStart("r2"))
        rig.report(PlaybackEvent.Started("r2"))
        assertEquals(1, rig.ui.playing)
        assertNull(rig.ui.waiting)
        assertEquals(listOf(playbackText("r2", PlaybackState.started)), rig.playbacks)
    }

    @Test
    fun `a replay lost to a drop is dropped when the connection then ends`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.failed()
        assertEquals(0, rig.ui.waiting)
        rig.advance(500)
        rig.closed(4401)
        assertNull(rig.ui.waiting)
        assertEquals(CaptionKind.ended, rig.ui.caption)
        assertEquals(listOf(helloText()), rig.last.texts)
        rig.advance(120_000)
        assertEquals(2, rig.transports.size)
    }

    @Test
    fun `a replay that started playing is not sent again after a drop`() = runTest {
        val rig = playing()
        rig.failed() // the player is silenced and reports `ended`
        assertNull(rig.ui.waiting)
        assertNull(rig.ui.caption)
        rig.advance(500)
        rig.serve(READY)
        assertEquals(emptyList(), rig.speaks)
    }

    @Test
    fun `a newer tap during the outage replaces the lost replay`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.failed()
        rig.tap(1)
        assertEquals(1, rig.ui.waiting)
        rig.advance(500)
        rig.serve(READY)
        assertEquals(listOf(speakText("r2", RENT[1].target, Lang.ar)), rig.speaks)
    }

    @Test
    fun `a route refused at open leaves no session and nothing to release`() = runTest {
        val rig = Rig(this)
        rig.route.grants = false
        rig.tap(0)
        assertNull(rig.ui.waiting)
        rig.vm.shutDown()
        assertEquals(0, rig.route.releases)
        assertEquals(1, rig.player.stopAlls) // the one at open
    }

    // --- the status caption ---

    @Test
    fun `a waiting replay shows the offline caption while the connection is down`() = runTest {
        val rig = Rig(this)
        rig.tap(0)
        assertNull(rig.ui.caption) // connecting
        rig.failed()
        assertEquals(CaptionKind.offline, rig.ui.caption)
        rig.advance(500)
        rig.serve(READY)
        assertNull(rig.ui.caption)
        assertEquals(listOf(speakText("r1", RENT[0].target, Lang.tr)), rig.speaks)
    }

    @Test
    fun `no caption when nothing waits`() = runTest {
        val rig = playing()
        rig.report(PlaybackEvent.Ended("r1"))
        rig.failed()
        assertNull(rig.ui.caption)
    }

    @Test
    fun `the daily limit drops the waiting replay and shows the limit caption`() = runTest {
        val rig = Rig(this)
        rig.tap(0)
        rig.serve(LIMIT_REACHED)
        rig.closed(4429)
        assertEquals(CaptionKind.limit, rig.ui.caption)
        assertFalse(rig.route.acquired)
        rig.advance(120_000)
        assertEquals(1, rig.transports.size)
        // The next tap starts a new session and the caption goes.
        rig.tap(1)
        assertEquals(2, rig.transports.size)
        assertNull(rig.ui.caption)
        rig.serve(READY)
        assertEquals(listOf(speakText("r1", RENT[1].target, Lang.ar)), rig.speaks)
    }

    @Test
    fun `an ended connection drops the waiting replay and shows the ended caption`() = runTest {
        val rig = Rig(this)
        rig.tap(0)
        rig.closed(4401)
        assertEquals(CaptionKind.ended, rig.ui.caption)
        assertEquals(emptyList(), rig.speaks)
        assertEquals(CaptionKind.ended, rig.reported.last().caption)
    }

    // --- the age of the session a replay is sent on (ruling I60) ---

    @Test
    fun `no replay is sent on a session whose hello is older than 30 seconds when lines follow each other past 120 seconds`() = runTest {
        val rig = Rig(this)
        var taps = 0
        while (rig.clock() <= 120_000) {
            val made = rig.transports.size
            rig.tap(taps % 2)
            taps++
            if (rig.transports.size > made) rig.serve(READY)
            val id = typeOfId(rig.speaks.lastOrNull()) ?: error("tap $taps sent no replay")
            rig.play(id, 10_000)
            rig.advance(40_000) // under the 60 s stop: the session would stay open
        }
        assertTrue(taps >= 3)
        assertEquals(taps, rig.transports.sumOf { it.speakTimes.size })
        for (t in rig.transports) {
            val hello = t.helloAt ?: error("a connection sent no hello")
            for (sent in t.speakTimes) assertTrue(sent - hello <= 30_000, "a replay went out ${sent - hello} ms after its session's hello")
        }
    }

    @Test
    fun `a tap on a session older than 30 seconds ends it and opens a fresh one`() = runTest {
        val rig = Rig(this, settings = Settings(voice = Voice.clear, rate = 1.15, mode = ListenMode.auto))
        rig.replayOnline(0)
        rig.play("r1", 2_000)
        val first = rig.last
        rig.advance(28_001) // 30.001 s after the hello; the 60 s stop is not due
        assertFalse(first.closed)
        assertEquals(0, rig.route.releases)
        rig.tap(1)
        assertEquals(BYE, first.texts.last())
        assertTrue(first.closed)
        assertEquals(2, rig.transports.size)
        assertEquals(listOf(helloText(voice = Voice.clear, rate = 1.15)), rig.last.texts)
        assertEquals(1, rig.route.releases) // the ended session's acquisition, once
        assertTrue(rig.route.acquired) // the new session holds the route
        assertEquals(1, rig.ui.waiting)
        assertNull(rig.ui.caption)
        rig.serve(READY)
        assertEquals(listOf(speakText("r2", RENT[1].target, Lang.ar)), rig.speaks)
        assertEquals(1, first.speaks.size)
        // The slot is this controller's: when the conversation takes it, the new session ends and lets go of the route.
        val conversation = SessionClient(
            { ScriptedTransport(rig.clock) }, rig.scope, { ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.auto, true, Voice.calm, 1.0) }, { AR_TR },
        )
        rig.slot.take(conversation)
        runCurrent()
        assertEquals(BYE, rig.last.texts.last())
        assertFalse(rig.route.acquired)
        assertEquals(2, rig.route.releases)
    }

    @Test
    fun `a tap on a session 30 seconds old or younger uses it`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.play("r1", 2_000)
        rig.advance(28_000) // exactly 30 s after the hello
        rig.tap(1)
        assertEquals(1, rig.transports.size)
        assertFalse(rig.last.closed)
        assertFalse(BYE in rig.last.texts)
        assertEquals(0, rig.route.releases)
        assertEquals(listOf(speakText("r1", RENT[0].target, Lang.tr), speakText("r2", RENT[1].target, Lang.ar)), rig.speaks)
    }

    @Test
    fun `a replay waiting through a drop is not sent on a reconnect whose hello is older than 30 seconds`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        val first = rig.last
        rig.failed(first) // r1 was sent and had not started: it waits again (ruling I39)
        rig.advance(500) // the client reconnects and sends a fresh hello
        val second = rig.last
        assertNotSame(first, second)
        rig.advance(31_000) // its ready comes late
        rig.serve(READY)
        assertEquals(emptyList(), second.speaks)
        assertEquals(BYE, second.texts.last())
        assertTrue(second.closed)
        assertEquals(3, rig.transports.size)
        assertEquals(1, rig.route.releases)
        assertTrue(rig.route.acquired)
        assertEquals(0, rig.ui.waiting)
        rig.serve(READY)
        assertEquals(listOf(speakText("r2", RENT[0].target, Lang.tr)), rig.speaks)
    }

    @Test
    fun `a replay waiting through a drop goes out on the reconnect's fresh hello`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.advance(29_000)
        rig.failed()
        rig.advance(2_000) // past 30 s since the first hello; the reconnect's hello is new
        rig.serve(READY)
        assertEquals(2, rig.transports.size)
        assertEquals(listOf(speakText("r2", RENT[0].target, Lang.tr)), rig.speaks)
        assertEquals(0, rig.route.releases)
    }

    /** Line 0 plays on a session that is 31 s old when line 1 is tapped. */
    private fun TestScope.tapOnAnOldSessionWhilePlaying(): Pair<Rig, ScriptedTransport> {
        val rig = playing()
        val first = rig.last
        rig.advance(31_000)
        rig.tap(1)
        return rig to first
    }

    @Test
    fun `a tap on an old session while a line plays stops it and plays the tapped line on a fresh session`() = runTest {
        val (rig, first) = tapOnAnOldSessionWhilePlaying()
        assertTrue("stop r1" in rig.handled)
        assertNull(rig.ui.playing)
        assertEquals(1, rig.ui.waiting)
        assertEquals(BYE, first.texts.last())
        assertTrue(first.closed)
        assertEquals(2, rig.transports.size)
        rig.serve(READY)
        assertEquals(listOf(speakText("r2", RENT[1].target, Lang.ar)), rig.speaks)
        rig.serve(audioStart("r2"))
        assertEquals("start r2 24000", rig.handled.last())
        rig.report(PlaybackEvent.Started("r2"))
        assertEquals(1, rig.ui.playing)
        assertNull(rig.ui.waiting)
        assertEquals(1, rig.reported.last().playing)
        assertEquals(listOf(playbackText("r2", PlaybackState.started)), rig.playbacks)
    }

    @Test
    fun `the ended old session's late events change nothing`() = runTest {
        val (rig, first) = tapOnAnOldSessionWhilePlaying()
        assertEquals(2, rig.transports.size)
        rig.serve(READY)
        val second = rig.last
        val handled = rig.handled.size
        val reported = rig.reported.size
        val sent = second.texts.size
        val ui = rig.ui
        first.listener.onText(audioStart("r1"))
        first.listener.onBinary(ByteArray(960))
        first.listener.onText(audioEnd("r1"))
        runCurrent()
        rig.report(PlaybackEvent.Started("r1"))
        rig.report(PlaybackEvent.Ended("r1"))
        rig.closed(4408, first)
        assertEquals(handled, rig.handled.size)
        assertEquals(sent, second.texts.size)
        assertFalse(second.closed)
        assertEquals(2, rig.transports.size)
        assertTrue(rig.route.acquired)
        assertEquals(1, rig.route.releases)
        assertEquals(reported, rig.reported.size)
        assertEquals(ui, rig.ui)
        assertEquals(1, rig.ui.waiting)
        assertNull(rig.ui.caption)
    }

    // --- leaving the screen ---

    @Test
    fun `leaving stops the client, silences the player and releases the route`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.report(PlaybackEvent.Started("r1"))
        val mark = rig.log.size
        rig.vm.shutDown()
        runCurrent()
        assertEquals(BYE, rig.last.texts.last())
        assertTrue(rig.last.closed)
        assertEquals(listOf("player.stopAll", "route.release"), rig.log.drop(mark))
        assertFalse(rig.route.acquired)
    }

    @Test
    fun `leaving is idempotent and nothing late changes anything`() = runTest {
        val rig = Rig(this)
        rig.tap(0)
        val first = rig.last
        rig.vm.shutDown()
        runCurrent()
        val stops = rig.player.stopAlls
        val releases = rig.route.releases
        val reported = rig.reported.size
        val ui = rig.ui
        rig.vm.shutDown()
        first.listener.onText(READY)
        first.listener.onText(audioStart("r1"))
        rig.advance(300_000)
        assertEquals(stops, rig.player.stopAlls)
        assertEquals(releases, rig.route.releases)
        assertEquals(1, rig.transports.size)
        assertEquals(emptyList(), first.speaks)
        assertEquals(emptyList(), rig.handled)
        assertEquals(reported, rig.reported.size)
        assertEquals(ui, rig.ui)
    }

    // --- a replay after leaving (ruling I50: a stray disappear must not silence the screen) ---

    @Test
    fun `a replay after shut-down opens a new session and speaks`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        val first = rig.last
        rig.vm.shutDown()
        runCurrent()
        assertEquals(BYE, first.texts.last())
        rig.tap(1)
        assertEquals(2, rig.transports.size)
        assertTrue(rig.route.acquired)
        assertEquals(1, rig.ui.waiting)
        rig.serve(READY)
        assertEquals(listOf(speakText("r2", RENT[1].target, Lang.ar)), rig.speaks)
        assertEquals(1, rig.reported.last().waiting)
    }

    @Test
    fun `a replay after two shut-downs opens one new session`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        rig.vm.shutDown()
        rig.vm.shutDown()
        runCurrent()
        val releases = rig.route.releases
        rig.tap(0)
        assertEquals(2, rig.transports.size)
        assertEquals(releases, rig.route.releases)
        rig.serve(READY)
        assertEquals(listOf(speakText("r2", RENT[0].target, Lang.tr)), rig.speaks)
    }

    @Test
    fun `late events of the closed session are ignored once a new one is open`() = runTest {
        val rig = Rig(this)
        rig.replayOnline(0)
        val first = rig.last
        rig.serve(audioStart("r1"))
        rig.vm.shutDown()
        rig.tap(1)
        rig.serve(READY)
        val second = rig.last
        val handled = rig.handled.size
        // The old connection and the player speak of r1 after the new session opened.
        first.listener.onText(audioStart("r1"))
        first.listener.onText(audioEnd("r1"))
        rig.closed(4401, first)
        rig.report(PlaybackEvent.Started("r1"))
        rig.report(PlaybackEvent.Ended("r1"))
        assertEquals(handled, rig.handled.size)
        assertEquals(emptyList(), second.playbacks)
        assertNull(rig.ui.playing)
        assertEquals(1, rig.ui.waiting)
        assertNull(rig.ui.caption)
        // The old session's idle wait is gone too: only the new one's stop comes, 60 s after its replay was sent.
        rig.advance(59_000)
        assertTrue(second.texts.last() != BYE)
        assertEquals(listOf(speakText("r2", RENT[1].target, Lang.ar)), rig.speaks)
    }

    @Test
    fun `leaving before any replay touches nothing`() = runTest {
        val rig = Rig(this)
        val conversationEvents = mutableListOf<PlaybackEvent>()
        rig.scope.launch { rig.player.events.collect { conversationEvents += it } }
        rig.vm.shutDown()
        assertEquals(0, rig.player.stopAlls)
        assertEquals(0, rig.route.acquires)
        assertEquals(0, rig.route.releases)
        rig.report(PlaybackEvent.Started("u1"))
        assertEquals(listOf<PlaybackEvent>(PlaybackEvent.Started("u1")), conversationEvents)
    }

    /** The id of a `speak` message as sent. */
    private fun typeOfId(text: String?): String? =
        text?.let { Regex("\"id\":\"([^\"]+)\"").find(it)?.groupValues?.get(1) }
}
