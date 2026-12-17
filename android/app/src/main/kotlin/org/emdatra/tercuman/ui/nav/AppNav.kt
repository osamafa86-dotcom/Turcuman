package org.emdatra.tercuman.ui.nav

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import java.time.ZoneId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import org.emdatra.tercuman.AppContainer
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.data.SettingsStore
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.conversation.ConversationRoute
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.history.HistoryRoute
import org.emdatra.tercuman.ui.history.HistoryViewModel
import org.emdatra.tercuman.ui.history.ReplayFactory
import org.emdatra.tercuman.ui.history.SavedConversationRoute
import org.emdatra.tercuman.ui.history.SavedConversationViewModel
import org.emdatra.tercuman.ui.onboarding.MicPermission
import org.emdatra.tercuman.ui.onboarding.WelcomeScreen
import org.emdatra.tercuman.ui.onboarding.hasMicPermission
import org.emdatra.tercuman.ui.settings.SettingsRoute

/** The app's destinations. */
object Routes {
    const val WELCOME = "welcome"
    const val MIC = "mic"

    /** The conversation; with `saved`, it continues that saved conversation. */
    const val CONVERSATION = "conversation?saved={id}"
    const val HISTORY = "history"
    const val SAVED = "saved/{id}"
    const val SETTINGS = "settings"

    fun conversation(saved: Long? = null): String = if (saved == null) "conversation" else "conversation?saved=$saved"

    fun saved(id: Long): String = "saved/$id"
}

/**
 * What the history, saved-conversation and settings screens use besides the settings and the strings: the saved
 * conversations, the replay logic of a saved conversation (`AppContainer.replayController`), and the clock and time
 * zone that place conversations in days (the phone's in the app, fixed in tests).
 */
class PushedScreens(
    val history: HistoryStore,
    val replays: ReplayFactory,
    val now: () -> Long = System::currentTimeMillis,
    val zone: () -> ZoneId = ZoneId::systemDefault,
)

/** The app's screens and the way between them, for [container]; the root of the activity's content. */
@Composable
fun AppNav(container: AppContainer) = AppNav(
    container.settings,
    container.strings,
    container::conversationViewModel,
    PushedScreens(container.history, ReplayFactory(container::replayController)),
)

/**
 * The navigation host. It provides [strings] as [LocalStrings] around every screen. The first destination is
 * `welcome` until the owner has pressed its button once (`Settings.onboarded`), then the conversation; nothing is
 * drawn until the stored settings are read. `welcome` and `mic` leave the back stack when left, so back from the
 * conversation leaves the app; from history, saved and settings it goes back one step.
 *
 * The conversation's view-model ([newConversation]) belongs to the conversation's back-stack entry. Whenever the
 * conversation becomes visible the microphone permission is checked first: without it the microphone screen is
 * shown in the conversation's place and the view-model is not told that the screen is visible.
 *
 * History, a saved conversation and settings use [screens]; each has a view-model of its back-stack entry where it
 * keeps state. A saved conversation is opened by id: one that is no longer in the store leaves at once. Its
 * "continue" opens the conversation route with `saved = id` in place of everything on the stack; that entry continues
 * it once, and never again, not even when Android restores the entry after killing the process. Every way back,
 * the screens' own buttons and the system back, goes back one step; the screens' own controls act only while their
 * entry is the current one, so a second tap during a transition does not go back twice.
 */
@Composable
internal fun AppNav(
    settings: SettingsStore,
    strings: Strings,
    newConversation: () -> ConversationViewModel,
    screens: PushedScreens,
    navController: NavHostController = rememberNavController(),
) {
    val start by produceState<String?>(null, settings) {
        value = if (settings.settings.first().onboarded) Routes.CONVERSATION else Routes.WELCOME
    }
    val nav = navController
    val history = { nav.navigate(Routes.HISTORY) }
    val settingsScreen = { nav.navigate(Routes.SETTINGS) }
    /** Goes back from [entry] when it is the current entry (not twice, nor from a screen already leaving). */
    fun back(entry: NavBackStackEntry) {
        if (nav.currentBackStackEntry?.id == entry.id) nav.popBackStack()
    }
    fun toConversation(from: String) = nav.navigate(Routes.conversation()) { popUpTo(from) { inclusive = true } }

    CompositionLocalProvider(LocalStrings provides strings) {
        val first = start ?: return@CompositionLocalProvider
        NavHost(nav, startDestination = first) {
            composable(Routes.WELCOME) {
                val context = LocalContext.current
                val scope = rememberCoroutineScope()
                var pressed by remember { mutableStateOf(false) }
                WelcomeScreen(onStart = {
                    if (!pressed) {
                        pressed = true
                        scope.launch {
                            settings.update { it.copy(onboarded = true) }
                            if (hasMicPermission(context)) toConversation(Routes.WELCOME) else {
                                nav.navigate(Routes.MIC) { popUpTo(Routes.WELCOME) { inclusive = true } }
                            }
                        }
                    }
                })
            }
            composable(Routes.MIC) {
                MicPermission(
                    onGranted = { toConversation(Routes.MIC) },
                    onLater = { toConversation(Routes.MIC) },
                )
            }
            composable(
                Routes.CONVERSATION,
                arguments = listOf(navArgument("id") { type = NavType.StringType; nullable = true; defaultValue = null }),
            ) { entry ->
                val saved = entry.arguments?.getString("id")?.toLongOrNull()
                val viewModel = viewModel { newConversation() }
                val continued = viewModel { SavedContinuation(createSavedStateHandle()) }
                LaunchedEffect(viewModel, saved) {
                    if (saved != null && continued.id != saved) {
                        continued.id = saved
                        viewModel.continueSaved(saved)
                    }
                }
                Conversation(
                    viewModel,
                    onOpenHistory = history,
                    onOpenSettings = settingsScreen,
                )
            }
            composable(Routes.HISTORY) { entry ->
                val viewModel = viewModel {
                    HistoryViewModel(screens.history, strings, screens.now, screens.zone, mainScope())
                }
                HistoryRoute(
                    viewModel,
                    onOpen = { id -> if (nav.currentBackStackEntry?.id == entry.id) nav.navigate(Routes.saved(id)) },
                    onBack = { back(entry) },
                )
            }
            composable(Routes.SAVED, arguments = listOf(navArgument("id") { type = NavType.LongType })) { entry ->
                val id = entry.arguments?.getLong("id") ?: 0L
                val viewModel = viewModel { SavedConversationViewModel(id, screens.history, screens.replays, mainScope()) }
                SavedConversationRoute(
                    viewModel,
                    now = screens.now,
                    zone = screens.zone(),
                    onBack = { back(entry) },
                    onContinue = { saved ->
                        if (nav.currentBackStackEntry?.id == entry.id) {
                            nav.navigate(Routes.conversation(saved)) { popUpTo(Routes.CONVERSATION) { inclusive = true } }
                        }
                    },
                    onMissing = { back(entry) },
                )
            }
            composable(Routes.SETTINGS) { entry ->
                SettingsRoute(settings, screens.history, onBack = { back(entry) })
            }
        }
    }
}

/**
 * Which saved conversation the conversation's view-model has been asked to continue. It lives as long as that
 * view-model (the same back-stack entry), so a recomposition, a configuration change or a return to the conversation
 * does not ask again. It is also kept in the entry's saved [state], which Android restores with the route after it
 * killed the process: the route still says `saved = id`, but the new view-model is not asked to continue it, so the
 * conversation screen starts empty and the conversation is in the history (spec §5; review I1).
 */
private class SavedContinuation(private val state: SavedStateHandle) : ViewModel() {
    var id: Long?
        get() = state[KEY]
        set(value) {
            state[KEY] = value
        }

    private companion object {
        /** Not `id`: the handle also holds the route's arguments under their own names. */
        const val KEY = "continued"
    }
}

/**
 * The conversation, behind the microphone permission. [ConversationRoute] sees a lifecycle that follows the
 * back-stack entry's but stays below `STARTED` while the permission is missing; the permission is checked at
 * each `ON_START` of the entry before that lifecycle moves on, so the view-model is never told the screen is
 * visible without it. Meanwhile the microphone screen stands in the conversation's place.
 */
@Composable
private fun Conversation(
    viewModel: ConversationViewModel,
    onOpenHistory: () -> Unit,
    onOpenSettings: () -> Unit,
) {
    val context = LocalContext.current
    val entry = LocalLifecycleOwner.current
    val gate = remember(entry) { PermissionGate(entry) { hasMicPermission(context) } }
    DisposableEffect(gate) {
        gate.attach()
        onDispose { gate.detach() }
    }
    if (gate.open) {
        CompositionLocalProvider(LocalLifecycleOwner provides gate) {
            ConversationRoute(viewModel, onOpenHistory, onOpenSettings)
        }
    } else {
        MicPermission(
            onGranted = gate::recheck,
            onLater = null,
            onOpenHistory = onOpenHistory,
            onOpenSettings = onOpenSettings,
        )
    }
}

/**
 * A lifecycle that follows [parent]'s, except that it stays `CREATED` while [allowed] is false. [allowed] is
 * asked whenever [parent] reaches `STARTED` (and on [recheck]); [open] says what it answered last.
 */
private class PermissionGate(private val parent: LifecycleOwner, private val allowed: () -> Boolean) :
    LifecycleOwner, LifecycleEventObserver {
    private val registry = LifecycleRegistry(this)
    override val lifecycle: Lifecycle get() = registry

    var open by mutableStateOf(allowed())
        private set

    fun attach() = parent.lifecycle.addObserver(this)

    fun detach() {
        parent.lifecycle.removeObserver(this)
        move(Lifecycle.State.DESTROYED)
    }

    override fun onStateChanged(source: LifecycleOwner, event: Lifecycle.Event) = recheck()

    fun recheck() {
        val state = parent.lifecycle.currentState
        val started = state.isAtLeast(Lifecycle.State.STARTED)
        if (started) open = allowed()
        move(if (started && !open) Lifecycle.State.CREATED else state)
    }

    private fun move(target: Lifecycle.State) {
        val current = registry.currentState
        if (current == Lifecycle.State.DESTROYED || target == Lifecycle.State.INITIALIZED) return
        if (target == Lifecycle.State.DESTROYED && current == Lifecycle.State.INITIALIZED) return
        registry.currentState = target
    }
}

/** A scope on the main thread for a view-model of a screen, cancelled by that view-model when it is cleared. */
private fun mainScope() = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
