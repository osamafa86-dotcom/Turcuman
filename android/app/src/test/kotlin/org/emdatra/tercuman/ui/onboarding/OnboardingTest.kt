package org.emdatra.tercuman.ui.onboarding

import android.Manifest.permission.RECORD_AUDIO
import android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivityResultRegistryOwner
import androidx.activity.result.ActivityResultRegistry
import androidx.activity.result.ActivityResultRegistryOwner
import androidx.activity.result.contract.ActivityResultContract
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.core.app.ActivityOptionsCompat
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.navigation.NavHostController
import androidx.navigation.compose.rememberNavController
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.emdatra.tercuman.MainActivity
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.data.MemoryHistoryStore
import org.emdatra.tercuman.data.MemorySettingsStore
import org.emdatra.tercuman.data.SavedConversation
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.conversation.FakeMic
import org.emdatra.tercuman.ui.conversation.FakePlayer
import org.emdatra.tercuman.ui.conversation.FakeRoute
import org.emdatra.tercuman.ui.conversation.FakeTransport
import org.emdatra.tercuman.ui.nav.AppNav
import org.emdatra.tercuman.ui.nav.Routes
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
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
    private var strings by mutableStateOf(S)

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
    )

    private fun permission(granted: Boolean) {
        if (granted) shadowOf(app).grantPermissions(RECORD_AUDIO) else shadowOf(app).denyPermissions(RECORD_AUDIO)
    }

    /** Starts the app (again: a later launch, with a new navigation state) with these stored settings. */
    private fun launch(onboarded: Boolean, granted: Boolean, handheld: Boolean = false) {
        permission(granted)
        store = MemorySettingsStore(Settings(onboarded = onboarded, layoutHandheld = handheld))
        if (!started) {
            started = true
            val owner = object : ActivityResultRegistryOwner {
                override val activityResultRegistry: ActivityResultRegistry = registry
            }
            rule.setContent {
                key(launches) {
                    nav = rememberNavController()
                    CompositionLocalProvider(LocalActivityResultRegistryOwner provides owner) {
                        AppNav(store, strings, ::newViewModel, nav)
                    }
                }
            }
        } else {
            launches++
        }
        rule.waitForIdle()
    }

    private fun route(): String? = rule.runOnIdle { nav.currentDestination?.route }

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

    private fun answer(granted: Boolean) {
        if (granted) permission(true)
        rule.runOnIdle { registry.answer(granted) }
        rule.waitForIdle()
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

    @Test fun `after a permanent denial the allow button opens the app's system settings screen`() {
        launch(onboarded = false, granted = false)
        click("welcome.start")

        // Denied, and Android would still explain: the button asks again.
        shadowOf(app.packageManager).setShouldShowRequestPermissionRationale(RECORD_AUDIO, true)
        click("mic.allow")
        answer(granted = false)
        showsNo("mic.openSettings")
        click("mic.allow")
        assertEquals(2, registry.requests.size)

        // Denied for good: Android would no longer ask, so the button opens the app's settings.
        shadowOf(app.packageManager).setShouldShowRequestPermissionRationale(RECORD_AUDIO, false)
        answer(granted = false)
        showsNo("mic.allow")
        click("mic.openSettings")
        assertEquals(2, registry.requests.size, "no further request")
        val intent = assertNotNull(shadowOf(app).nextStartedActivity)
        assertEquals(ACTION_APPLICATION_DETAILS_SETTINGS, intent.action)
        assertEquals("package:${app.packageName}", intent.dataString)

        // Granted in the system settings: back in the app, the conversation opens.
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

    @Test fun `continueSaved is called once for the conversation route with saved=7 and not again after a recomposition`() {
        launch(onboarded = true, granted = true)
        assertEquals(emptyList(), history.asked)

        rule.runOnIdle {
            nav.navigate(Routes.conversation(saved = 7)) { popUpTo(Routes.CONVERSATION) { inclusive = true } }
        }
        rule.waitForIdle()
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(listOf(7L), history.asked)

        // Everything under the app root composes again.
        strings = Strings.load()
        rule.waitForIdle()
        assertEquals(listOf(7L), history.asked)

        // Away and back.
        tap("history.title")
        tap("a11y.back")
        assertEquals(Routes.CONVERSATION, route())
        assertEquals(listOf(7L), history.asked)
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
        assertEquals(true to true, bars(), "microphone screen in the conversation's place")
        click("mic.allow")
        answer(granted = true)
        assertEquals(true to false, bars(), "facing conversation: the guest's Porcelain above, the owner's Ink below")
        tap("history.title")
        assertEquals(true to true, bars(), "history, light system setting")
        tap("a11y.back")
        assertEquals(true to false, bars(), "facing conversation again")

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

