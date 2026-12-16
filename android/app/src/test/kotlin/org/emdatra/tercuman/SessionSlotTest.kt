package org.emdatra.tercuman

import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.SessionClient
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
}
