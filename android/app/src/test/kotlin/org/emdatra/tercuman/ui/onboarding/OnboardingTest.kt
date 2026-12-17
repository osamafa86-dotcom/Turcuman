package org.emdatra.tercuman.ui.onboarding

import android.Manifest.permission.RECORD_AUDIO
import android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivityResultRegistryOwner
import androidx.activity.result.ActivityResultRegistry
import androidx.activity.result.ActivityResultRegistryOwner
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.LocalSaveableStateRegistry
import androidx.compose.runtime.saveable.SaveableStateRegistry
import androidx.compose.runtime.setValue
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.click
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.core.app.ActivityOptionsCompat
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.ViewModelStoreOwner
import androidx.lifecycle.viewmodel.compose.LocalViewModelStoreOwner
import androidx.navigation.NavHostController
import androidx.navigation.compose.rememberNavController
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.emdatra.tercuman.MainActivity
import org.emdatra.tercuman.SessionSlot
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
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.conversation.FakeMic
import org.emdatra.tercuman.ui.conversation.FakePlayer
import org.emdatra.tercuman.ui.conversation.FakeRoute
import org.emdatra.tercuman.ui.conversation.FakeTransport
import org.emdatra.tercuman.ui.conversation.READY
import org.emdatra.tercuman.ui.conversation.final
import org.emdatra.tercuman.ui.conversation.translated
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.history.ReplayFactory
import org.emdatra.tercuman.ui.nav.AppNav
import org.emdatra.tercuman.ui.nav.PushedScreens
import org.emdatra.tercuman.ui.nav.Routes
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.Shadows.shadowOf

private val S = Strings.load()

private fun ar(key: String) = S.get(key, Lang.ar)

/** Records every launch instead of showing the system's dialog; the test answers with [answer]. */
private class TestRegistry : ActivityResultRegistry() {
    val requests = mutableListOf<Pair<Int, Any?>>()

    override fun <I, O> onLaunch(requestCode: Int, contract: ActivityResultContract<I, O>, input: I, options: ActivityOptionsCompat?) {
        requests += requestCode to input
    }

    fun answer(granted: Boolean) {
        dispatchResult(requests.last().first, granted)
    }
}

/** Counts which saved conversations were asked for: `continueSaved` asks first. */
private class CountingHistory(private val inner: MemoryHistoryStore = MemoryHistoryStore()) : HistoryStore by inner {
    val asked = mutableListOf<Long>()

    override suspend fun conversation(id: Long): SavedConversation? {
        asked += id
        return inner.conversation(id)
    }
}

/**
 * The app's navigation (Task 12) with the conversation's view-model on fakes: no network, no microphone. The
 * permission is Robolectric's (`grantPermissions` / `denyPermissions`); the permission dialog is [TestRegistry].
 */
@RunWith(RobolectricTestRunner::class)
class OnboardingTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private val app get() = RuntimeEnvironment.getApplication()
    private val log = mutableListOf<String>()
    private val transports = mutableListOf<FakeTransport>()
    private val registry = TestRegistry()
    private val history = CountingHistory()
    private var store = MemorySettingsStore()
    private lateinit var nav: NavHostController
    private var started = false
    private var launches by mutableIntStateOf(0)
    private val viewModels = mutableListOf<ConversationViewModel>()

    private fun newViewModel() = ConversationViewModel(
        sessions = { scope, hello, pair, initial ->
            SessionClient({ FakeTransport(log).also { transports += it } }, scope, hello, pair, initial, jitter = { 1.0 })
        },
        slot = SessionSlot(),
        mic = FakeMic(log),
        player = FakePlayer(log),
        route = FakeRoute(log),
        settingsStore = store,
        history = history,
        strings = S,
        now = { 0L },
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
        saveScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
    ).also { viewModels += it }

    /** History and settings open over the conversation; no saved conversation is opened in these tests. */
    private val screens = PushedScreens(history, ReplayFactory { _, _, _ -> error("no saved conversation is opened here") })

    private fun permission(granted: Boolean) {
        if (granted) shadowOf(app).grantPermissions(RECORD_AUDIO) else shadowOf(app).denyPermissions(RECORD_AUDIO)
    }

    /** Starts the app (again: a later launch, with a new navigation state) with these stored settings. */
    private fun launch(onboarded: Boolean, granted: Boolean, handheld: Boolean = false) {
        permission(granted)
        store = MemorySettingsStore(Settings(onboarded = onboarded, layoutHandheld = handheld))
        if (!started) {
            started = true
            rule.setContent { App() }
        } else {
            launches++
        }
        rule.waitForIdle()
    }

    private val owner = object : ActivityResultRegistryOwner {
        override val activityResultRegistry: ActivityResultRegistry = registry
    }

    @Composable
    private fun App() {
        key(launches) {
            nav = rememberNavController()
            CompositionLocalProvider(LocalActivityResultRegistryOwner provides owner) {
                AppNav(store, S, ::newViewModel, screens, nav)
            }
        }
    }

    /**
     * A configuration change: the activity is made again and its content composed from nothing, as
     * `MainActivity.onCreate` does; navigation state and view-models are kept.
     */
    private fun recreate() {
        rule.activityRule.scenario.recreate()
        rule.activityRule.scenario.onActivity { it.setContent { App() } }
        rule.waitForIdle()
    }

    private fun route(): String? = rule.runOnIdle { nav.currentDestination?.route }

    // --- the process killed in the background (review I1) ---

    /** What Android kept of the activity's state when it killed the process; null until then. */
    private var keptState: Map<String, List<Any?>>? = null
    private lateinit var saveable: SaveableStateRegistry
    private var viewModelStore = ViewModelStore()
    private var processAlive by mutableStateOf(true)

    /**
     * [App] in one process: its view-models live in [viewModelStore], its saved state in [saveable], which starts
     * from what Android kept ([keptState]). Each process composes it from nothing at the same place in the tree, so
     * the saved values are found under the same keys, as Android finds them.
     */
    @Composable
    private fun AppInProcess() {
        if (!processAlive) return
        val owner = remember {
            val store = viewModelStore
            object : ViewModelStoreOwner {
                override val viewModelStore = store
            }
        }
        val state = remember { SaveableStateRegistry(keptState) { true }.also { saveable = it } }
        CompositionLocalProvider(LocalSaveableStateRegistry provides state, LocalViewModelStoreOwner provides owner) {
            App()
        }
    }

    /**
     * The app goes to the background, Android saves its state and kills the process, and the app is opened again:
     * the composition starts from nothing with the kept state, and every view-model is new. (The old view-models died
     * with the process; they are cleared here only so that nothing of theirs runs on.)
     */
    private fun killInBackgroundAndReopen() {
        rule.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        rule.runOnIdle {
            keptState = saveable.performSave()
            processAlive = false
        }
        rule.waitForIdle()
        rule.runOnIdle {
            viewModelStore.clear()
            viewModelStore = ViewModelStore()
            processAlive = true
        }
        rule.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        rule.waitForIdle()
    }

    /** Whether a line holding [text] is on the conversation screen (each line describes itself with its text). */
    private fun showsLine(text: String): Boolean =
        rule.onAllNodes(hasContentDescription(text, substring = true), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()

    private fun micStarts() = log.count { it == "mic.start" }

    private fun shows(key: String) = rule.onNodeWithText(ar(key)).assertExists()

    private fun showsNo(key: String) = rule.onNodeWithText(ar(key)).assertDoesNotExist()

    private fun click(key: String) {
        rule.onNodeWithText(ar(key)).performClick()
        rule.waitForIdle()
    }

    private fun tap(description: String) {
        rule.onNodeWithContentDescription(ar(description)).performClick()
        rule.waitForIdle()
    }

    /** The answer to the latest request, given without a system dialog (the activity is never paused). */
    private fun answer(granted: Boolean) {
        if (granted) permission(true)
        rule.runOnIdle { registry.answer(granted) }
        rule.waitForIdle()
    }

    /** The answer to the latest request, given in the system's dialog: the activity is paused while it is shown. */
    private fun answerInDialog(granted: Boolean) {
        rule.activityRule.scenario.moveToState(Lifecycle.State.STARTED)
        if (granted) permission(true)
        rule.runOnIdle { registry.answer(granted) }
        rule.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        rule.waitForIdle()
    }

    private fun settingsOpened(): Boolean {
        val intent = shadowOf(app).nextStartedActivity ?: return false
        assertEquals(ACTION_APPLICATION_DETAILS_SETTINGS, intent.action)
        assertEquals("package:${app.packageName}", intent.dataString)
        return true
    }

    /**
     * Ruling A63 on the microphone screen shown now: every tap asks; a denial without a dialog opens the system
     * settings at once and the label becomes "open settings"; a denial through a dialog keeps or returns it to
     * "allow"; a grant opens the conversation.
     */
    private fun checkAnswers() {
        click("mic.allow")
        answerInDialog(granted = false)
        shows("mic.allow")
        assertFalse(settingsOpened(), "a denial through the dialog opens nothing")

        click("mic.allow")
        answer(granted = false)
        assertTrue(settingsOpened(), "a denial without a dialog opens the system settings on the same tap")
        shows("mic.openSettings")
        showsNo("mic.allow")

        click("mic.openSettings")
        assertEquals(3, registry.requests.size, "every tap asks")
        answerInDialog(granted = false)
        shows("mic.allow")
        assertFalse(settingsOpened())

        click("mic.allow")
        answer(granted = false)
        assertTrue(settingsOpened())
        click("mic.openSettings")
        assertEquals(5, registry.requests.size)
        answerInDialog(granted = true)
        assertEquals(Routes.CONVERSATION, route())
        showsNo("mic.title")
        assertEquals(1, micStarts(), log.toString())
    }

    /** The activity goes to the background and comes back; [meanwhile] runs while it is stopped. */
    private fun background(meanwhile: () -> Unit = {}) {
        rule.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        meanwhile()
        rule.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
        rule.waitForIdle()
    }

    @Test fun `first launch starts at welcome, later launches at conversation`() {
        launch(onboarded = false, granted = true)
        assertEquals(Routes.WELCOME, route())
        shows("welcome.title")
        shows("welcome.start")

        launch(onboarded = true, granted = true)
        assertEquals(Routes.CONVERSATION, route())
        showsNo("welcome.title")
        assertNull(rule.runOnIdle { nav.previousBackStackEntry }, "back from the conversation leaves the app")
    }

    @Test fun `start leads to the microphone screen when permission is missing, straight to conversation when granted`() {
        launch(onboarded = false, granted = false)
        click("welcome.start")
        assertEquals(Routes.MIC, route())
        assertTrue(store.current.onboarded)
        shows("mic.title")
        shows("mic.later")
        assertNull(rule.runOnIdle { nav.previousBackStackEntry }, "welcome is gone from the back stack")
        assertEquals(0, micStarts())

        launch(onboarded = false, granted = true)
        click("welcome.start")
        assertEquals(Routes.CONVERSATION, route())
        assertTrue(store.current.onboarded)
        assertNull(rule.runOnIdle { nav.previousBackStackEntry }, "welcome is gone from the back stack")
        assertEquals(1, micStarts(), log.toString())
    }

    @Test fun `allow requests RECORD_AUDIO, granted opens the conversation`() {
        launch(onboarded = false, granted = false)
        click("welcome.start")
        click("mic.allow")
        assertEquals(listOf<Any?>(RECORD_AUDIO), registry.requests.map { it.second })
        assertEquals(Routes.MIC, route())

        answer(granted = true)
        assertEquals(Routes.CONVERSATION, route())
        showsNo("mic.title")
        assertNull(rule.runOnIdle { nav.previousBackStackEntry }, "the microphone route is gone from the back stack")
        assertEquals(1, micStarts(), log.toString())
    }

    @Test fun `on route mic a denial with a dialog keeps allow, one without opens the app's system settings`() {
        launch(onboarded = false, granted = false)
        click("welcome.start")
        assertEquals(Routes.MIC, route())
        checkAnswers()
    }

    @Test fun `in the conversation's place a denial with a dialog keeps allow, one without opens the app's system settings`() {
        launch(onboarded = true, granted = false)
        shows("mic.title")
        checkAnswers()
    }

    @Test fun `after a denial through the dialog, a grant opens the conversation`() {
        launch(onboarded = false, granted = false)
        click("welcome.start")
        click("mic.allow")
        answerInDialog(granted = false)
        click("mic.allow")
        answerInDialog(granted = true)
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(1, micStarts(), log.toString())
    }

    @Test fun `granted in the system settings, the conversation opens on return`() {
        launch(onboarded = false, granted = false)
        click("welcome.start")
        click("mic.allow")
        answer(granted = false)
        assertTrue(settingsOpened())
        background { permission(true) }
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(1, micStarts(), log.toString())
    }

    @Test fun `not now leaves the app usable - history and settings open, conversation shows the microphone screen`() {
        launch(onboarded = false, granted = false)
        click("welcome.start")
        click("mic.later")
        assertEquals(Routes.CONVERSATION, route())
        assertNull(rule.runOnIdle { nav.previousBackStackEntry }, "the microphone route is gone from the back stack")
        shows("mic.title")
        shows("mic.allow")
        showsNo("mic.later")

        tap("history.title")
        assertEquals(Routes.HISTORY, route())
        tap("a11y.back")
        assertEquals(Routes.CONVERSATION, route())
        shows("mic.title")

        tap("settings.title")
        assertEquals(Routes.SETTINGS, route())
        tap("a11y.back")
        assertEquals(Routes.CONVERSATION, route())
        shows("mic.title")
        assertEquals(0, micStarts())
        assertEquals(0, transports.size, "no session is opened")
    }

    @Test fun `permission revoked while in background - returning to conversation shows the microphone screen, no crash`() {
        launch(onboarded = true, granted = true)
        assertEquals(1, micStarts(), log.toString())
        showsNo("mic.title")

        background { permission(false) }
        assertEquals(Routes.CONVERSATION, route())
        shows("mic.title")
        assertEquals(1, micStarts(), "the microphone is not started again: ${log}")
        assertEquals(1, log.count { it == "mic.stop" }, log.toString())

        // Granted again (in the system settings): the conversation comes back and listens.
        background { permission(true) }
        showsNo("mic.title")
        assertEquals(2, micStarts(), log.toString())
    }

    @Test fun `the view-model is not told it is visible while the permission is missing`() {
        launch(onboarded = true, granted = false)
        shows("mic.title")
        background()
        background()
        assertEquals(0, micStarts(), log.toString())
        assertEquals(0, transports.size, "no session is opened")

        click("mic.allow")
        answer(granted = true)
        showsNo("mic.title")
        assertEquals(1, micStarts(), log.toString())
        assertEquals(1, transports.size)
    }

    @Test fun `continueSaved is called once for the conversation route with saved=7, not again after the activity is re-created or on return`() {
        launch(onboarded = true, granted = true)
        assertEquals(emptyList(), history.asked)

        rule.runOnIdle {
            nav.navigate(Routes.conversation(saved = 7)) { popUpTo(Routes.CONVERSATION) { inclusive = true } }
        }
        rule.waitForIdle()
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(listOf(7L), history.asked)

        // A configuration change: the conversation composes from nothing; its view-model is the same one.
        recreate()
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(listOf(7L), history.asked)

        // Away and back.
        tap("history.title")
        tap("a11y.back")
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(listOf(7L), history.asked)
    }

    @Test fun `a continued conversation is not continued again by its route restored after the process was killed`() {
        val lines = listOf(SavedExchange(Who.me, "مرحبا", "Merhaba"), SavedExchange(Who.guest, "Nasılsın?", "كيف حالك؟"))
        val id = runBlocking { history.save(null, 1_000L, LanguagePair(Lang.ar, Lang.tr), lines) }
        permission(true)
        store = MemorySettingsStore(Settings(onboarded = true))
        rule.setContent { AppInProcess() }
        rule.waitForIdle()

        // The first navigation to it continues it.
        rule.runOnIdle { nav.navigate(Routes.conversation(saved = id)) { popUpTo(Routes.CONVERSATION) { inclusive = true } } }
        rule.waitForIdle()
        assertEquals(listOf(id), history.asked)
        assertEquals(listOf("h/1", "h/2"), viewModels.last().ui.value.owner.map { it.id })
        assertTrue(showsLine("مرحبا"))
        val made = viewModels.size

        killInBackgroundAndReopen()
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(id.toString(), rule.runOnIdle { nav.currentBackStackEntry?.arguments?.getString("id") }, "the route is restored as it was")
        assertEquals(made + 1, viewModels.size, "a new view-model")
        val ui = viewModels.last().ui.value
        assertEquals(emptyList(), ui.owner, "the conversation screen starts empty")
        assertEquals(emptyList(), ui.guest)
        assertFalse(showsLine("مرحبا"))

        // What is said now is a new conversation; the continued one stays in the history as it was.
        rule.runOnIdle {
            transports.last().listener.onText(READY)
            transports.last().listener.onText(final("u1", "شكرا"))
            transports.last().listener.onText(translated("u1", "Teşekkürler"))
        }
        rule.waitForIdle()
        background()
        assertEquals(lines, runBlocking { history.exchanges(id) })
        assertEquals(2, runBlocking { history.list("").first() }.size)
    }

    @Test fun `system bar icons are readable on what is under them`() {
        fun bars(): Pair<Boolean, Boolean> = rule.runOnIdle {
            val window = rule.activity.window
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            controller.isAppearanceLightStatusBars to controller.isAppearanceLightNavigationBars
        }
        // (dark status-bar icons, dark navigation-bar icons): true over Porcelain, false over Ink.
        launch(onboarded = false, granted = false)
        assertEquals(true to false, bars(), "welcome: Porcelain above, Ink below")
        click("welcome.start")
        assertEquals(true to true, bars(), "microphone screen, light system setting")
        click("mic.later")
        click("mic.allow")
        answerInDialog(granted = true)
        assertEquals(true to false, bars(), "facing conversation: the guest's Porcelain above, the owner's Ink below")
        tap("history.title")
        assertEquals(true to true, bars(), "history, light system setting")
        tap("a11y.back")
        assertEquals(true to false, bars(), "facing conversation again")
        background { permission(false) }
        shows("mic.title")
        assertEquals(true to true, bars(), "microphone screen in the conversation's place, light system setting")

        launch(onboarded = true, granted = true, handheld = true)
        assertEquals(false to false, bars(), "handheld conversation: Ink")
    }
}

/** The real app root: the activity, its container and the start destination. */
@RunWith(RobolectricTestRunner::class)
class AppRootTest {
    @get:Rule val rule = createAndroidComposeRule<MainActivity>()

    @Test fun `the app root provides the strings and renders its start destination`() {
        rule.waitUntil(timeoutMillis = 10_000) {
            rule.onAllNodes(hasText(ar("welcome.title"))).fetchSemanticsNodes().isNotEmpty()
        }
        rule.onNodeWithText(ar("welcome.start")).assertExists()
    }
}

/**
 * A small phone at large font scales (360×640 dp): the main button of each first-run screen stays on screen and
 * can be pressed; the Welcome screen's Latin wordmark stays inside its Porcelain part.
 */
@RunWith(RobolectricTestRunner::class)
class SmallScreenTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private var pressed = 0

    private fun show(content: @Composable () -> Unit) {
        rule.setContent { CompositionLocalProvider(LocalStrings provides S, content = content) }
        rule.waitForIdle()
    }

    /** The button [key] lies wholly inside the window, is displayed, and a press reaches it. */
    private fun pressable(key: String) {
        val root = rule.onRoot().fetchSemanticsNode().boundsInRoot
        val button = rule.onNodeWithText(ar(key)).assertIsDisplayed().assertHasClickAction()
        val bounds = button.fetchSemanticsNode().boundsInRoot
        assertTrue(bounds.top >= root.top && bounds.bottom <= root.bottom, "the button $bounds lies inside the window $root")
        button.performClick()
        rule.waitForIdle()
        assertEquals(1, pressed)
    }

    private fun welcome() {
        show { WelcomeScreen(onStart = { pressed++ }) }
        pressable("welcome.start")
        val part = rule.onNodeWithTag(WELCOME_GUEST_PART, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val latin = rule.onNodeWithTag(WELCOME_LATIN, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertTrue(latin.top >= part.top && latin.bottom <= part.bottom, "the Latin wordmark $latin lies inside its part $part")
    }

    private fun micRoute() {
        show { MicPermissionScreen(openSettings = false, onAllow = { pressed++ }, onLater = {}) }
        pressable("mic.allow")
    }

    private fun micInPlace() {
        show { MicPermissionScreen(openSettings = false, onAllow = { pressed++ }, onLater = null, onOpenHistory = {}, onOpenSettings = {}) }
        pressable("mic.allow")
    }

    @Config(qualifiers = SMALL, fontScale = 1.3f)
    @Test fun `welcome at font scale 1_3`() = welcome()

    @Config(qualifiers = SMALL, fontScale = 2.0f)
    @Test fun `welcome at font scale 2_0`() = welcome()

    @Config(qualifiers = SMALL, fontScale = 1.3f)
    @Test fun `microphone route at font scale 1_3`() = micRoute()

    @Config(qualifiers = SMALL, fontScale = 2.0f)
    @Test fun `microphone route at font scale 2_0`() = micRoute()

    @Config(qualifiers = SMALL, fontScale = 1.3f)
    @Test fun `microphone in place at font scale 1_3`() = micInPlace()

    @Config(qualifiers = SMALL, fontScale = 2.0f)
    @Test fun `microphone in place at font scale 2_0`() = micInPlace()

    @Test fun `the welcome seam is a picture - it takes no taps and is no control`() {
        var under = 0
        show {
            Box(Modifier.fillMaxSize().clickable { under++ }) { WelcomeScreen(onStart = {}) }
        }
        val seam = rule.onNodeWithTag(WELCOME_SEAM, useUnmergedTree = true)
        seam.assert(hasClickAction().not())
        seam.performTouchInput { click(center) }
        rule.waitForIdle()
        assertEquals(1, under, "the tap went through the seam")
    }

    private companion object {
        const val SMALL = "w360dp-h640dp-xhdpi"
    }
}

