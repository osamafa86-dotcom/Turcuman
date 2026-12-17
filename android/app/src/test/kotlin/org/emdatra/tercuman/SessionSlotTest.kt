package org.emdatra.tercuman

import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Connection
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Transport
import org.emdatra.tercuman.core.Voice
import org.emdatra.tercuman.ui.conversation.FakeTransport
import org.emdatra.tercuman.ui.conversation.READY
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SessionSlotTest {
    /** A started, online client; its connection is the returned transport. */
    private fun TestScope.online(): Pair<SessionClient, FakeTransport> {
        lateinit var transport: FakeTransport
        val client = SessionClient(
            newTransport = { FakeTransport(mutableListOf()).also { transport = it } },
            scope = backgroundScope,
            hello = { ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.auto, true, Voice.calm, 1.0) },
            pair = { LanguagePair(Lang.ar, Lang.tr) },
        )
        client.start()
        runCurrent()
        transport.listener.onText(READY)
        runCurrent()
        return client to transport
    }

    @Test
    fun `taking the slot stops the previous holder exactly once and not the new one`() = runTest {
        val slot = SessionSlot()
        val (a, ta) = online()
        val (b, tb) = online()
        slot.take(a)
        slot.take(a)
        assertFalse(ta.closed, "taking it again keeps the holder")
        slot.take(b)
        runCurrent()
        assertEquals(1, ta.types.count { it == "bye" })
        assertEquals(true, ta.closed)
        slot.take(b)
        slot.release(a) // not the holder: nothing
        runCurrent()
        assertEquals(1, ta.types.count { it == "bye" }, "stopped once")
        assertEquals(0, tb.types.count { it == "bye" })
        assertFalse(tb.closed)
        slot.release(b)
        slot.take(a)
        assertFalse(tb.closed, "a released client is not stopped by the next holder")
    }

    // --- the holder's onLost (iOS ruling I37), ported from the iPhone core's `SessionSlotLostTests` ---

    /** A connection that never opens; enough to hold the slot. */
    private class IdleTransport : Transport {
        override fun open(listener: Transport.Listener) = Unit
        override fun sendText(text: String) = true
        override fun sendBinary(bytes: ByteArray) = true
        override fun close() = Unit
    }

    private fun TestScope.client() = SessionClient(
        newTransport = { IdleTransport() },
        scope = backgroundScope,
        hello = { ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.ptt, true, Voice.calm, 1.0) },
        pair = { LanguagePair(Lang.ar, Lang.tr) },
    )

    @Test
    fun `the holder is stopped and then told once when another client takes the slot`() = runTest {
        val slot = SessionSlot()
        val a = client()
        val b = client()
        val c = client()
        a.start()
        val lost = mutableListOf<String>()
        slot.take(a) { lost += "a ${a.state.value.connection}" }
        assertEquals(emptyList(), lost)
        slot.take(b) { lost += "b" }
        assertEquals(listOf("a offline"), lost) // stopped before told
        slot.take(c)
        assertEquals(listOf("a offline", "b"), lost)
    }

    @Test
    fun `taking the slot again with the holder calls nothing`() = runTest {
        val slot = SessionSlot()
        val a = client()
        a.start()
        var lost = 0
        slot.take(a) { lost += 1 }
        slot.take(a)
        slot.take(a) { lost += 10 }
        assertEquals(0, lost)
        assertEquals(Connection.connecting, a.state.value.connection)
        assertTrue(slot.holds(a))
        slot.take(client())
        assertEquals(1, lost)
        assertFalse(slot.holds(a))
    }

    @Test
    fun `a released holder is neither stopped nor told`() = runTest {
        val slot = SessionSlot()
        val a = client()
        var lost = 0
        slot.take(a) { lost += 1 }
        a.start()
        slot.release(a)
        assertFalse(slot.holds(a))
        slot.take(client())
        assertEquals(0, lost)
        assertEquals(Connection.connecting, a.state.value.connection)
    }

    @Test
    fun `releasing a client that does not hold the slot changes nothing`() = runTest {
        val slot = SessionSlot()
        val a = client()
        val b = client()
        var lost = 0
        slot.take(a) { lost += 1 }
        slot.release(b)
        slot.take(b)
        assertEquals(1, lost)
    }
}
