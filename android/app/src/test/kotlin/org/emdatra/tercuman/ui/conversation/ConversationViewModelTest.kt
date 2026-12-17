package org.emdatra.tercuman.ui.conversation

import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.job
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.audio.AudioInterruption
import org.emdatra.tercuman.audio.PlaybackEvent
import org.emdatra.tercuman.core.AudioEvent
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.CaptionKind
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.EndReason
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.PlaybackState
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Voice
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.data.MemoryHistoryStore
import org.emdatra.tercuman.data.MemorySettingsStore
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.ui.components.SeamState
import org.junit.Test

private val STRINGS = Strings.load()
private val AR_TR = LanguagePair(Lang.ar, Lang.tr)
private val AR_EN = LanguagePair(Lang.ar, Lang.en)

// fix-a-word: the flagged word is "القصر" (characters 21 to 26).
private const val HEARD = "ممكن أشوفه اليوم بعد القصر؟"
private val FINAL_FLAGGED = final("u1", HEARD, flags = """[{"n":0,"start":21,"end":26}]""")

private val CONTROL = Regex("^(mic|route|player|send (pause|resume|bye))")

/** One view-model with fakes for everything around it, on the test's virtual time; the clock is [clock]. */
@OptIn(ExperimentalCoroutinesApi::class)
private class Rig(
    val test: TestScope,
    settings: Settings = Settings(),
    val history: HistoryStore = MemoryHistoryStore(),
) {
    val log = mutableListOf<String>()
    val transports = mutableListOf<FakeTransport>()
    val mic = FakeMic(log)
    val player = FakePlayer(log)
    val route = FakeRoute(log)
    val store = MemorySettingsStore(settings)
    val slot = SessionSlot()
    val undecoded = mutableListOf<Int>()
    var clock = 0L

    /** The view-model's scope runs at once, as `Dispatchers.Main.immediate` does on the main thread. */
    val scope = CoroutineScope(SupervisorJob(test.backgroundScope.coroutineContext.job) + UnconfinedTestDispatcher(test.testScheduler))

    /** Outlives the view-model, as the container's scope does. */
    val saveScope = CoroutineScope(SupervisorJob(test.backgroundScope.coroutineContext.job) + UnconfinedTestDispatcher(test.testScheduler))

    val vm = ConversationViewModel(
        sessions = { scope, hello, pair, initial ->
            SessionClient({ FakeTransport(log).also { transports += it } }, scope, hello, pair, initial, jitter = { 1.0 })
        },
        slot = slot,
        mic = mic,
        player = player,
        route = route,
        settingsStore = store,
        history = history,
        strings = STRINGS,
        now = { clock },
        scope = scope,
        saveScope = saveScope,
        onUndecoded = { undecoded += it },
    )

    init {
        test.runCurrent()
    }

    val last get() = transports.last()
    val ui get() = vm.ui.value

    fun serve(vararg json: String) {
        json.forEach { last.listener.onText(it) }
        test.runCurrent()
    }

    fun serveFixture(name: String) {
        for (line in serverLines(name)) {
            if (line is String) last.listener.onText(line) else last.listener.onBinary(ByteArray(line as Int))
        }
        test.runCurrent()
    }

    fun online() {
        vm.onVisible()
        test.runCurrent()
        serve(READY)
    }

    /** The network fails; the client retries after its back-off (see [retry]). */
    fun drop() {
        last.listener.onFailure(null)
        test.runCurrent()
    }

    fun close(code: Int) {
        last.listener.onClosed(code)
        test.runCurrent()
    }

    /** The client's back-off: 500 ms after the first drop, 1000 ms after the second (jitter is 1 here). */
    fun retry(ms: Long = 500) {
        test.advanceTimeBy(ms)
        test.runCurrent()
    }

    /** What the view-model did to the microphone, player and route, and the pause, resume and bye it sent, since [mark]. */
    fun controls(mark: Int): List<String> = log.drop(mark).filter { CONTROL.containsMatchIn(it) }

    fun act(action: () -> Unit): List<String> {
        val mark = log.size
        action()
        test.runCurrent()
        return controls(mark)
    }

    fun sent(t: FakeTransport = last) = t.texts.toList()
}

/** A history whose saves wait until [gate] is completed, as a database's might. */
private class GatedHistoryStore(private val inner: MemoryHistoryStore = MemoryHistoryStore()) : HistoryStore by inner {
    val gate = CompletableDeferred<Unit>()

    override suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long {
        gate.await()
        return inner.save(id, startedAt, pair, exchanges)
    }
}

/** A history in memory that records every save it is asked for: the id given and the number of exchanges. */
private class CountingHistoryStore(val inner: MemoryHistoryStore = MemoryHistoryStore()) : HistoryStore by inner {
    val saves = mutableListOf<Pair<Long?, Int>>()

    override suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long {
        saves += id to exchanges.size
        return inner.save(id, startedAt, pair, exchanges)
    }
}

/** A history whose saves fail. */
private class FailingHistoryStore(private val inner: MemoryHistoryStore = MemoryHistoryStore()) : HistoryStore by inner {
    var attempts = 0

    override suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long {
        attempts++
        throw IllegalStateException("the disk is full")
    }
}

/** A history whose reads of one saved conversation fail, one kind at a time. */
private class UnreadableHistoryStore(val inner: MemoryHistoryStore = MemoryHistoryStore()) : HistoryStore by inner {
    var failConversation = false
    var failExchanges = false

    override suspend fun conversation(id: Long) =
        if (failConversation) throw IllegalStateException("the database cannot be read") else inner.conversation(id)

    override suspend fun exchanges(id: Long) =
        if (failExchanges) throw IllegalStateException("the database cannot be read") else inner.exchanges(id)
}

private fun hello(guest: Lang = Lang.tr, mode: ListenMode = ListenMode.auto, speak: Boolean = true, voice: Voice = Voice.calm, rate: Double = 1.0) =
    wire(ClientMsg.Hello(Lang.ar, guest, mode, speak, voice, rate))

@OptIn(ExperimentalCoroutinesApi::class)
class ConversationViewModelTest {
    // --- visible, hidden, paused ---

    @Test
    fun `onVisible starts session and microphone, onHidden sends pause, stops microphone and player and keeps the connection`() = runTest {
        val rig = Rig(this)
        assertEquals(0, rig.transports.size, "no session while the screen is not visible")
        assertEquals(listOf("route.acquire", "mic.start"), rig.act { rig.vm.onVisible() })
        assertEquals(1, rig.transports.size)
        assertEquals(listOf(hello()), rig.sent())
        rig.serve(READY)
        assertEquals(listOf("send pause", "mic.stop", "player.stopAll", "route.release"), rig.act { rig.vm.onHidden() })
        assertFalse(rig.last.closed, "the connection is kept")
        assertEquals(1, rig.transports.size)
        assertFalse(rig.mic.running)
    }

    @Test
    fun `the session resumes on return only when the user had not paused`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.vm.onHidden()
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.onVisible() })
        assertEquals(listOf("send pause", "mic.stop", "player.stopAll", "route.release"), rig.act { rig.vm.toggleListening() })
        rig.vm.onHidden()
        assertEquals(emptyList(), rig.act { rig.vm.onVisible() }, "the user's pause outlasts the screen")
        assertEquals(SeamState.Paused, rig.ui.seam)
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.toggleListening() })
    }

    @Test
    fun `microphone frames go to the session only while not paused`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.mic.frame()
        assertEquals(1, rig.last.binaries.size)
        rig.vm.toggleListening()
        rig.mic.frame() // a frame that arrives after the microphone was stopped
        assertEquals(1, rig.last.binaries.size)
        rig.vm.toggleListening()
        rig.mic.frame()
        assertEquals(2, rig.last.binaries.size)
    }

    @Test
    fun `frames flow in push-to-talk mode with no button down`() = runTest {
        val rig = Rig(this, Settings(mode = ListenMode.ptt))
        rig.online()
        assertTrue(rig.mic.running)
        rig.mic.frame()
        rig.mic.frame()
        assertEquals(2, rig.last.binaries.size)
    }

    @Test
    fun `player Started and Ended are reported as playback messages, and the session's audio goes to the player`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(audioStart("u1"))
        assertEquals(AudioEvent.Start("u1", 24000), rig.player.handled.last())
        rig.player.emitter.tryEmit(PlaybackEvent.Started("u1"))
        rig.player.emitter.tryEmit(PlaybackEvent.Ended("u1"))
        rig.serve(audioStart("r1"))
        rig.player.emitter.tryEmit(PlaybackEvent.Started("r1"))
        runCurrent()
        assertEquals(
            listOf(
                wire(ClientMsg.Playback("u1", PlaybackState.started)),
                wire(ClientMsg.Playback("u1", PlaybackState.ended)),
                wire(ClientMsg.Playback("r1", PlaybackState.started)),
            ),
            rig.sent().filter { typeOf(it) == "playback" },
        )
    }

    @Test
    fun `the ids kept for the player are only those still in it, however long the conversation runs`() = runTest {
        val rig = Rig(this)
        rig.online()
        // Read through the test-visible count `idsInPlayer`.
        repeat(200) { i ->
            rig.serve(audioStart("u$i"))
            rig.player.report(PlaybackEvent.Started("u$i"))
            rig.player.report(PlaybackEvent.Ended("u$i"))
        }
        runCurrent()
        assertEquals(0, rig.vm.idsInPlayer, "each id leaves at its end")

        // Queued and never started, one playing; then the player is emptied by a hold (the screen is hidden).
        repeat(50) { rig.serve(audioStart("q$it")) }
        rig.serve(audioStart("p"))
        rig.player.report(PlaybackEvent.Started("p"))
        runCurrent()
        assertEquals(51, rig.vm.idsInPlayer)
        rig.vm.onHidden()
        runCurrent()
        assertEquals(0, rig.vm.idsInPlayer, "the queued ids are forgotten, the playing one ended")
        assertEquals(wire(ClientMsg.Playback("p", PlaybackState.ended)), rig.sent().last { typeOf(it) == "playback" })

        // The session ends for good with audio queued: those ids are forgotten too.
        rig.vm.onVisible()
        runCurrent()
        repeat(5) { rig.serve(audioStart("e$it")) }
        assertEquals(5, rig.vm.idsInPlayer)
        rig.close(4401) // ended for good
        assertEquals(0, rig.vm.idsInPlayer)
    }

    @Test
    fun `playback is reported only for ids whose audio this session gave the player`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.player.emitter.tryEmit(PlaybackEvent.Started("r7"))
        rig.player.emitter.tryEmit(PlaybackEvent.Ended("r7"))
        runCurrent()
        assertEquals(emptyList(), rig.sent().filter { typeOf(it) == "playback" })
        rig.serve(audioStart("u2"))
        rig.player.emitter.tryEmit(PlaybackEvent.Started("u2"))
        rig.player.emitter.tryEmit(PlaybackEvent.Ended("u2"))
        rig.player.emitter.tryEmit(PlaybackEvent.Ended("u2")) // a second end of the same id is not its own any more
        runCurrent()
        assertEquals(
            listOf(wire(ClientMsg.Playback("u2", PlaybackState.started)), wire(ClientMsg.Playback("u2", PlaybackState.ended))),
            rig.sent().filter { typeOf(it) == "playback" },
        )
    }

    // --- interruptions and the microphone ---

    @Test
    fun `an audio interruption pauses the session and keeps the route, its end resumes`() = runTest {
        val rig = Rig(this)
        rig.online()
        assertEquals(
            listOf("send pause", "mic.stop", "player.stopAll"),
            rig.act { rig.route.emitter.tryEmit(AudioInterruption.Began) },
            "no release(): the route must stay acquired to see the end",
        )
        assertEquals(SeamState.Paused, rig.ui.seam)
        assertFalse(rig.mic.running)
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.route.emitter.tryEmit(AudioInterruption.Ended) })
        assertTrue(rig.mic.running)
    }

    @Test
    fun `after an interruption with no end, the user's tap or the next onVisible resumes`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.route.emitter.tryEmit(AudioInterruption.Began)
        runCurrent()
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.toggleListening() })

        rig.route.emitter.tryEmit(AudioInterruption.Began)
        runCurrent()
        assertEquals(listOf("route.release"), rig.act { rig.vm.onHidden() }, "hidden: released, no end will come")
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.onVisible() })
    }

    @Test
    fun `the screen hidden during an interruption releases the route, and a late end changes nothing`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.route.emitter.tryEmit(AudioInterruption.Began)
        runCurrent()
        assertEquals(listOf("route.release"), rig.act { rig.vm.onHidden() })
        assertEquals(emptyList(), rig.act { rig.route.emitter.tryEmit(AudioInterruption.Ended) })
        assertFalse(rig.mic.running)
    }

    @Test
    fun `a microphone that cannot start holds the session until the user's tap`() = runTest {
        val rig = Rig(this)
        rig.mic.works = false
        assertEquals(listOf("route.acquire", "mic.start", "route.release"), rig.act { rig.vm.onVisible() })
        rig.serve(READY)
        assertEquals(listOf(hello(), wire(ClientMsg.Pause)), rig.sent(), "held when the connection comes online")
        assertEquals(SeamState.Paused, rig.ui.seam)
        assertFalse(rig.ui.canReplay)
        rig.mic.works = true
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.toggleListening() })
        assertEquals(SeamState.Idle, rig.ui.seam)
    }

    @Test
    fun `a microphone that stops by itself holds the session until the user's tap or the next onVisible`() = runTest {
        // Ported from the iPhone's aMicrophoneThatStopsByItselfHoldsTheSessionUntilTheUsersTapOrTheNextOnVisible.
        val rig = Rig(this)
        rig.online()
        assertEquals(listOf("send pause", "mic.stop", "player.stopAll", "route.release"), rig.act { rig.mic.stopByItself() })
        assertEquals(SeamState.Paused, rig.ui.seam)
        assertFalse(rig.ui.canReplay)
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.toggleListening() })

        rig.mic.stopByItself()
        runCurrent()
        rig.vm.onHidden()
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.onVisible() })
        assertEquals(2, rig.sent().count { it == wire(ClientMsg.Pause) }, "one pause per hold; hiding a held session adds none")
    }

    @Test
    fun `a session held by a microphone that stopped by itself is paused again on a new connection, and a press resumes it in push-to-talk`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.mic.stopByItself()
        runCurrent()
        rig.drop()
        rig.retry()
        rig.serve(READY)
        assertEquals(listOf("hello", "pause"), rig.last.types, "held, as after any reconnect")
        assertEquals(SeamState.Paused, rig.ui.seam)
        assertFalse(rig.mic.running)

        rig.store.update { it.copy(mode = ListenMode.ptt) }
        runCurrent()
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.talk(Who.me, down = true) })
        assertEquals(wire(ClientMsg.Ptt(Who.me, true)), rig.sent().last(), "the press counts")
    }

    @Test
    fun `refused audio focus holds the session until the next onVisible`() = runTest {
        val rig = Rig(this)
        rig.route.grants = false
        assertEquals(listOf("route.acquire"), rig.act { rig.vm.onVisible() })
        rig.serve(READY)
        assertEquals(listOf(hello(), wire(ClientMsg.Pause)), rig.sent())
        rig.vm.onHidden()
        rig.route.grants = true
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.onVisible() })
    }

    @Test
    fun `pause is sent again when a held session gets a new connection, and only then`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.vm.toggleListening()
        rig.drop()
        rig.retry()
        assertEquals(2, rig.transports.size)
        rig.serve(READY)
        assertEquals(listOf("hello", "pause"), rig.last.types)
        rig.vm.toggleListening()
        rig.drop()
        rig.retry(1000)
        assertEquals(3, rig.transports.size)
        rig.serve(READY)
        assertEquals(listOf("hello"), rig.last.types, "a session that is not held starts unpaused")
    }

    // --- a tap while the connection is away (A47) ---

    @Test
    fun `a tap while reconnecting changes nothing, and the session is listening when the connection returns`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.drop()
        assertEquals(emptyList(), rig.act { rig.vm.toggleListening() })
        assertEquals(SeamState.Off, rig.ui.seam)
        rig.retry()
        rig.serve(READY)
        assertEquals(listOf("hello"), rig.last.types, "no pause on the new connection")
        assertTrue(rig.mic.running)
        assertEquals(SeamState.Idle, rig.ui.seam)
    }

    @Test
    fun `a session paused before a drop is still paused after it, and a tap during the drop did not resume it`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.vm.toggleListening()
        rig.drop()
        assertEquals(emptyList(), rig.act { rig.vm.toggleListening() })
        rig.retry()
        rig.serve(READY)
        assertEquals(listOf("hello", "pause"), rig.last.types)
        assertFalse(rig.mic.running)
        assertEquals(SeamState.Paused, rig.ui.seam)
    }

    // --- saves outlive the screen (A48) ---

    @Test
    fun `a save in progress when the view-model is cleared still completes`() = runTest {
        val history = GatedHistoryStore()
        val rig = Rig(this, history = history)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba")) // a save starts and waits
        rig.vm.onHidden() // a second one queues behind it
        rig.vm.shutDown()
        runCurrent()
        assertEquals(emptyList(), history.list("").first(), "nothing written yet")
        history.gate.complete(Unit)
        runCurrent()
        val saved = history.list("").first().single()
        assertEquals(listOf(SavedExchange(Who.me, "مرحبا", "Merhaba")), history.exchanges(saved.id))
    }

    @Test
    fun `a conversation replaced while its save waits is saved under its own id, and the new one gets another`() = runTest {
        val history = GatedHistoryStore()
        val rig = Rig(this, history = history)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba")) // waits, holding the order
        rig.vm.setGuestLanguage(Lang.en) // saves the old one again, behind the first
        runCurrent()
        rig.serve(READY, final("u1", "شكرا"), translated("u1", "Thanks", lang = "en"))
        history.gate.complete(Unit)
        runCurrent()
        val all = history.list("").first()
        assertEquals(2, all.size)
        val old = all.single { it.guest == Lang.tr }
        val new = all.single { it.guest == Lang.en }
        assertTrue(old.id != new.id)
        assertEquals(listOf(SavedExchange(Who.me, "مرحبا", "Merhaba")), history.exchanges(old.id))
        assertEquals(listOf(SavedExchange(Who.me, "شكرا", "Thanks")), history.exchanges(new.id))
    }

    // --- seam, ended, toggleListening ---

    @Test
    fun `seam state - Idle, Me and Guest follow who while hearing, translating or speaking, Paused, Off in ptt mode and when not online`() = runTest {
        val rig = Rig(this)
        rig.vm.onVisible()
        assertEquals(SeamState.Off, rig.ui.seam, "connecting")
        rig.serve(READY, state("idle"))
        assertEquals(SeamState.Idle, rig.ui.seam)
        rig.serve(state("hearing", "me"))
        assertEquals(SeamState.Me, rig.ui.seam)
        rig.serve(state("translating", "guest"))
        assertEquals(SeamState.Guest, rig.ui.seam)
        rig.serve(state("speaking", "me"))
        assertEquals(SeamState.Me, rig.ui.seam)
        rig.serve(state("idle"))
        assertEquals(SeamState.Idle, rig.ui.seam)
        rig.vm.toggleListening()
        assertEquals(SeamState.Paused, rig.ui.seam, "at the tap, before the engine says so")
        rig.serve(state("paused"))
        assertEquals(SeamState.Paused, rig.ui.seam)
        rig.vm.toggleListening()
        rig.serve(state("idle"))
        assertEquals(SeamState.Idle, rig.ui.seam)
        rig.store.update { it.copy(mode = ListenMode.ptt) }
        runCurrent()
        assertEquals(SeamState.Off, rig.ui.seam)
        assertEquals(ListenMode.ptt, rig.ui.mode)
        rig.store.update { it.copy(mode = ListenMode.auto) }
        runCurrent()
        assertEquals(SeamState.Idle, rig.ui.seam)
        rig.drop()
        assertEquals(SeamState.Off, rig.ui.seam, "reconnecting")
    }

    @Test
    fun `the speaker follows who while hearing, translating or speaking and is null when idle or paused, in both modes`() = runTest {
        for (mode in ListenMode.entries) {
            val rig = Rig(this, Settings(mode = mode))
            rig.online()
            rig.serve(state("idle"))
            assertNull(rig.ui.speaker, "$mode idle")
            rig.serve(state("hearing", "me"))
            assertEquals(Who.me, rig.ui.speaker, "$mode hearing me")
            rig.serve(state("translating", "guest"))
            assertEquals(Who.guest, rig.ui.speaker, "$mode translating guest")
            rig.serve(state("speaking", "me"))
            assertEquals(Who.me, rig.ui.speaker, "$mode speaking me")
            rig.serve(state("hearing", "guest"))
            assertEquals(Who.guest, rig.ui.speaker, "$mode hearing guest")
            rig.serve(state("paused"))
            assertNull(rig.ui.speaker, "$mode paused")
            rig.serve(state("idle"))
            assertNull(rig.ui.speaker, "$mode idle again")
            rig.vm.shutDown()
        }
    }

    @Test
    fun `when the connection has ended the seam is Off, the microphone stops, and a tap starts a new session`() = runTest {
        val rig = Rig(this)
        rig.online()
        val stops = rig.act { rig.close(4401) }
        assertEquals(listOf("mic.stop", "player.stopAll", "route.release"), stops)
        assertEquals(EndReason.other, rig.ui.ended)
        assertEquals(SeamState.Off, rig.ui.seam)
        assertEquals(Caption(STRINGS.get("status.ended", Lang.ar), kind = CaptionKind.ended), rig.ui.ownerCaption)
        assertEquals(Caption(STRINGS.get("status.ended", Lang.tr), kind = CaptionKind.ended), rig.ui.guestCaption)
        assertEquals(listOf("route.acquire", "mic.start"), rig.act { rig.vm.toggleListening() })
        assertEquals(2, rig.transports.size)
        assertNull(rig.ui.ended)
        rig.serve(READY)
        rig.close(4429)
        assertEquals(EndReason.limit, rig.ui.ended)
        assertEquals(Caption(STRINGS.get("status.limit", Lang.ar), kind = CaptionKind.limit), rig.ui.ownerCaption)
    }

    @Test
    fun `in push-to-talk mode toggleListening does nothing, unless the connection has ended`() = runTest {
        val rig = Rig(this, Settings(mode = ListenMode.ptt))
        rig.online()
        assertEquals(emptyList(), rig.act { rig.vm.toggleListening() })
        assertEquals(1, rig.transports.size)
        rig.close(4409)
        rig.vm.toggleListening()
        runCurrent()
        assertEquals(2, rig.transports.size)
        assertEquals(hello(mode = ListenMode.ptt), rig.sent().first())
    }

    @Test
    fun `changing the mode to push-to-talk clears the user's pause`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.vm.toggleListening()
        val mark = rig.log.size
        rig.store.update { it.copy(mode = ListenMode.ptt) }
        runCurrent()
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.controls(mark))
        assertEquals(wire(ClientMsg.Config(mode = ListenMode.ptt)), rig.sent().last())
    }

    @Test
    fun `push-to-talk sends ptt down and up for the pressed side only in ptt mode`() = runTest {
        val auto = Rig(this)
        auto.online()
        auto.vm.talk(Who.me, true)
        auto.vm.talk(Who.me, false)
        assertEquals(emptyList(), auto.last.types.filter { it == "ptt" }, "auto mode sends no ptt")

        val rig = Rig(this, Settings(mode = ListenMode.ptt))
        rig.vm.onVisible()
        rig.vm.talk(Who.me, true) // not online yet
        rig.serve(READY)
        rig.vm.talk(Who.me, true)
        rig.vm.talk(Who.guest, true) // the other side while one is down
        rig.vm.talk(Who.guest, false)
        rig.vm.talk(Who.me, false)
        assertEquals(
            listOf(wire(ClientMsg.Ptt(Who.me, true)), wire(ClientMsg.Ptt(Who.me, false))),
            rig.sent().filter { typeOf(it) == "ptt" },
        )
        rig.vm.talk(Who.guest, true)
        rig.drop()
        rig.retry()
        rig.serve(READY)
        rig.vm.talk(Who.guest, false)
        assertEquals(emptyList(), rig.last.types.filter { it == "ptt" }, "a press is forgotten when the connection drops")
    }

    @Test
    fun `push-to-talk - a press after an interruption with no end resumes the session, then counts as a press`() = runTest {
        val rig = Rig(this, Settings(mode = ListenMode.ptt))
        rig.online()
        rig.route.emitter.tryEmit(AudioInterruption.Began)
        runCurrent()
        assertFalse(rig.mic.running)
        val mark = rig.log.size
        rig.vm.talk(Who.me, true)
        rig.vm.talk(Who.me, false)
        assertEquals(listOf("route.acquire", "mic.start", "send resume", "send ptt", "send ptt"), rig.log.drop(mark))
        assertEquals(
            listOf(wire(ClientMsg.Resume), wire(ClientMsg.Ptt(Who.me, true)), wire(ClientMsg.Ptt(Who.me, false))),
            rig.sent().takeLast(3),
        )
        assertTrue(rig.mic.running)
    }

    @Test
    fun `push-to-talk - a press while the microphone cannot start sends no ptt, a later press resumes`() = runTest {
        val rig = Rig(this, Settings(mode = ListenMode.ptt))
        rig.mic.works = false
        rig.online()
        rig.vm.talk(Who.guest, true)
        rig.vm.talk(Who.guest, false)
        assertEquals(emptyList(), rig.last.types.filter { it == "ptt" || it == "resume" })
        assertFalse(rig.mic.running)
        assertFalse(rig.ui.canReplay, "still held")
        rig.mic.works = true
        val mark = rig.log.size
        rig.vm.talk(Who.guest, true)
        assertEquals(listOf("route.acquire", "mic.start", "send resume", "send ptt"), rig.log.drop(mark))
        assertEquals(wire(ClientMsg.Ptt(Who.guest, true)), rig.sent().last())
    }

    @Test
    fun `push-to-talk - a press during a passing interruption whose focus is refused is ignored`() = runTest {
        val rig = Rig(this, Settings(mode = ListenMode.ptt))
        rig.online()
        rig.route.emitter.tryEmit(AudioInterruption.Began)
        runCurrent()
        rig.route.grants = false
        val mark = rig.log.size
        rig.vm.talk(Who.me, true)
        assertEquals(listOf("route.acquire", "route.release"), rig.log.drop(mark).filter { !it.startsWith("send pause") })
        assertEquals(emptyList(), rig.last.types.filter { it == "ptt" || it == "resume" })
        assertFalse(rig.mic.running)
        assertFalse(rig.ui.canReplay, "still held")
    }

    // --- replay ---

    @Test
    fun `replayForGuest sends speak r1 with the latest translation for the guest, the next replay is r2`() = runTest {
        val rig = Rig(this)
        rig.vm.onVisible()
        rig.serveFixture("rent-dialogue")
        assertTrue(rig.ui.canReplayForGuest)
        rig.vm.replayForGuest()
        assertEquals(wire(ClientMsg.Speak("r1", "Bugün ikindiden sonra görebilir miyim?", Lang.tr)), rig.sent().last())
        rig.vm.replay("Tabii, beşte olur mu?", Lang.tr)
        assertEquals(wire(ClientMsg.Speak("r2", "Tabii, beşte olur mu?", Lang.tr)), rig.sent().last())
    }

    @Test
    fun `canReplayForGuest is false until an utterance of me is translated`() = runTest {
        val rig = Rig(this)
        rig.online()
        assertFalse(rig.ui.canReplayForGuest)
        rig.serve(final("u1", "Evet", who = "guest"), translated("u1", "نعم", lang = "ar"))
        assertFalse(rig.ui.canReplayForGuest, "a translation for me is not one for the guest")
        rig.serve(final("u2", "مرحبا"), delta("u2", "Mer"))
        assertFalse(rig.ui.canReplayForGuest, "still translating")
        rig.serve(translated("u2", "Merhaba"))
        assertTrue(rig.ui.canReplayForGuest)
    }

    @Test
    fun `replay is disabled while paused, while not online and for a text over 2000 characters`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        assertTrue(rig.ui.canReplay)
        rig.vm.toggleListening()
        assertFalse(rig.ui.canReplay)
        assertFalse(rig.ui.canReplayForGuest)
        rig.vm.replay("Merhaba", Lang.tr)
        rig.vm.replayForGuest()
        rig.vm.toggleListening()
        rig.vm.replay("a".repeat(2001), Lang.tr)
        assertEquals(emptyList(), rig.last.types.filter { it == "speak" })
        rig.vm.replay("a".repeat(2000), Lang.tr)
        assertEquals(wire(ClientMsg.Speak("r1", "a".repeat(2000), Lang.tr)), rig.sent().last(), "ids count only what is sent")
        rig.serve(final("u2", "طويل"), translated("u2", "b".repeat(2001)))
        assertTrue(rig.ui.canReplay)
        assertFalse(rig.ui.canReplayForGuest, "the latest translation is too long")
        rig.drop()
        assertFalse(rig.ui.canReplay)
    }

    // --- fix ---

    @Test
    fun `fix sheet shows the heard word and the two options once they arrive`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(FINAL_FLAGGED)
        rig.vm.openFix("u1", 0)
        assertEquals(FixUi("u1", 0, "القصر", emptyList()), rig.ui.fix)
        rig.serve(options("u1", 0, "العصر", "الظهر"))
        assertEquals(FixUi("u1", 0, "القصر", listOf("العصر", "الظهر")), rig.ui.fix)
        rig.vm.dismissFix()
        assertNull(rig.ui.fix)
    }

    @Test
    fun `chooseFix sends fix and closes the sheet, keepWord sends keep`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(FINAL_FLAGGED, options("u1", 0, "العصر", "الظهر"))
        rig.vm.openFix("u1", 0)
        rig.vm.chooseFix(" العصر ")
        assertEquals(wire(ClientMsg.Fix("u1", 0, "العصر")), rig.sent().last())
        assertNull(rig.ui.fix)
        rig.vm.openFix("u1", 0)
        rig.vm.keepWord()
        assertEquals(wire(ClientMsg.Keep("u1", 0)), rig.sent().last())
        assertNull(rig.ui.fix)
    }

    // A58: a choice that cannot be sent is not lost; the sheet, and the word typed in it, stay.
    @Test
    fun `while not online chooseFix and keepWord send nothing and the sheet stays open`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(FINAL_FLAGGED, options("u1", 0, "العصر", "الظهر"))
        rig.serve(fatalError("internal")) // offline, the line and its flag stay
        rig.vm.openFix("u1", 0)
        val open = rig.ui.fix
        assertNotNull(open)
        rig.vm.chooseFix("العصر")
        assertEquals(open, rig.ui.fix, "the sheet stays open")
        rig.vm.keepWord()
        assertEquals(open, rig.ui.fix, "the sheet stays open")
        assertEquals(emptyList(), rig.last.types.filter { it == "fix" || it == "keep" })
    }

    @Test
    fun `fix limits - blank or over 200 characters is not sent, nothing is sent offline, only live flags open`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(FINAL_FLAGGED)
        rig.vm.openFix("u1", 1)
        assertNull(rig.ui.fix, "no such flag")
        rig.vm.openFix("u9", 0)
        assertNull(rig.ui.fix, "no such utterance")
        rig.vm.openFix("u1", 0)
        rig.vm.chooseFix("   ")
        rig.vm.chooseFix("x".repeat(201))
        assertEquals(emptyList(), rig.last.types.filter { it == "fix" })
        assertNotNull(rig.ui.fix, "the sheet stays open for a text that cannot be sent")
        rig.vm.chooseFix("x".repeat(200))
        assertEquals(wire(ClientMsg.Fix("u1", 0, "x".repeat(200))), rig.sent().last())


        val other = Rig(this)
        other.online()
        other.serve(FINAL_FLAGGED)
        other.vm.openFix("u1", 0)
        other.drop() // archived as 1/u1
        assertNull(other.ui.fix, "the sheet closes when its flag goes")
        other.vm.openFix("1/u1", 0)
        assertNull(other.ui.fix, "archived lines cannot be fixed")
    }

    // --- settings ---

    @Test
    fun `a change of mode, speak, voice or rate while online is sent as one config with only the changed fields`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.store.update { it.copy(speak = false, rate = 1.15) }
        runCurrent()
        assertEquals(wire(ClientMsg.Config(speak = false, rate = 1.15)), rig.sent().last())
        assertFalse("mode" in rig.sent().last() || "voice" in rig.sent().last() || "null" in rig.sent().last())
        rig.store.update { it.copy(layoutHandheld = true) }
        runCurrent()
        assertEquals(1, rig.last.types.count { it == "config" }, "layout is not the engine's")
        assertTrue(rig.ui.handheld)

        rig.drop()
        rig.store.update { it.copy(voice = Voice.clear) }
        runCurrent()
        assertEquals(1, rig.transports[0].types.count { it == "config" }, "offline: nothing is sent")
        rig.retry()
        assertEquals(hello(speak = false, voice = Voice.clear, rate = 1.15), rig.sent().first(), "it rides in the next hello")
        rig.store.update { it.copy(rate = 0.85) } // after hello, before ready
        runCurrent()
        rig.serve(READY)
        assertEquals(listOf(hello(speak = false, voice = Voice.clear, rate = 1.15), wire(ClientMsg.Config(rate = 0.85))), rig.sent())
    }

    @Test
    fun `changing the guest language updates settings, saves and clears the screen, and the next hello carries it`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.setGuestLanguage(Lang.en)
        runCurrent()
        assertEquals(Lang.en, rig.store.current.guest)
        val first = rig.transports[0]
        assertEquals("bye", first.types.last())
        assertTrue(first.closed)
        assertFalse("config" in first.types, "no config: the new session says it in its hello")
        assertEquals(2, rig.transports.size)
        assertEquals(hello(guest = Lang.en), rig.sent().first())
        assertEquals(AR_EN, rig.ui.pair)
        assertEquals(emptyList(), rig.ui.owner)
        val saved = rig.history.list("").first()
        assertEquals(1, saved.size)
        assertEquals(Lang.tr, saved[0].guest)
        assertEquals(listOf(SavedExchange(Who.me, "مرحبا", "Merhaba")), rig.history.exchanges(saved[0].id))
        rig.vm.setHandheld(true)
        runCurrent()
        assertEquals(2, rig.transports.size, "only a change of the guest language begins a conversation")
    }

    // --- conversations and saving ---

    @Test
    fun `continueSaved shows the saved lines first, uses the saved pair and saves into the same conversation`() = runTest {
        val history = MemoryHistoryStore()
        val id = history.save(
            null, 1_000L, AR_EN,
            listOf(SavedExchange(Who.me, "مرحبا", "Hello"), SavedExchange(Who.guest, "Hi", "أهلا")),
        )
        val rig = Rig(this, history = history)
        rig.online()
        rig.vm.continueSaved(id)
        runCurrent()
        assertEquals(listOf("h/1", "h/2"), rig.ui.owner.map { it.id })
        assertEquals(listOf("مرحبا", "أهلا"), rig.ui.owner.map { it.text })
        assertEquals(listOf("Hello", "Hi"), rig.ui.guest.map { it.text })
        assertEquals(AR_EN, rig.ui.pair)
        assertEquals(Lang.en, rig.store.current.guest)
        assertEquals(2, rig.transports.size)
        assertEquals(hello(guest = Lang.en), rig.sent().first())
        rig.serve(READY, final("u1", "شكرا"), translated("u1", "Thanks", lang = "en"))
        assertEquals(listOf("h/1", "h/2", "u1"), rig.ui.owner.map { it.id })
        val all = rig.history.list("").first()
        assertEquals(1, all.size, "saved into the same conversation")
        assertEquals(id, all[0].id)
        assertEquals(1_000L, all[0].startedAt)
        assertEquals(
            listOf(SavedExchange(Who.me, "مرحبا", "Hello"), SavedExchange(Who.guest, "Hi", "أهلا"), SavedExchange(Who.me, "شكرا", "Thanks")),
            rig.history.exchanges(id),
        )
    }

    @Test
    fun `continueSaved with a history that cannot be read continues nothing and keeps the conversation on screen`() = runTest {
        val history = UnreadableHistoryStore()
        val id = history.save(null, 1_000L, AR_EN, listOf(SavedExchange(Who.me, "مرحبا", "Hello")))
        val rig = Rig(this, history = history)
        rig.online()
        rig.serve(final("u1", "شكرا"), translated("u1", "Teşekkürler"))
        fun expectNothingContinued() {
            rig.vm.continueSaved(id)
            runCurrent()
            assertEquals(listOf("u1"), rig.ui.owner.map { it.id }, "the conversation on screen stays")
            assertEquals(AR_TR, rig.ui.pair)
            assertEquals(1, rig.transports.size, "no new session")
            assertEquals(Lang.tr, rig.store.current.guest)
            assertTrue(rig.mic.running)
        }
        history.failConversation = true
        expectNothingContinued()
        history.failConversation = false
        history.failExchanges = true
        expectNothingContinued()
        assertEquals(listOf(SavedExchange(Who.me, "مرحبا", "Hello")), history.inner.exchanges(id), "the saved one is unchanged")
    }

    @Test
    fun `a conversation with no translated utterance is not saved, and nothing is saved when the setting is off`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "مرحبا"), delta("u1", "Mer"))
        rig.vm.onHidden()
        runCurrent()
        assertEquals(emptyList(), rig.history.list("").first())

        val off = Rig(this, Settings(saveHistory = false))
        off.online()
        off.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        off.vm.onHidden()
        runCurrent()
        assertEquals(emptyList(), off.history.list("").first())
    }

    @Test
    fun `the conversation is saved when the screen is hidden and after each translated utterance`() = runTest {
        val history = CountingHistoryStore()
        val rig = Rig(this, history = history)
        rig.clock = 5_000L
        rig.online()
        rig.serve(final("u1", "مرحبا"))
        rig.clock = 9_000L
        rig.serve(translated("u1", "Merhaba"))
        val first = rig.history.list("").first().single()
        assertEquals(5_000L, first.startedAt, "when the first line appeared")
        assertEquals(1, first.count)
        rig.serve(final("u2", "Evet", who = "guest"), translated("u2", "نعم", lang = "ar"))
        val second = rig.history.list("").first()
        assertEquals(listOf(first.id), second.map { it.id })
        assertEquals(2, second.single().count)
        assertEquals(2, history.saves.size)
        rig.vm.onHidden()
        runCurrent()
        assertEquals(3, history.saves.size, "hidden: saved again")
        assertEquals(first.id to 2, history.saves.last(), "into the same id")
        assertEquals(listOf(first.id), rig.history.list("").first().map { it.id })
    }

    // --- a deleted conversation is never written back (A34, iOS ruling I33) ---
    // Each case runs with saving on throughout, and with saving switched off at the deletion and on again before
    // what follows.

    @Test
    fun `a deleted conversation is not written back when another is continued`() = runTest {
        for (switched in listOf(false, true)) {
            val history = CountingHistoryStore()
            val other = history.inner.save(null, 1_000L, AR_EN, listOf(SavedExchange(Who.me, "مرحبا", "Hello")))
            val rig = Rig(this, history = history)
            rig.online()
            rig.serve(final("u1", "شكرا"), translated("u1", "Teşekkürler"))
            val id = history.list("").first().single { it.id != other }.id
            rig.vm.onHidden()
            runCurrent()
            if (switched) rig.store.update { it.copy(saveHistory = false) }
            history.delete(id) // swiped away in History
            if (switched) rig.store.update { it.copy(saveHistory = true) }
            runCurrent()
            val mark = history.saves.size
            rig.vm.continueSaved(other)
            runCurrent()
            assertTrue(history.saves.drop(mark).none { it.first == id }, "no save of the deleted conversation is even asked for")
            assertNull(history.conversation(id), "not written back")
            assertEquals(listOf(other), history.list("").first().map { it.id })
            rig.vm.onVisible()
            runCurrent()
            assertEquals(listOf("h/1"), rig.ui.owner.map { it.id })
        }
    }

    @Test
    fun `a deleted conversation is not written back by a change of guest language`() = runTest {
        for (switched in listOf(false, true)) {
            val history = CountingHistoryStore()
            val rig = Rig(this, history = history)
            rig.online()
            rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
            rig.vm.onHidden()
            runCurrent()
            if (switched) rig.store.update { it.copy(saveHistory = false) }
            history.deleteAll() // in Settings
            if (switched) rig.store.update { it.copy(saveHistory = true) }
            runCurrent()
            val mark = history.saves.size
            rig.store.update { it.copy(guest = Lang.en) } // in Settings too
            runCurrent()
            assertEquals(mark, history.saves.size, "no save is even asked for")
            assertEquals(emptyList(), history.list("").first(), "the store stays empty")
            assertEquals(AR_EN, rig.ui.pair)
        }
    }

    @Test
    fun `a deleted conversation is not written back by a translation that arrives while hidden`() = runTest {
        for (switched in listOf(false, true)) {
            val history = CountingHistoryStore()
            val rig = Rig(this, history = history)
            rig.online()
            rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"), final("u2", "شكرا"), delta("u2", "Teş"))
            rig.vm.onHidden() // the connection is kept: u2's translation is still under way
            runCurrent()
            val id = history.list("").first().single().id
            if (switched) rig.store.update { it.copy(saveHistory = false) }
            history.delete(id)
            if (switched) rig.store.update { it.copy(saveHistory = true) }
            runCurrent()
            val mark = history.saves.size
            rig.serve(translated("u2", "Teşekkürler"))
            assertEquals(emptyList(), history.list("").first(), "not written back")
            rig.vm.onVisible()
            runCurrent()
            assertEquals(emptyList(), history.list("").first())
            assertTrue(history.saves.drop(mark).none { it.first == id }, "no save of the deleted conversation is even asked for")
            assertEquals(emptyList(), rig.ui.owner, "cleared at the next showing")
            rig.serve(READY, final("u1", "أهلا"), translated("u1", "Selam"))
            val next = history.list("").first().single()
            assertTrue(next.id != id)
            assertEquals(listOf(SavedExchange(Who.me, "أهلا", "Selam")), history.exchanges(next.id))
        }
    }

    @Test
    fun `a conversation deleted while the screen was hidden is cleared and not saved again`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        runCurrent()
        val id = rig.history.list("").first().single().id
        rig.history.delete(id)
        rig.vm.onVisible()
        runCurrent()
        assertEquals(2, rig.transports.size)
        assertEquals("bye", rig.transports[0].types.last())
        assertEquals(emptyList(), rig.ui.owner)
        assertEquals(emptyList(), rig.history.list("").first(), "not saved again")
        assertTrue(rig.mic.running)
        rig.serve(READY, final("u1", "شكرا"), translated("u1", "Teşekkürler"))
        val next = rig.history.list("").first().single()
        assertEquals(listOf(SavedExchange(Who.me, "شكرا", "Teşekkürler")), rig.history.exchanges(next.id))
    }

    @Test
    fun `a conversation deleted by delete all while the screen was hidden is cleared too`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        runCurrent()
        rig.history.deleteAll()
        rig.vm.onVisible()
        runCurrent()
        assertEquals(2, rig.transports.size)
        assertEquals(emptyList(), rig.ui.owner)
        assertEquals(emptyList(), rig.history.list("").first())
    }

    @Test
    fun `a save that fails leaves the conversation as it was`() = runTest {
        val history = FailingHistoryStore()
        val rig = Rig(this, history = history)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        runCurrent()
        assertEquals(2, history.attempts)
        assertEquals(listOf("route.acquire", "mic.start", "send resume"), rig.act { rig.vm.onVisible() })
        assertEquals(listOf("u1"), rig.ui.owner.map { it.id })
    }

    // --- the hidden time starts afresh when a new conversation begins (iOS ruling I32) ---

    @Test
    fun `a conversation continued while the screen was hidden is shown even after 30 minutes`() = runTest {
        val history = MemoryHistoryStore()
        val id = history.save(null, 1_000L, AR_TR, listOf(SavedExchange(Who.me, "مرحبا", "Merhaba")))
        val rig = Rig(this, history = history)
        rig.online()
        rig.vm.onHidden()
        rig.clock += 31 * 60_000L
        rig.vm.continueSaved(id) // from the history screen, over the hidden conversation screen
        runCurrent()
        rig.vm.onVisible()
        runCurrent()
        assertEquals(listOf("h/1"), rig.ui.owner.map { it.id })
        assertEquals(2, rig.transports.size)
        assertTrue(rig.mic.running)
    }

    @Test
    fun `a conversation continued while hidden and left unseen for 30 minutes is cleared at the next showing`() = runTest {
        val history = MemoryHistoryStore()
        val id = history.save(null, 1_000L, AR_TR, listOf(SavedExchange(Who.me, "مرحبا", "Merhaba")))
        val rig = Rig(this, history = history)
        rig.online()
        rig.vm.onHidden()
        rig.vm.continueSaved(id)
        runCurrent()
        rig.clock += 30 * 60_000L - 1
        rig.vm.onVisible()
        runCurrent()
        assertEquals(listOf("h/1"), rig.ui.owner.map { it.id }, "the hidden time started again at continueSaved")
        rig.vm.onHidden()
        rig.vm.continueSaved(id)
        runCurrent()
        rig.clock += 30 * 60_000L
        rig.vm.onVisible()
        runCurrent()
        assertEquals(emptyList(), rig.ui.owner, "unseen for 30 minutes since it began")
    }

    @Test
    fun `a conversation continued while visible follows the 30-minute rule from when the screen is hidden`() = runTest {
        val history = MemoryHistoryStore()
        val id = history.save(null, 1_000L, AR_TR, listOf(SavedExchange(Who.me, "مرحبا", "Merhaba")))
        val rig = Rig(this, history = history)
        rig.online()
        rig.vm.continueSaved(id)
        runCurrent()
        rig.clock += 60 * 60_000L
        rig.vm.onHidden()
        rig.clock += 30 * 60_000L - 1
        rig.vm.onVisible()
        runCurrent()
        assertEquals(listOf("h/1"), rig.ui.owner.map { it.id }, "no hidden time while visible")
        rig.vm.onHidden()
        rig.clock += 30 * 60_000L
        rig.vm.onVisible()
        runCurrent()
        assertEquals(emptyList(), rig.ui.owner)
    }

    @Test
    fun `the screen shown again 30 minutes or more after it was hidden begins a new conversation`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        rig.clock += 30 * 60_000L - 1
        rig.vm.onVisible()
        assertEquals(1, rig.transports.size)
        assertEquals(listOf("u1"), rig.ui.owner.map { it.id })
        rig.vm.onHidden()
        rig.clock += 30 * 60_000L
        rig.vm.onVisible()
        runCurrent()
        assertEquals(2, rig.transports.size)
        assertEquals("bye", rig.transports[0].types.last())
        assertEquals(emptyList(), rig.ui.owner)
        assertEquals(1, rig.history.list("").first().size)
        assertTrue(rig.mic.running)
    }

    // --- the slot, clearing, logging ---

    @Test
    fun `onVisible takes the slot from the session that held it`() = runTest {
        val rig = Rig(this)
        val others = mutableListOf<FakeTransport>()
        val other = SessionClient({ FakeTransport(mutableListOf()).also { others += it } }, rig.scope, { ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.ptt, true, Voice.calm, 1.0) }, { AR_TR })
        other.start()
        others.last().listener.onText(READY)
        runCurrent()
        rig.slot.take(other)
        rig.vm.onVisible()
        runCurrent()
        assertEquals("bye", others.last().types.last())
        assertTrue(others.last().closed)
    }

    @Test
    fun `onCleared ends the session and lets go of the microphone and route`() = runTest {
        val rig = Rig(this)
        rig.online()
        assertEquals(listOf("send bye", "mic.stop", "player.stopAll", "route.release"), rig.act { rig.vm.shutDown() })
        assertTrue(rig.last.closed)
    }

    @Test
    fun `a count of undecodable messages is reported when it grows`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve("""{"type":"state","phase":"nonsense"}""", state("hearing", "me"))
        assertEquals(listOf(1), rig.undecoded)
    }
}
