package org.emdatra.tercuman.ui.nav

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import org.emdatra.tercuman.AppContainer
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.data.SettingsStore
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.IconButton
import org.emdatra.tercuman.ui.conversation.ConversationRoute
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.onboarding.MicPermission
import org.emdatra.tercuman.ui.onboarding.WelcomeScreen
import org.emdatra.tercuman.ui.onboarding.hasMicPermission
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.SystemBarIcons
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.systemMode

/** The app's destinations. `history`, `saved/{id}` and `settings` are filled by Task 13. */
object Routes {
    const val WELCOME = "welcome"
    const val MIC = "mic"

    /** The conversation; with `saved`, it continues that saved conversation. */
    const val CONVERSATION = "conversation?saved={id}"
    const val HISTORY = "history"
    const val SAVED = "saved/{id}"
    const val SETTINGS = "settings"

    fun conversation(saved: Long? = null): String = if (saved == null) "conversation" else "conversation?saved=$saved"
}

/** The app's screens and the way between them, for [container]; the root of the activity's content. */
@Composable
fun AppNav(container: AppContainer) = AppNav(container.settings, container.strings, container::conversationViewModel)

/**
 * The navigation host. It provides [strings] as [LocalStrings] around every screen. The first destination is
 * `welcome` until the owner has pressed its button once (`Settings.onboarded`), then the conversation; nothing is
 * drawn until the stored settings are read. `welcome` and `mic` leave the back stack when left, so back from the
 * conversation leaves the app; from history, saved and settings it goes back one step.
 *
 * The conversation's view-model ([newConversation]) belongs to the conversation's back-stack entry. Whenever the
 * conversation becomes visible the microphone permission is checked first: without it the microphone screen is
 * shown in the conversation's place and the view-model is not told that the screen is visible.
 */
@Composable
internal fun AppNav(
    settings: SettingsStore,
    strings: Strings,
    newConversation: () -> ConversationViewModel,
    navController: NavHostController = rememberNavController(),
) {
    val start by produceState<String?>(null, settings) {
        value = if (settings.settings.first().onboarded) Routes.CONVERSATION else Routes.WELCOME
    }
    // How many requests for the microphone came back denied: shared by both places of the microphone screen.
    var denials by rememberSaveable { mutableIntStateOf(0) }
    val nav = navController
    val history = { nav.navigate(Routes.HISTORY) }
    val settingsScreen = { nav.navigate(Routes.SETTINGS) }
    val back: () -> Unit = { nav.popBackStack() }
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
                    denials = denials,
                    onDenied = { denials++ },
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
                val continued = viewModel { SavedContinuation() }
                LaunchedEffect(viewModel, saved) {
                    if (saved != null && continued.id != saved) {
                        continued.id = saved
                        viewModel.continueSaved(saved)
                    }
                }
                Conversation(
                    viewModel,
                    denials = denials,
                    onDenied = { denials++ },
                    onOpenHistory = history,
                    onOpenSettings = settingsScreen,
                )
            }
            composable(Routes.HISTORY) { Placeholder(back) }
            composable(Routes.SAVED, arguments = listOf(navArgument("id") { type = NavType.LongType })) { Placeholder(back) }
            composable(Routes.SETTINGS) { Placeholder(back) }
        }
    }
}

/**
 * Which saved conversation the conversation's view-model has been asked to continue; it lives as long as that
 * view-model (the same back-stack entry), so a recomposition or a return to the conversation does not ask again.
 */
private class SavedContinuation : ViewModel() {
    var id: Long? = null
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
    denials: Int,
    onDenied: () -> Unit,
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
            denials = denials,
            onDenied = onDenied,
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

/** An empty screen with a back button, in the system setting's mode, until Task 13 draws [Routes.HISTORY] and the rest. */
@Composable
private fun Placeholder(onBack: () -> Unit) {
    val mode = systemMode()
    SystemBarIcons(statusBarOver = mode, navigationBarOver = mode)
    TercumanTheme(mode) {
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            Box(Modifier.fillMaxSize().background(LocalPalette.current.surfaceBase)) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .windowInsetsPadding(WindowInsets.safeDrawing)
                        .padding(top = 6.dp)
                        .heightIn(min = 40.dp)
                        .padding(horizontal = Tokens.space[4]),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Back points to the right in a right-to-left screen (Figma iOS 12).
                    IconButton("chevron-right", false, LocalStrings.current.get("a11y.back", Lang.ar), onBack)
                }
            }
        }
    }
}
