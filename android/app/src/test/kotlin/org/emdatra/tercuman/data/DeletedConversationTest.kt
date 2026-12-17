package org.emdatra.tercuman.data

import android.content.Context
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import kotlin.coroutines.ContinuationInterceptor
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.conversation.FakeMic
import org.emdatra.tercuman.ui.conversation.FakePlayer
import org.emdatra.tercuman.ui.conversation.FakeRoute
import org.emdatra.tercuman.ui.conversation.FakeTransport
import org.emdatra.tercuman.ui.conversation.READY
import org.emdatra.tercuman.ui.conversation.final
import org.emdatra.tercuman.ui.conversation.translated
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/**
 * A conversation deleted from the history leaves the conversation screen and is not saved again, with the Room
 * store (A34; ported from the iPhone's `DeletedConversationTests`). Room runs its queries on its own threads; the
 * view-model runs on this test's thread, which waits for what it expects.
 */
@RunWith(RobolectricTestRunner::class)
class DeletedConversationTest {
    @Test fun `a conversation deleted from the history leaves the conversation screen`() = check(deleteAll = false)

    @Test fun `a conversation removed by delete all leaves the conversation screen`() = check(deleteAll = true)

    private fun check(deleteAll: Boolean) = runBlocking {
        val db = Room.inMemoryDatabaseBuilder(ApplicationProvider.getApplicationContext<Context>(), HistoryDb::class.java).build()
        val store = HistoryRepository(db)
        val log = mutableListOf<String>()
        val transports = mutableListOf<FakeTransport>()
        // Not children of runBlocking: the session client's timers must not keep it waiting.
        val scope = CoroutineScope(SupervisorJob() + coroutineContext[ContinuationInterceptor]!!)
        try {
            val vm = ConversationViewModel(
                sessions = { s, hello, pair, initial -> SessionClient({ FakeTransport(log).also { transports += it } }, s, hello, pair, initial) },
                slot = SessionSlot(),
                mic = FakeMic(log),
                player = FakePlayer(log),
                route = FakeRoute(log),
                settingsStore = MemorySettingsStore(),
                history = store,
                strings = Strings.load(),
                now = System::currentTimeMillis,
                scope = scope,
                saveScope = scope,
            )
            suspend fun serve(vararg json: String) {
                json.forEach { transports.last().listener.onText(it) }
                settle()
            }
            settle()
            vm.onVisible()
            settle()
            serve(READY, final("u1", "مرحبا"), translated("u1", "Merhaba"))
            vm.onHidden()
            val saved = awaitValue { store.list("").first().takeIf { it.isNotEmpty() } }
            assertEquals(listOf("مرحبا"), saved.map { it.title })
            val id = saved.single().id

            if (deleteAll) store.deleteAll() else store.delete(id)
            vm.onVisible()
            awaitValue { transports.takeIf { it.size == 2 } }
            settle()
            assertEquals(emptyList(), vm.ui.value.owner, "the deleted conversation is cleared from the screen")
            assertEquals(emptyList(), store.list("").first(), "and not saved again")

            serve(READY, final("u1", "شكرا"), translated("u1", "Teşekkürler"))
            val next = awaitValue { store.list("").first().firstOrNull() }
            assertTrue(next.id > id)
            assertEquals(listOf(SavedExchange(Who.me, "شكرا", "Teşekkürler")), store.exchanges(next.id))
        } finally {
            scope.cancel()
            db.close()
        }
    }

    /** Lets the coroutines queued on this thread run. */
    private suspend fun settle() = repeat(20) { yield() }

    /** Waits (up to 5 s) until [read] gives a value. */
    private suspend fun <T : Any> awaitValue(read: suspend () -> T?): T = withTimeout(5_000) {
        var value = read()
        while (value == null) {
            delay(10)
            value = read()
        }
        value
    }
}
