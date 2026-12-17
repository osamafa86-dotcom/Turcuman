package org.emdatra.tercuman.ui.history

import android.content.ClipboardManager
import android.content.Intent
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import androidx.compose.ui.test.swipeRight
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import java.time.Duration
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.core.historyDay
import org.emdatra.tercuman.core.savedCopyText
import org.emdatra.tercuman.ui.conversation.READY
import org.emdatra.tercuman.ui.conversation.final
import org.emdatra.tercuman.ui.conversation.translated
import org.emdatra.tercuman.ui.conversation.typeOf
import org.emdatra.tercuman.ui.conversation.wire
import org.emdatra.tercuman.ui.nav.AR_TR
import org.emdatra.tercuman.ui.nav.AppHarness
import org.emdatra.tercuman.ui.nav.BYE_TEXT
import org.emdatra.tercuman.ui.nav.NOW
import org.emdatra.tercuman.ui.nav.RENT_LINES
import org.emdatra.tercuman.ui.nav.Routes
import org.emdatra.tercuman.ui.nav.S
import org.emdatra.tercuman.ui.nav.ZONE
import org.emdatra.tercuman.ui.nav.ar
import org.emdatra.tercuman.ui.nav.at
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

private val TODAY_RENT = at(15, 14, 20)

/**
 * History and the saved conversation through the app's real navigation, every phone part faked (spec §5 "History";
 * Task 13 notes; iOS rulings I35–I37, I50).
 */
@RunWith(RobolectricTestRunner::class)
class HistoryScreensTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private val app = AppHarness(rule)
    private val history get() = app.history

    private fun openHistory() {
        app.launch()
        app.tapDescription("history.title")
        assertEquals(Routes.HISTORY, app.route())
    }

    /** History, then the conversation [id] (seeded before). */
    private fun openSaved(title: String) {
        openHistory()
        app.clickText(title)
        assertEquals(Routes.SAVED, app.route())
    }

    private fun seedRent(): Long = history.seed(TODAY_RENT, RENT_LINES)

    private fun rowNode(title: String) = rule.onNodeWithText(title)

    // --- history ---

    @Test fun `rows are grouped under day headers newest first and show title, guest language and time - no length`() {
        history.seed(at(13, 12, 30), listOf(SavedExchange(Who.me, "أحتاج فاتورة باسم الشركة", "I need an invoice")), pair = LanguagePair(Lang.ar, Lang.en))
        history.seed(at(14, 17, 40), listOf(SavedExchange(Who.me, "أريد موعداً عند طبيب الأسنان", "Diş hekimi")))
        history.seed(at(15, 10, 5), listOf(SavedExchange(Who.me, "بكم الكيلو لو سمحت؟", "Kilosu kaç?")))
        seedRent()
        openHistory()

        val tops = listOf(
            ar("history.today"), "مرحبا، البيت لسّا للإيجار؟", "بكم الكيلو لو سمحت؟",
            ar("history.yesterday"), "أريد موعداً عند طبيب الأسنان",
            historyDay(at(13, 12, 30), NOW, ZONE, S), "أحتاج فاتورة باسم الشركة",
        ).map { rule.onNodeWithText(it, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.top }
        assertEquals(tops.sorted(), tops, "headers and rows are in this order from the top")
        rule.onNodeWithText("14:20", useUnmergedTree = true).assertExists()
        rule.onNodeWithText("10:05", useUnmergedTree = true).assertExists()
        // The meta line is exactly the guest language's Arabic name: no length is written.
        assertEquals(3, rule.onAllNodesWithText(S.languageName(Lang.tr, Lang.ar), useUnmergedTree = true).fetchSemanticsNodes().size)
        rule.onNodeWithText(S.languageName(Lang.en, Lang.ar), useUnmergedTree = true).assertExists()
    }

    @Test fun `an empty history shows the title and the search field only`() {
        openHistory()
        rule.onNodeWithText(ar("history.title")).assertExists()
        rule.onNodeWithContentDescription(ar("history.search")).assertExists()
        rule.onNodeWithText(ar("history.today")).assertDoesNotExist()
        rule.onNodeWithText(ar("history.yesterday")).assertDoesNotExist()
    }

    @Test fun `search matches Arabic without the alef forms and diacritics, and Turkish whatever its case`() {
        seedRent()
        history.seed(at(15, 10, 5), listOf(SavedExchange(Who.me, "بكم الكيلو لو سمحت؟", "Kilosu kaç?")))
        openHistory()
        rule.onNodeWithContentDescription(ar("history.search")).performTextInput("ايجار")
        rule.waitForIdle()
        assertTrue(app.shows("مرحبا، البيت لسّا للإيجار؟"))
        assertFalse(app.shows("بكم الكيلو لو سمحت؟"))

        rule.onNodeWithContentDescription(ar("history.search")).performTextInput("x")
        rule.waitForIdle()
        assertFalse(app.shows("مرحبا، البيت لسّا للإيجار؟"), "ايجارx matches nothing")
    }

    @Test fun `a Turkish query in capitals finds the conversation`() {
        seedRent()
        openHistory()
        rule.onNodeWithContentDescription(ar("history.search")).performTextInput("KİRALIK")
        rule.waitForIdle()
        assertTrue(app.shows("مرحبا، البيت لسّا للإيجار؟"))
    }

    @Test fun `a row opens saved with its id, and the back button and the system back return to history`() {
        val id = seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        assertEquals(id, app.savedArgument())
        app.tapDescription("a11y.back")
        assertEquals(Routes.HISTORY, app.route())

        app.clickText("مرحبا، البيت لسّا للإيجار؟")
        assertEquals(Routes.SAVED, app.route())
        app.systemBack()
        assertEquals(Routes.HISTORY, app.route())
        app.systemBack()
        assertEquals(Routes.CONVERSATION, app.route())
    }

    @Test fun `swiping a row to its trailing edge deletes that conversation, and TalkBack is offered the same action`() {
        val a = history.seed(at(15, 9, 0), listOf(SavedExchange(Who.me, "السطر الأول", "Birinci")))
        val b = history.seed(at(15, 10, 0), listOf(SavedExchange(Who.me, "السطر الثاني", "İkinci")))
        val c = history.seed(at(15, 11, 0), listOf(SavedExchange(Who.me, "السطر الثالث", "Üçüncü")))
        openHistory()

        // A drag to the left (start to end, against the platform's trailing swipe): nothing.
        rowNode("السطر الأول").performTouchInput { swipeLeft() }
        rule.waitForIdle()
        assertEquals(listOf(c, b, a), history.all().map { it.id })

        // The platform's trailing swipe (end to start; in right-to-left a drag to the right, ruling A70): deleted,
        // with no question.
        rowNode("السطر الأول").performTouchInput { swipeRight() }
        rule.waitForIdle()
        assertEquals(listOf(c, b), history.all().map { it.id })
        assertFalse(app.shows("السطر الأول"))

        // The screen reader's action.
        app.customAction(rowNode("السطر الثاني"), ar("a11y.delete"))
        assertEquals(listOf(c), history.all().map { it.id })
        assertFalse(app.shows("السطر الثاني"))
        assertTrue(app.shows("السطر الثالث"))
    }

    @Test fun `a list that fails keeps the rows shown, and nothing crashes`() {
        seedRent()
        openHistory()
        history.failList = true
        rule.onNodeWithContentDescription(ar("history.search")).performTextInput("x")
        rule.waitForIdle()
        assertTrue(app.shows("مرحبا، البيت لسّا للإيجار؟"))
        assertEquals(Routes.HISTORY, app.route())
    }

    @Test fun `a list that fails from the start shows the empty screen, and nothing crashes`() {
        seedRent()
        history.failList = true
        openHistory()
        rule.onNodeWithText(ar("history.title")).assertExists()
        assertFalse(app.shows("مرحبا، البيت لسّا للإيجار؟"))
    }

    @Test fun `a delete that fails keeps its row, and nothing crashes`() {
        val id = seedRent()
        openHistory()
        history.failDelete = true
        rowNode("مرحبا، البيت لسّا للإيجار؟").performTouchInput { swipeRight() }
        rule.waitForIdle()
        app.customAction(rowNode("مرحبا، البيت لسّا للإيجار؟"), ar("a11y.delete"))
        assertEquals(listOf(id), history.all().map { it.id })
        assertTrue(app.shows("مرحبا، البيت لسّا للإيجار؟"))
    }

    // --- the saved conversation ---

    @Test fun `the bar has the day and time, the meta line both languages, and every line its two texts`() {
        seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        rule.onNodeWithText(ar("history.today") + " \u00B7 14:20").assertExists()
        rule.onNodeWithText(S.languageName(Lang.ar, Lang.ar) + " \u00B7 " + S.languageName(Lang.tr, Lang.ar)).assertExists()
        for (e in RENT_LINES) {
            assertTrue(app.shows(e.source))
            assertTrue(app.shows(e.target))
        }
        rule.onNodeWithContentDescription(ar("a11y.share")).assertExists()
        rule.onNodeWithText(ar("saved.continue")).assertExists()
        rule.onNodeWithText(ar("saved.copy")).assertExists()
    }

    @Test fun `replay on a saved line sends speak with the stored translation and its language`() {
        seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        assertTrue(app.replayConnections.isEmpty(), "no session before a tap")
        app.replayButton(0).performClick()
        rule.waitForIdle()
        val connection = app.replayConnections.single()
        app.serve(connection, READY)
        assertEquals(wire(ClientMsg.Speak("r1", "Merhaba, ev hâlâ kiralık mı?", Lang.tr)), connection.texts.last())

        app.replayButton(1).performClick()
        rule.waitForIdle()
        assertEquals(wire(ClientMsg.Speak("r2", RENT_LINES[1].target, Lang.ar)), connection.texts.last())
        assertEquals(1, app.replayConnections.size)
        assertEquals(1, app.controllers.size, "one replay logic for the visit")
    }

    @Test fun `a replay is offered up to 2000 characters, disabled at 2001, and not drawn without a translation`() {
        history.seed(
            TODAY_RENT,
            listOf(
                SavedExchange(Who.me, "ألفان", "a".repeat(2000)),
                SavedExchange(Who.me, "ألفان وواحد", "a".repeat(2001)),
                SavedExchange(Who.guest, "Çevrilmedi", ""),
            ),
        )
        openSaved("ألفان")
        assertEquals(2, rule.onAllNodesWithContentDescription(ar("a11y.replay")).fetchSemanticsNodes().size)
        app.replayButton(0).assertIsEnabled()
        app.replayButton(1).assertIsNotEnabled()
        app.replayButton(1).performClick()
        rule.waitForIdle()
        assertTrue(app.replayConnections.isEmpty())
    }

    @Test fun `copy puts the source and translation of every exchange on the clipboard`() {
        seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        app.click("saved.copy")
        val clipboard = RuntimeEnvironment.getApplication().getSystemService(ClipboardManager::class.java)
        val text = clipboard.primaryClip!!.getItemAt(0).text.toString()
        assertTrue(text.startsWith("مرحبا، البيت لسّا للإيجار؟\nMerhaba, ev hâlâ kiralık mı?\n\n"))
        assertEquals(savedCopyText(RENT_LINES), text)
    }

    @Test fun `share offers the same text to the system's share sheet`() {
        seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        app.tapDescription("a11y.share")
        val chooser = shadowOf(RuntimeEnvironment.getApplication()).nextStartedActivity
        assertNotNull(chooser)
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        @Suppress("DEPRECATION")
        val send = chooser.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)!!
        assertEquals(Intent.ACTION_SEND, send.action)
        assertEquals("text/plain", send.type)
        assertEquals(savedCopyText(RENT_LINES), send.getStringExtra(Intent.EXTRA_TEXT))
    }

    @Test fun `continue opens the conversation route with saved = this id`() {
        val id = seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        app.click("saved.continue")
        assertEquals(Routes.CONVERSATION, app.route())
        assertEquals(id.toString(), rule.runOnIdle { app.nav.currentBackStackEntry?.arguments?.getString("id") })
        assertNull(rule.runOnIdle { app.nav.previousBackStackEntry }, "history and saved are gone from the stack")
        // The conversation now shows the saved lines.
        assertTrue(app.viewModels.last().ui.value.owner.isNotEmpty())
    }

    @Test fun `while a replay waits and the connection is down the caption says so in Arabic`() {
        seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        app.replayButton(0).performClick()
        rule.waitForIdle()
        rule.runOnIdle { app.replayConnections.single().listener.onFailure(null) }
        rule.waitForIdle()
        rule.onNodeWithText(ar("status.offline")).assertExists()
    }

    // --- every exit ends with the replay shut down (iOS ruling I50) ---

    /** A replay was tapped and sent on an online session; returns the release count before the exit. */
    private fun replaying(): Int {
        seedRent()
        openSaved("مرحبا، البيت لسّا للإيجار؟")
        app.replayButton(0).performClick()
        rule.waitForIdle()
        app.serve(app.replayConnections.single(), READY)
        assertEquals("speak", typeOf(app.replayConnections.single().texts.last()))
        return app.routeReleases()
    }

    private fun expectShutDown(releasesBefore: Int) {
        val connection = app.replayConnections.single()
        assertEquals(BYE_TEXT, connection.texts.last(), "the session said bye")
        assertTrue(connection.closed, "the connection is closed")
        assertEquals(releasesBefore + 1, app.routeReleases(), "the route was released once: ${app.log}")
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(120))
        rule.waitForIdle()
        assertEquals(releasesBefore + 1, app.routeReleases(), "and not again: ${app.log}")
        assertEquals(1, app.replayConnections.size, "no session is opened again by itself")
    }

    @Test fun `the back button shuts the replay down`() {
        val releases = replaying()
        app.tapDescription("a11y.back")
        assertEquals(Routes.HISTORY, app.route())
        expectShutDown(releases)
    }

    @Test fun `the system back shuts the replay down`() {
        val releases = replaying()
        app.systemBack()
        assertEquals(Routes.HISTORY, app.route())
        expectShutDown(releases)
    }

    @Test fun `continue shuts the replay down`() {
        val releases = replaying()
        app.click("saved.continue")
        assertEquals(Routes.CONVERSATION, app.route())
        expectShutDown(releases)
    }

    @Test fun `the app leaving the front shuts the replay down, and the next tap opens a fresh session (ON_STOP)`() {
        val releases = replaying()
        rule.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        rule.waitForIdle()
        expectShutDown(releases)
        rule.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        rule.waitForIdle()
        assertEquals(Routes.SAVED, app.route(), "the screen stays")
        app.replayButton(0).performClick()
        rule.waitForIdle()
        assertEquals(2, app.replayConnections.size)
        assertEquals(1, app.controllers.size, "still the visit's one replay logic")
    }

    @Test fun `clearing the screen's view-model shuts the replay down`() {
        val id = history.seed(TODAY_RENT, RENT_LINES)
        val store = ViewModelStore()
        val vm = rule.runOnIdle {
            ViewModelProvider(
                store,
                object : ViewModelProvider.Factory {
                    @Suppress("UNCHECKED_CAST")
                    override fun <T : ViewModel> create(modelClass: Class<T>): T = SavedConversationViewModel(
                        id, history, app.screens.replays, CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
                    ) as T
                },
            )[SavedConversationViewModel::class.java]
        }
        rule.waitForIdle()
        assertTrue(vm.page.value is SavedPage.Shown)
        rule.runOnIdle { vm.replay(0) }
        rule.waitForIdle()
        app.serve(app.replayConnections.single(), READY)
        val releases = app.routeReleases()
        rule.runOnIdle { store.clear() }
        rule.waitForIdle()
        expectShutDown(releases)
    }

    // --- a saved conversation that is not there ---

    @Test fun `a saved id whose conversation is gone leaves at once and never shows an empty screen`() {
        seedRent()
        openHistory()
        rule.runOnIdle { app.nav.navigate(Routes.saved(99)) }
        rule.waitForIdle()
        assertEquals(Routes.HISTORY, app.route())
        rule.onNodeWithText(ar("saved.continue")).assertDoesNotExist()
        assertTrue(app.controllers.isEmpty(), "no replay logic is built for it")
    }

    @Test fun `a conversation deleted after the list was drawn leaves at once`() {
        val id = seedRent()
        openHistory()
        runBlocking { history.inner.delete(id) }
        rule.runOnIdle { app.nav.navigate(Routes.saved(id)) }
        rule.waitForIdle()
        assertEquals(Routes.HISTORY, app.route())
    }

    @Test fun `a store that fails to read the conversation or its lines leaves at once, and nothing crashes`() {
        seedRent()
        openHistory()
        history.failConversation = true
        app.clickText("مرحبا، البيت لسّا للإيجار؟")
        assertEquals(Routes.HISTORY, app.route())
        history.failConversation = false
        history.failExchanges = true
        app.clickText("مرحبا، البيت لسّا للإيجار؟")
        assertEquals(Routes.HISTORY, app.route())
        assertTrue(app.controllers.isEmpty())
    }

    // --- a deleted conversation clears the conversation screen (A34) ---

    /** A conversation with one translated line is on the conversation screen and saved; returns its source line. */
    private fun conversationSaved(): String {
        app.launch()
        val connection = app.conversationConnections.single()
        app.serve(connection, READY)
        app.serve(connection, final("u1", "أهلاً بك في البيت"))
        app.serve(connection, translated("u1", "Eve hoş geldin"))
        assertTrue(app.shows("أهلاً بك في البيت"))
        assertEquals(1, history.all().size, "saved after its translation")
        return "أهلاً بك في البيت"
    }

    private fun expectConversationCleared(line: String) {
        assertEquals(Routes.CONVERSATION, app.route())
        assertFalse(app.shows(line), "no line of it is shown")
        val ui = app.viewModels.single().ui.value
        assertTrue(ui.owner.isEmpty() && ui.guest.isEmpty(), "the view-model holds no line")
        assertTrue(history.all().isEmpty(), "and it is not saved again")
    }

    @Test fun `a conversation deleted from history is cleared from the conversation screen`() {
        val line = conversationSaved()
        app.tapDescription("history.title")
        rowNode(line).performTouchInput { swipeRight() }
        rule.waitForIdle()
        assertTrue(history.all().isEmpty())
        app.tapDescription("a11y.back")
        expectConversationCleared(line)
    }

    @Test fun `a conversation deleted by delete all in settings is cleared from the conversation screen`() {
        val line = conversationSaved()
        app.tapDescription("settings.title")
        app.click("settings.deleteAll")
        app.click("settings.deleteAll.confirm")
        assertTrue(history.all().isEmpty())
        app.tapDescription("a11y.back")
        expectConversationCleared(line)
    }
}
