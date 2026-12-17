package org.emdatra.tercuman.ui.nav

import android.Manifest.permission.RECORD_AUDIO
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.junit4.AndroidComposeTestRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.navigation.NavHostController
import androidx.navigation.compose.rememberNavController
import androidx.test.ext.junit.rules.ActivityScenarioRule
import java.io.IOException
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.data.MemoryHistoryStore
import org.emdatra.tercuman.data.MemorySettingsStore
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.conversation.FakeMic
import org.emdatra.tercuman.ui.conversation.FakePlayer
import org.emdatra.tercuman.ui.conversation.FakeRoute
import org.emdatra.tercuman.ui.conversation.FakeTransport
import org.emdatra.tercuman.ui.conversation.wire
import org.emdatra.tercuman.ui.history.ReplayController
import org.emdatra.tercuman.ui.history.ReplayFactory
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

internal val S: Strings = Strings.load()

internal fun ar(key: String) = S.get(key, Lang.ar)

internal val BYE_TEXT = wire(ClientMsg.Bye)

/** The zone and the "now" of these tests: Tuesday 15 December 2026, 18:00 in Istanbul. */
internal val ZONE: ZoneId = ZoneId.of("Europe/Istanbul")

internal fun at(day: Int, hour: Int, minute: Int): Long =
    LocalDateTime.of(2026, 12, day, hour, minute).atZone(ZONE).toInstant().toEpochMilli()

internal val NOW: Long = at(15, 18, 0)

/** The first lines of `rent-dialogue`, as saved. */
internal val RENT_LINES = listOf(
    SavedExchange(Who.me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?"),
    SavedExchange(
        Who.guest,
        "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.",
        "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.",
    ),
)

internal val AR_TR = LanguagePair(Lang.ar, Lang.tr)

/** A memory store whose calls can be made to fail, one kind at a time. */
internal class FlakyHistory(val inner: MemoryHistoryStore = MemoryHistoryStore()) : HistoryStore {
    var failList = false
    var failConversation = false
    var failExchanges = false
    var failDelete = false
    var failDeleteAll = false

    override fun list(query: String): Flow<List<SavedConversation>> =
        if (failList) flow { throw IOException("list") } else inner.list(query)

    override suspend fun conversation(id: Long): SavedConversation? =
        if (failConversation) throw IOException("conversation") else inner.conversation(id)

    override suspend fun exchanges(id: Long): List<SavedExchange> =
        if (failExchanges) throw IOException("exchanges") else inner.exchanges(id)

    override suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long =
        inner.save(id, startedAt, pair, exchanges)

    override suspend fun delete(id: Long) = if (failDelete) throw IOException("delete") else inner.delete(id)

    override suspend fun deleteAll() = if (failDeleteAll) throw IOException("deleteAll") else inner.deleteAll()

    fun seed(startedAt: Long, exchanges: List<SavedExchange>, pair: LanguagePair = AR_TR): Long =
        runBlocking { inner.save(null, startedAt, pair, exchanges) }

    /** The conversations the store holds now, newest first. */
    fun all(): List<SavedConversation> = runBlocking { inner.list("").first() }
}

/**
 * The app's navigation with every phone part faked: the conversation's view-model and the saved conversation's replay
 * logic on fake connections, one slot, player, route and microphone, a memory history and settings, the microphone
 * permission granted, and a fixed clock and zone. Each connection is recorded, the conversation's and the replay's
 * apart.
 */
internal class AppHarness(
    private val rule: AndroidComposeTestRule<ActivityScenarioRule<ComponentActivity>, ComponentActivity>,
    settings: Settings = Settings(onboarded = true),
) {
    val log = mutableListOf<String>()
    val slot = SessionSlot()
    val player = FakePlayer(log)
    val route = FakeRoute(log)
    val mic = FakeMic(log)
    val history = FlakyHistory()
    val store = MemorySettingsStore(settings)
    val conversationConnections = mutableListOf<FakeTransport>()
    val replayConnections = mutableListOf<FakeTransport>()
    val viewModels = mutableListOf<ConversationViewModel>()
    val controllers = mutableListOf<ReplayController>()
    lateinit var nav: NavHostController

    private fun main() = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private fun newViewModel() = ConversationViewModel(
        sessions = { scope, hello, pair, initial ->
            SessionClient({ FakeTransport(log).also { conversationConnections += it } }, scope, hello, pair, initial, jitter = { 1.0 })
        },
        slot = slot,
        mic = mic,
        player = player,
        route = route,
        settingsStore = store,
        history = history,
        strings = S,
        now = { NOW },
        scope = main(),
        saveScope = main(),
    ).also { viewModels += it }

    private val replays = ReplayFactory { pair, exchanges, scope ->
        ReplayController(
            pair = pair,
            exchanges = exchanges,
            sessions = { s, hello, p, initial ->
                SessionClient({ FakeTransport(log).also { replayConnections += it } }, s, hello, p, initial, jitter = { 1.0 })
            },
            slot = slot,
            player = player,
            route = route,
            settingsStore = store,
            scope = scope,
            clock = SystemClock::elapsedRealtime,
        ).also { controllers += it }
    }

    val screens = PushedScreens(history, replays, now = { NOW }, zone = { ZONE })

    fun launch() {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(RECORD_AUDIO)
        rule.setContent {
            nav = rememberNavController()
            CompositionLocalProvider(LocalStrings provides S) { AppNav(store, S, ::newViewModel, screens, nav) }
        }
        rule.waitForIdle()
    }

    fun route(): String? = rule.runOnIdle { nav.currentDestination?.route }

    fun savedArgument(): Long? = rule.runOnIdle { nav.currentBackStackEntry?.arguments?.getLong("id") }

    /** The server sends [json] on [connection]. */
    fun serve(connection: FakeTransport, json: String) {
        rule.runOnIdle { connection.listener.onText(json) }
        rule.waitForIdle()
    }

    fun tapDescription(key: String) {
        rule.onNodeWithContentDescription(ar(key)).performClick()
        rule.waitForIdle()
    }

    fun click(key: String) {
        rule.onNodeWithText(ar(key)).performClick()
        rule.waitForIdle()
    }

    fun clickText(text: String) {
        rule.onNodeWithText(text).performClick()
        rule.waitForIdle()
    }

    /** The replay button of line [index] of the saved conversation. */
    fun replayButton(index: Int): SemanticsNodeInteraction = rule.onAllNodesWithContentDescription(ar("a11y.replay"))[index]

    /** Whether [text] is drawn, or said by a node that describes drawn lines (the saved lines are, A38). */
    fun shows(text: String): Boolean =
        rule.onAllNodes(hasText(text, substring = true) or hasContentDescription(text, substring = true), useUnmergedTree = true)
            .fetchSemanticsNodes().isNotEmpty()

    /** Runs the screen reader's custom action named [label] on [node]. */
    fun customAction(node: SemanticsNodeInteraction, label: String) {
        val actions = node.fetchSemanticsNode().config[SemanticsActions.CustomActions]
        rule.runOnIdle { actions.single { it.label == label }.action() }
        rule.waitForIdle()
    }

    /** The system back. */
    fun systemBack() {
        rule.runOnIdle { rule.activity.onBackPressedDispatcher.onBackPressed() }
        rule.waitForIdle()
    }

    fun routeReleases() = log.count { it == "route.release" }
}
