package org.emdatra.tercuman.ui.conversation

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.CaptionKind
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Side
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.IconButton
import org.emdatra.tercuman.ui.components.LanguageChip
import org.emdatra.tercuman.ui.components.Seam
import org.emdatra.tercuman.ui.components.SeamState
import org.emdatra.tercuman.ui.theme.Tokens

/** What the conversation screen's controls do. The screen only reports; the view-model decides (A45, A47). */
interface ConversationActions {
    /** The seam, and the caption while the connection has ended. */
    fun toggleListening()
    fun openHistory()
    fun openSettings()
    fun toggleLayout()
    fun openMyLanguage()
    fun openGuestLanguage()
    fun replayForGuest()
    fun openFix(id: String, flag: Int)
    fun talk(who: Who, down: Boolean)
}

/**
 * The conversation screen in facing mode (spec §5): the guest's half above, turned 180°, the owner's below,
 * and the seam across the line between them. The app draws under the system bars: both surfaces reach the
 * screen's edges, the content keeps to the safe-drawing area, and the line between the halves is the vertical
 * centre of that area, so the halves share its height equally (A18). The seam band (112 dp) lies across that
 * line, under the controls rows, as in Figma A1: a tap that misses the controls reaches it.
 *
 * Copy comes from [LocalStrings]. The talk buttons, the sheets and handheld mode are drawn by Task 11.
 */
@Composable
fun ConversationScreen(ui: ConversationUi, actions: ConversationActions) {
    val strings = LocalStrings.current
    val insets = WindowInsets.safeDrawing
    val density = LocalDensity.current
    val top = insets.getTop(density)
    val bottom = insets.getBottom(density)
    val mine = ui.pair.mine
    val guest = ui.pair.guest
    val guestLook = ui.guestCaption?.let { captionLook(it, ui.speaker) }
    val ownerLook = ui.ownerCaption?.let { captionLook(it, ui.speaker) }
    val captionTap: (() -> Unit)? = if (ui.ended != null) actions::toggleListening else null
    Box(
        Modifier.fillMaxSize().drawBehind {
            val centre = top + (size.height - top - bottom) / 2f
            drawRect(Tokens.porcelain.surfaceBase, size = Size(size.width, centre))
            drawRect(Tokens.ink.surfaceBase, topLeft = Offset(0f, centre), size = Size(size.width, size.height - centre))
        },
    ) {
        Box(Modifier.fillMaxSize().windowInsetsPadding(insets)) {
            // First, so that the halves' controls lie over it and take the taps that land on them.
            Seam(
                ui.seam,
                onTap = actions::toggleListening,
                // Off and not ended (push-to-talk, reconnecting) a tap does nothing: a screen reader does not
                // announce the seam then, though the view-model still gets every tap (A10).
                modifier = Modifier.align(Alignment.Center).then(
                    if (ui.seam == SeamState.Off && ui.ended == null) Modifier.semantics { hideFromAccessibility() } else Modifier,
                ),
                contentDescription = seamDescription(ui, strings),
            )
            Column(Modifier.fillMaxSize()) {
                val guestName = strings.languageName(guest, guest)
                Half(
                    side = Side.guest,
                    lines = ui.guest,
                    caption = ui.guestCaption,
                    controls = {
                        LanguageChip(guestName, actions::openGuestLanguage)
                        Spacer(Modifier.weight(1f))
                        IconButton(
                            "speaker", tonal = false,
                            contentDescription = strings.get("a11y.replay", guest),
                            onClick = actions::replayForGuest,
                            enabled = ui.canReplayForGuest,
                        )
                    },
                    onFlagTap = null,
                    modifier = Modifier.weight(1f),
                    title = guestName,
                    captionRole = guestLook?.role,
                    captionIcon = guestLook?.icon,
                    onCaptionTap = captionTap,
                )
                val mineName = strings.languageName(mine, mine)
                Half(
                    side = Side.owner,
                    lines = ui.owner,
                    caption = ui.ownerCaption,
                    controls = {
                        LanguageChip(mineName, actions::openMyLanguage)
                        Spacer(Modifier.weight(1f))
                        Row(horizontalArrangement = Arrangement.spacedBy(Tokens.space[1])) {
                            IconButton("history", false, strings.get("history.title", Lang.ar), actions::openHistory)
                            IconButton("layout-facing", false, strings.get("a11y.layout.toHandheld", Lang.ar), actions::toggleLayout)
                            IconButton("settings", false, strings.get("settings.title", Lang.ar), actions::openSettings)
                        }
                    },
                    onFlagTap = actions::openFix,
                    modifier = Modifier.weight(1f),
                    title = mineName,
                    captionRole = ownerLook?.role,
                    captionIcon = ownerLook?.icon,
                    onCaptionTap = captionTap,
                )
            }
        }
    }
}

/**
 * The seam's description for a screen reader: pause while it listens, resume while paused or while a tap starts
 * a new session; none while it is Off and a tap does nothing (push-to-talk, reconnecting).
 */
private fun seamDescription(ui: ConversationUi, strings: Strings): String? = when {
    ui.ended != null || ui.seam == SeamState.Paused -> strings.get("a11y.resume", Lang.ar)
    ui.seam == SeamState.Off -> null
    else -> strings.get("a11y.pause", Lang.ar)
}

/** How a status caption is drawn: in the colour of [role] (neutral when null), after [icon] (none when null). */
internal data class CaptionLook(val role: Who?, val icon: String?)

/**
 * The look of [caption] while [speaker] has the turn, as Figma draws it. Listening, translating and reading take the
 * speaker's colour; paused, offline, ended, limit and idle stay neutral. The icon follows what the caption is: the
 * microphone while listening, the speaker while reading, pause while paused, no connection while offline or ended;
 * none while translating or idle. Chosen from [Caption.kind], never from the text.
 */
internal fun captionLook(caption: Caption, speaker: Who?): CaptionLook = when (caption.kind) {
    CaptionKind.listening -> CaptionLook(speaker, "mic")
    CaptionKind.translating -> CaptionLook(speaker, null)
    CaptionKind.reading -> CaptionLook(speaker, "speaker")
    CaptionKind.paused -> CaptionLook(null, "pause")
    CaptionKind.offline, CaptionKind.ended, CaptionKind.limit -> CaptionLook(null, "wifi-off")
    CaptionKind.idle, null -> CaptionLook(null, null)
}

/**
 * The conversation screen bound to [viewModel]: it draws [ConversationUi], sends the controls to the view-model,
 * keeps the screen awake while shown, and tells the view-model when the screen is visible (`ON_START` of
 * [LocalLifecycleOwner]) and when it is not (`ON_STOP`, or this screen leaving while its owner is started).
 * [LocalStrings] must be provided by the caller.
 */
@Composable
fun ConversationRoute(viewModel: ConversationViewModel, onOpenHistory: () -> Unit, onOpenSettings: () -> Unit) {
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    val currentUi by rememberUpdatedState(ui)
    val history by rememberUpdatedState(onOpenHistory)
    val settings by rememberUpdatedState(onOpenSettings)

    val view = LocalView.current
    DisposableEffect(view) {
        view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }

    val owner = LocalLifecycleOwner.current
    DisposableEffect(owner, viewModel) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> viewModel.onVisible()
                Lifecycle.Event.ON_STOP -> viewModel.onHidden()
                else -> Unit
            }
        }
        owner.lifecycle.addObserver(observer)
        onDispose {
            owner.lifecycle.removeObserver(observer)
            if (owner.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) viewModel.onHidden()
        }
    }

    val actions = remember(viewModel) {
        object : ConversationActions {
            override fun toggleListening() = viewModel.toggleListening()
            override fun openHistory() = history()
            override fun openSettings() = settings()
            override fun toggleLayout() = viewModel.setHandheld(!currentUi.handheld)

            // The language sheets are Task 11.
            override fun openMyLanguage() = Unit
            override fun openGuestLanguage() = Unit
            override fun replayForGuest() = viewModel.replayForGuest()
            override fun openFix(id: String, flag: Int) = viewModel.openFix(id, flag)
            override fun talk(who: Who, down: Boolean) = viewModel.talk(who, down)
        }
    }
    ConversationScreen(ui, actions)
}
