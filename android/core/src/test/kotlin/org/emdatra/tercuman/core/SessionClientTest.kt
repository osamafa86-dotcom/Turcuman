package org.emdatra.tercuman.core

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

private val PAIR = LanguagePair(Lang.ar, Lang.tr)
private val HELLO = ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.auto, speak = true, voice = Voice.calm, rate = 1.0)
private val HELLO_TEXT = Wire.encodeClient(HELLO)
private val BYE_TEXT = Wire.encodeClient(ClientMsg.Bye)
private const val READY = """{"type":"ready","v":1,"session":"s","maxSeconds":1800}"""

private fun partial(id: String, text: String) = """{"type":"partial","id":"$id","who":"me","lang":"ar","text":"$text"}"""
private fun final(id: String, text: String, flags: String = "[]", who: String = "me", lang: String = "ar") =
    """{"type":"final","id":"$id","who":"$who","lang":"$lang","text":"$text","flags":$flags}"""
private fun translated(id: String, text: String, flags: String = "[]") =
    """{"type":"translated","id":"$id","lang":"tr","text":"$text","flags":$flags}"""
private fun audioStart(id: String) = """{"type":"audio.start","id":"$id","sampleRate":24000}"""
private fun audioEnd(id: String) = """{"type":"audio.end","id":"$id"}"""
private fun fatalError(code: String) = """{"type":"error","code":"$code","message":"m","fatal":true}"""

private fun saved(id: String, text: String) = Utterance(
    id = id, who = Who.guest, sourceLang = Lang.tr, source = text, sourceFlags = emptyList(), final = true,
    targetLang = Lang.ar, target = "ت", targetFlags = emptyList(), translated = true, options = emptyMap(), failed = null,
)

private class FakeTransport(val createdAt: Long, private val autoOpen: Boolean) : Transport {
    lateinit var listener: Transport.Listener
    val texts = mutableListOf<String>()
    val binaries = mutableListOf<ByteArray>()
    var closed = false

    override fun open(listener: Transport.Listener) {
        this.listener = listener
        if (autoOpen) listener.onOpen()
    }

    override fun sendText(text: String): Boolean { texts += text; return true }
    override fun sendBinary(bytes: ByteArray): Boolean { binaries += bytes; return true }
    override fun close() { closed = true }

    val hellos get() = texts.count { it == HELLO_TEXT }
}

/** One client on the test's virtual clock; the session coroutine runs in [TestScope.backgroundScope]. */
@OptIn(ExperimentalCoroutinesApi::class)
private class Rig(
    private val test: TestScope,
    autoOpen: Boolean = true,
    jitter: Double = 1.0,
    initial: List<Utterance> = emptyList(),
) {
    val transports = mutableListOf<FakeTransport>()
    val timings = mutableListOf<ServerMsg.Timing>()
    val audio = mutableListOf<AudioEvent>()
    val client = SessionClient(
        newTransport = { FakeTransport(test.testScheduler.currentTime, autoOpen).also { transports += it } },
        scope = test.backgroundScope,
        hello = { HELLO },
        pair = { PAIR },
        initial = initial,
        onTiming = { timings += it },
        jitter = { jitter },
    )

    init {
        test.backgroundScope.launch(UnconfinedTestDispatcher(test.testScheduler)) { client.audio.collect { audio += it } }
    }

    val last get() = transports.last()
    val ids get() = client.state.value.utterances.map { it.id }
    val connection get() = client.state.value.connection

    fun start() { client.start(); test.runCurrent() }
    fun open(t: FakeTransport = last) { t.listener.onOpen(); test.runCurrent() }
    fun serve(vararg json: String, t: FakeTransport = last) { json.forEach { t.listener.onText(it) }; test.runCurrent() }
    fun binary(bytes: ByteArray, t: FakeTransport = last) { t.listener.onBinary(bytes); test.runCurrent() }
    fun close(code: Int, t: FakeTransport = last) { t.listener.onClosed(code); test.runCurrent() }
    fun fail(status: Int?, t: FakeTransport = last) { t.listener.onFailure(status); test.runCurrent() }

    /** Started and online on a fresh connection. */
    fun online() { start(); serve(READY) }

    /** Asserts that the next transport is made exactly [ms] of virtual time from now, not a millisecond sooner. */
    fun expectRetryAfter(ms: Long) {
        val before = transports.size
        test.advanceTimeBy(ms - 1); test.runCurrent()
        assertEquals(before, transports.size, "no transport before $ms ms")
        test.advanceTimeBy(1); test.runCurrent()
        assertEquals(before + 1, transports.size, "a transport at $ms ms")
    }

    /** Asserts that [action] makes one new transport with no virtual time passing. */
    fun expectTransportAtOnce(action: () -> Unit) {
        val before = transports.size
        val at = test.testScheduler.currentTime
        action(); test.runCurrent()
        assertEquals(before + 1, transports.size, "a transport at once")
        assertEquals(at, last.createdAt)
    }

    /** Asserts that no transport is made in the next minute of virtual time. */
    fun expectNoRetry() {
        val before = transports.size
        test.advanceTimeBy(60_000); test.runCurrent()
        assertEquals(before, transports.size, "no new transport")
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class SessionClientTest {
    // --- opening ---

    @Test
    fun `sends hello on open and becomes online on ready`() = runTest {
        val rig = Rig(this, autoOpen = false)
        assertEquals(Connection.connecting, rig.connection)
        rig.start()
        assertEquals(1, rig.transports.size)
        assertEquals(emptyList(), rig.last.texts, "nothing is sent before the socket opens")
        rig.open()
        assertEquals(listOf(HELLO_TEXT), rig.last.texts)
        assertEquals(Connection.connecting, rig.connection)
        rig.serve(READY)
        assertEquals(Connection.online, rig.connection)
    }

    @Test
    fun `start on a client that is started and not ended does nothing`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.start()
        assertEquals(1, rig.transports.size)
        assertEquals(Connection.online, rig.connection)
    }

    // --- back-off ---

    @Test
    fun `reconnects after 500, 1000, 2000, 4000, 8000, 8000 ms and sends hello each time`() = runTest {
        val rig = Rig(this)
        rig.start()
        for (delay in listOf(500L, 1000, 2000, 4000, 8000, 8000)) {
            rig.close(1006)
            assertEquals(Connection.reconnecting, rig.connection)
            rig.expectRetryAfter(delay)
        }
        assertEquals(listOf(500L, 1000, 2000, 4000, 8000, 8000), rig.transports.zipWithNext { a, b -> b.createdAt - a.createdAt })
        assertEquals(List(7) { 1 }, rig.transports.map { it.hellos })
    }

    @Test
    fun `jitter scales the delay`() = runTest {
        val up = Rig(this, jitter = 1.2)
        up.start(); up.close(1006)
        up.expectRetryAfter(600)
        up.close(1006)
        up.expectRetryAfter(1200)

        val down = Rig(this, jitter = 0.8)
        down.start(); down.close(1006)
        down.expectRetryAfter(400)
    }

    @Test
    fun `a drop 10 s or more after ready starts the back-off again from 500 ms`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.close(1006); rig.expectRetryAfter(500)
        rig.close(1006); rig.expectRetryAfter(1000)
        rig.serve(READY)
        advanceTimeBy(10_000); runCurrent()
        rig.close(1006)
        rig.expectRetryAfter(500)
    }

    @Test
    fun `a drop sooner than 10 s after ready takes the next delay`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.close(1006); rig.expectRetryAfter(500)
        rig.close(1006); rig.expectRetryAfter(1000)
        rig.serve(READY)
        advanceTimeBy(9_999); runCurrent()
        rig.close(1006)
        rig.expectRetryAfter(2000)
    }

    @Test
    fun `time after a fatal error does not count as online for the back-off`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.close(1006); rig.expectRetryAfter(500)
        rig.serve(READY, fatalError("stt_unavailable"))
        advanceTimeBy(10_000); runCurrent()
        rig.close(1011)
        rig.expectRetryAfter(1000)
    }

    // --- archiving ---

    @Test
    fun `on disconnect the screen is archived`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(
            """{"type":"state","phase":"speaking","who":"me"}""",
            final("u1", "مرحبا", """[{"n":0,"start":0,"end":5}]"""),
            translated("u1", "Merhaba", """[{"n":0,"start":0,"end":7}]"""),
            """{"type":"options","id":"u1","flag":0,"options":["أ","ب"]}""",
            audioStart("u1"),
            partial("u2", "كيف"),
        )
        val before = rig.client.state.value.utterances.first()
        assertEquals(1, before.sourceFlags.size)
        assertEquals("u1", rig.client.state.value.playing)
        rig.audio.clear()

        rig.close(1006)

        val s = rig.client.state.value
        assertEquals(
            listOf(before.copy(id = "1/u1", sourceFlags = emptyList(), targetFlags = emptyList(), options = emptyMap())),
            s.utterances,
        )
        assertEquals("مرحبا", s.utterances.single().source)
        assertEquals("Merhaba", s.utterances.single().target)
        assertEquals(Connection.reconnecting, s.connection)
        assertEquals(Phase.idle, s.phase)
        assertNull(s.who)
        assertNull(s.playing)
        assertEquals(listOf<AudioEvent>(AudioEvent.Stop(null)), rig.audio)
    }

    @Test
    fun `after reconnect the new session's u1 is a new line after the archived one`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "مرحبا"))
        rig.close(1006)
        rig.expectRetryAfter(500)
        rig.serve(READY, final("u1", "Tabii", who = "guest", lang = "tr"))
        assertEquals(listOf("1/u1", "u1"), rig.ids)
        rig.close(1006)
        assertEquals(listOf("1/u1", "2/u1"), rig.ids)
        assertEquals(listOf("مرحبا", "Tabii"), rig.client.state.value.utterances.map { it.source })
    }

    @Test
    fun `n counts only connections that opened`() = runTest {
        val rig = Rig(this, autoOpen = false)
        rig.start(); rig.open(); rig.serve(READY, final("u1", "a"))
        rig.close(1006)
        rig.expectRetryAfter(500)
        rig.fail(null) // never opened
        rig.expectRetryAfter(1000)
        rig.open(); rig.serve(READY, final("u1", "b"))
        rig.close(1006)
        assertEquals(listOf("1/u1", "2/u1"), rig.ids)
    }

    @Test
    fun `initial utterances are on screen before the first connection and stay first`() = runTest {
        val rig = Rig(this, initial = listOf(saved("h/1", "Bir"), saved("h/2", "İki")))
        assertEquals(listOf("h/1", "h/2"), rig.ids)
        rig.online()
        rig.serve(final("u1", "مرحبا"))
        assertEquals(listOf("h/1", "h/2", "u1"), rig.ids)
    }

    @Test
    fun `archiving leaves ids that already contain a slash exactly as they are`() = runTest {
        val rig = Rig(this, initial = listOf(saved("h/1", "Bir")))
        rig.online()
        rig.serve(final("u1", "a"))
        rig.close(1006)
        assertEquals(listOf("h/1", "1/u1"), rig.ids)
        assertEquals(saved("h/1", "Bir"), rig.client.state.value.utterances.first())
        rig.expectRetryAfter(500)
        rig.serve(READY, final("u1", "b"))
        rig.close(1006)
        assertEquals(listOf("h/1", "1/u1", "2/u1"), rig.ids)
    }

    // --- messages ---

    @Test
    fun `timing goes to onTiming and leaves the state unchanged`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"))
        val before = rig.client.state.value
        rig.serve("""{"type":"timing","id":"u1","endpointMs":10,"finalMs":20,"firstTextMs":30}""")
        assertEquals(listOf(ServerMsg.Timing("u1", 10.0, 20.0, 30.0)), rig.timings)
        assertEquals(before, rig.client.state.value)
    }

    @Test
    fun `an undecodable text is ignored and counted`() = runTest {
        val rig = Rig(this)
        rig.online()
        val before = rig.client.state.value
        rig.serve("not json", """{"type":"nope"}""", """{"type":"partial","id":"u1"}""")
        assertEquals(3, rig.client.undecoded)
        assertEquals(before, rig.client.state.value)
        assertEquals(Connection.online, rig.connection)
    }

    @Test
    fun `binary frames become AudioEvent Chunk for the id of the last audio start`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.binary(byteArrayOf(9)) // before any audio.start: not audio of any utterance
        rig.serve(final("u1", "a"), audioStart("u1"))
        rig.binary(byteArrayOf(1, 2, 3, 4))
        rig.serve(audioEnd("u1"))
        rig.binary(byteArrayOf(9)) // after audio.end
        assertEquals(3, rig.audio.size, rig.audio.toString())
        assertEquals(AudioEvent.Start("u1", 24000), rig.audio[0])
        val chunk = rig.audio[1] as AudioEvent.Chunk
        assertEquals("u1", chunk.id)
        assertContentEquals(byteArrayOf(1, 2, 3, 4), chunk.pcm)
        assertEquals(AudioEvent.End("u1"), rig.audio[2])
    }

    @Test
    fun `revised for the playing id emits Stop`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"), final("u2", "b"), audioStart("u2"))
        rig.audio.clear()
        rig.serve("""{"type":"revised","id":"u1","text":"c","flags":[]}""")
        assertEquals(emptyList(), rig.audio, "u1 is not playing")
        rig.serve("""{"type":"revised","id":"u2","text":"d","flags":[]}""")
        assertEquals(listOf<AudioEvent>(AudioEvent.Stop("u2")), rig.audio)
    }

    // --- sending ---

    @Test
    fun `send returns false and sendAudio is ignored while offline`() = runTest {
        val rig = Rig(this)
        rig.start() // open, not ready
        assertFalse(rig.client.send(ClientMsg.Resume))
        rig.client.sendAudio(ByteArray(1280))
        assertEquals(listOf(HELLO_TEXT), rig.last.texts)
        assertEquals(0, rig.last.binaries.size)

        rig.serve(READY)
        assertTrue(rig.client.send(ClientMsg.Resume))
        rig.client.sendAudio(ByteArray(1280))
        assertEquals(listOf(HELLO_TEXT, Wire.encodeClient(ClientMsg.Resume)), rig.last.texts)
        assertEquals(1, rig.last.binaries.size)

        val dropped = rig.last
        rig.close(1006) // reconnecting
        assertFalse(rig.client.send(ClientMsg.Resume))
        rig.client.sendAudio(ByteArray(1280))
        assertEquals(2, dropped.texts.size)
        assertEquals(1, dropped.binaries.size)

        rig.expectRetryAfter(500) // nothing was queued for the new connection
        rig.serve(READY)
        assertEquals(listOf(HELLO_TEXT), rig.last.texts)
        assertEquals(0, rig.last.binaries.size)

        rig.serve(fatalError("internal")) // offline after a fatal error
        assertFalse(rig.client.send(ClientMsg.Resume))
    }

    @Test
    fun `sending pause emits Stop null at once`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.audio.clear()
        assertTrue(rig.client.send(ClientMsg.Pause))
        assertEquals(listOf<AudioEvent>(AudioEvent.Stop(null)), rig.audio)
        assertEquals(Wire.encodeClient(ClientMsg.Pause), rig.last.texts.last())
        assertTrue(rig.client.send(ClientMsg.Resume))
        assertEquals(1, rig.audio.size, "resume stops nothing")
    }

    // --- how a connection ends ---

    @Test
    fun `close codes 4400, 4401, 4409 and 4429 end in offline with no retry`() = runTest {
        for ((code, reason) in listOf(4400 to EndReason.other, 4401 to EndReason.other, 4409 to EndReason.other, 4429 to EndReason.limit)) {
            val rig = Rig(this)
            rig.online()
            rig.serve(final("u1", "a"))
            rig.audio.clear()
            rig.close(code)
            assertEquals(Connection.offline, rig.connection, "$code")
            assertEquals(reason, rig.client.ended.value, "$code")
            assertEquals(listOf("1/u1"), rig.ids, "$code archives the screen")
            assertEquals(listOf<AudioEvent>(AudioEvent.Stop(null)), rig.audio, "$code")
            rig.expectNoRetry()
            assertEquals(Connection.offline, rig.connection, "$code")
        }
    }

    @Test
    fun `close codes 1002, 1003, 1007, 1008, 1009 and 1010 end the connection`() = runTest {
        for (code in listOf(1002, 1003, 1007, 1008, 1009, 1010)) {
            val rig = Rig(this)
            rig.online()
            rig.close(code)
            assertEquals(Connection.offline, rig.connection, "$code")
            assertEquals(EndReason.other, rig.client.ended.value, "$code")
            rig.expectNoRetry()
        }
    }

    @Test
    fun `an upgrade refused with 400, 401, 403, 404 or 426 ends the connection`() = runTest {
        for (status in listOf(400, 401, 403, 404, 426)) {
            val rig = Rig(this, autoOpen = false)
            rig.start()
            rig.fail(status)
            assertEquals(Connection.offline, rig.connection, "$status")
            assertEquals(EndReason.other, rig.client.ended.value, "$status")
            rig.expectNoRetry()
        }
    }

    @Test
    fun `a network failure and an upgrade refused with 503, 429 or another status are drops`() = runTest {
        for (status in listOf(null, 503, 429, 500)) {
            val rig = Rig(this, autoOpen = false)
            rig.start()
            rig.fail(status)
            assertEquals(Connection.reconnecting, rig.connection, "$status")
            assertNull(rig.client.ended.value, "$status")
            rig.expectRetryAfter(500)
        }
    }

    @Test
    fun `a failure after the socket opened is a drop and archives the screen`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"))
        rig.audio.clear()
        rig.fail(null)
        assertEquals(listOf("1/u1"), rig.ids)
        assertEquals(Connection.reconnecting, rig.connection)
        assertEquals(listOf<AudioEvent>(AudioEvent.Stop(null)), rig.audio)
        rig.expectRetryAfter(500)
    }

    @Test
    fun `close 1011 and every close code not named are drops`() = runTest {
        for (code in listOf(1011, 1000, 1001, 1006, 1012, 1013, 4000, 4999)) {
            val rig = Rig(this)
            rig.online()
            rig.close(code)
            assertEquals(Connection.reconnecting, rig.connection, "$code")
            assertNull(rig.client.ended.value, "$code")
            rig.expectRetryAfter(500)
        }
    }

    @Test
    fun `close 1011 after a fatal error moves the client to reconnecting`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(fatalError("stt_unavailable"))
        assertEquals(Connection.offline, rig.connection)
        rig.close(1011)
        assertEquals(Connection.reconnecting, rig.connection)
        assertNull(rig.client.ended.value)
        rig.expectRetryAfter(500)
    }

    @Test
    fun `close 4429 after its fatal error ends with limit`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(fatalError("limit_reached"))
        rig.close(4429)
        assertEquals(Connection.offline, rig.connection)
        assertEquals(EndReason.limit, rig.client.ended.value)
        rig.expectNoRetry()
    }

    @Test
    fun `close code 4408 reconnects at once (delay 0) and archives the screen`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"))
        val at = testScheduler.currentTime
        rig.close(4408)
        assertEquals(2, rig.transports.size)
        assertEquals(at, rig.last.createdAt)
        assertEquals(1, rig.last.hellos)
        assertEquals(listOf("1/u1"), rig.ids)
        assertNull(rig.client.ended.value)
    }

    @Test
    fun `4408 does not move the position in the delay sequence`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.close(1006); rig.expectRetryAfter(500)
        rig.expectTransportAtOnce { rig.close(4408) }
        rig.close(1006); rig.expectRetryAfter(1000)
    }

    @Test
    fun `a close event from a socket the client already abandoned is ignored`() = runTest {
        val rig = Rig(this)
        rig.online()
        val a = rig.last
        rig.fail(null, t = a) // the client gives up on A
        rig.expectRetryAfter(500)
        rig.serve(READY) // B is online
        rig.audio.clear()
        rig.close(4409, t = a)
        rig.serve(READY, final("u1", "late"), t = a)
        assertEquals(Connection.online, rig.connection)
        assertNull(rig.client.ended.value)
        assertEquals(emptyList(), rig.audio)
        assertEquals(emptyList(), rig.ids)
        rig.expectNoRetry()
    }

    // --- start and stop ---

    @Test
    fun `stop sends bye, archives, closes the transport and never reconnects`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"), partial("u2", "b"))
        rig.audio.clear()
        val t = rig.last
        rig.client.stop(); runCurrent()
        assertEquals(BYE_TEXT, t.texts.last())
        assertTrue(t.closed)
        assertEquals(listOf("1/u1"), rig.ids)
        assertEquals(Connection.offline, rig.connection)
        assertNull(rig.client.ended.value)
        assertEquals(listOf<AudioEvent>(AudioEvent.Stop(null)), rig.audio)
        rig.close(1000, t = t) // the socket's own close event after stop
        rig.expectNoRetry()
        assertFalse(rig.client.send(ClientMsg.Resume))
    }

    @Test
    fun `stop before ready sends no bye and cancels a pending retry`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.client.stop(); runCurrent()
        assertEquals(listOf(HELLO_TEXT), rig.last.texts)
        assertTrue(rig.last.closed)

        val again = Rig(this)
        again.start()
        again.close(1006) // a retry is pending
        again.client.stop(); runCurrent()
        again.expectNoRetry()
    }

    @Test
    fun `start after stop opens the next connection`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"))
        rig.client.stop(); runCurrent()
        rig.start()
        assertEquals(2, rig.transports.size)
        assertEquals(1, rig.last.hellos)
        assertEquals(Connection.connecting, rig.connection)
        rig.serve(READY, final("u1", "b"))
        assertEquals(listOf("1/u1", "u1"), rig.ids)
        rig.close(1006)
        assertEquals(listOf("1/u1", "2/u1"), rig.ids)
    }

    @Test
    fun `start after the connection ended opens the next connection and clears ended`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.close(4429)
        assertEquals(EndReason.limit, rig.client.ended.value)
        rig.start()
        assertEquals(2, rig.transports.size)
        assertNull(rig.client.ended.value)
        assertEquals(Connection.connecting, rig.connection)
        rig.serve(READY)
        assertEquals(Connection.online, rig.connection)
    }

    @Test
    fun `ended is null while connecting, online and reconnecting`() = runTest {
        val rig = Rig(this, autoOpen = false)
        assertNull(rig.client.ended.value)
        rig.start(); assertNull(rig.client.ended.value)
        rig.open(); rig.serve(READY); assertNull(rig.client.ended.value)
        rig.close(1006); assertNull(rig.client.ended.value)
    }

    // --- visible and hidden ---

    @Test
    fun `while hidden an open socket stays open`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.client.setVisible(false); runCurrent()
        assertFalse(rig.last.closed)
        assertEquals(Connection.online, rig.connection)
        assertTrue(rig.client.send(ClientMsg.Pause))
        rig.client.setVisible(true); runCurrent()
        assertEquals(1, rig.transports.size, "a connection that is open is kept")
    }

    @Test
    fun `a drop while hidden is archived and makes no transport until visible, then one at once`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"))
        rig.client.setVisible(false); runCurrent()
        rig.close(1006)
        assertEquals(listOf("1/u1"), rig.ids)
        rig.expectNoRetry()
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
        assertEquals(1, rig.last.hellos)
    }

    @Test
    fun `hiding cancels a pending retry and keeps the position in the delay sequence`() = runTest {
        val rig = Rig(this)
        rig.start()
        rig.close(1006) // retry pending at 500 ms
        advanceTimeBy(100)
        rig.client.setVisible(false); runCurrent()
        rig.expectNoRetry()
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
        rig.close(1006)
        rig.expectRetryAfter(1000)
    }

    @Test
    fun `4408 while hidden waits for visible`() = runTest {
        val rig = Rig(this)
        rig.online()
        rig.serve(final("u1", "a"))
        rig.client.setVisible(false); runCurrent()
        rig.close(4408)
        assertEquals(listOf("1/u1"), rig.ids)
        rig.expectNoRetry()
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
    }

    @Test
    fun `visible again does not connect a client that is stopped or ended`() = runTest {
        val stopped = Rig(this)
        stopped.online()
        stopped.client.setVisible(false); stopped.client.stop(); runCurrent()
        stopped.client.setVisible(true); runCurrent()
        assertEquals(1, stopped.transports.size)

        val ended = Rig(this)
        ended.online()
        ended.client.setVisible(false); runCurrent()
        ended.close(4401)
        ended.client.setVisible(true); runCurrent()
        assertEquals(1, ended.transports.size)

        val never = Rig(this)
        never.client.setVisible(false); never.client.setVisible(true); runCurrent()
        assertEquals(0, never.transports.size)
    }

    @Test
    fun `start while hidden connects when the screen is visible`() = runTest {
        val rig = Rig(this)
        rig.client.setVisible(false)
        rig.start()
        assertEquals(0, rig.transports.size)
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
    }
}
