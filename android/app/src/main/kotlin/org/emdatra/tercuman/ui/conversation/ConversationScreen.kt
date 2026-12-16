package org.emdatra.tercuman.ui.conversation

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.ui.components.TalkButton
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Mode
import org.emdatra.tercuman.ui.theme.SystemBarIcons
import org.emdatra.tercuman.ui.theme.Type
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

/**
 * What the conversation screen's controls do. The screen only reports; the view-model decides (A45, A47). Which
 * language sheet is open is the screen's own state; the fix sheet is [ConversationUi.fix].
 */
interface ConversationActions {
    /** The seam, the handheld listen button, and the caption while the connection has ended. */
    fun toggleListening()
    fun openHistory()
    fun openSettings()
    fun toggleLayout()
    fun replayForGuest()
    fun openFix(id: String, flag: Int)
    fun talk(who: Who, down: Boolean)

    /** An alternative, or the word the owner typed, for the open fix sheet. */
    fun chooseFix(replacement: String)

    /** "The word is correct". */
    fun keepWord()

    /** The fix sheet closes without a choice (scrim, system back). */
    fun dismissFix()
    fun setGuestLanguage(lang: Lang)

    /** Speaks [text] in [lang] again (a handheld exchange). */
    fun replay(text: String, lang: Lang)
}

/**
 * The conversation screen (spec §5): facing mode ([FacingLayout]) or, when [ConversationUi.handheld], handheld
 * mode ([HandheldLayout]). It keeps which language sheet is open, across configuration changes, and which talk
 * button is down: one at a time; [ConversationActions.talk] gets each accepted press and its release exactly once.
 * Copy comes from [LocalStrings].
 */
@Composable
fun ConversationScreen(ui: ConversationUi, actions: ConversationActions) {
    var languages by rememberSaveable { mutableStateOf<LanguageSheet?>(null) }
    var held by remember { mutableStateOf<Who?>(null) }
    val hold: (Who, Boolean) -> Unit = { who, down ->
        if (down) {
            if (held == null) {
                held = who
                actions.talk(who, true)
            }
        } else if (held == who) {
            held = null
            actions.talk(who, false)
        }
    }
    val open: (LanguageSheet) -> Unit = { which ->
        if (ui.fix != null) actions.dismissFix()
        languages = which
    }
    // A fix sheet, however it opens (a flag on the owner half stays reachable under the guest's sheet), closes any
    // language sheet for good: it does not come back when the fix sheet closes.
    val fixOpen = ui.fix != null
    LaunchedEffect(fixOpen) { if (fixOpen) languages = null }
    val close = { languages = null }
    val choose: (Lang) -> Unit = { lang ->
        languages = null
        if (lang != ui.pair.guest) actions.setGuestLanguage(lang)
    }
    // The owner's sheets: the fix sheet when the view-model has one open, else the owner's language sheet. In
    // handheld mode it is the only language sheet: both chips open it (A56).
    val ownerSheet: @Composable () -> Unit = {
        val fix = ui.fix
        if (fix != null) {
            FixWordSheet(fix, ui.owner.firstOrNull { it.id == fix.id }, actions::chooseFix, actions::keepWord, actions::dismissFix)
        } else if (languages == LanguageSheet.mine || (ui.handheld && languages != null)) {
            MyLanguageSheet(ui.pair, choose, close)
        }
    }
    val guestSheet: @Composable () -> Unit = {
        if (ui.fix == null && languages == LanguageSheet.guest) GuestLanguageSheet(ui.pair, choose, close)
    }
    // Facing: the guest's Porcelain half under the status bar, the owner's Ink half over the navigation bar.
    // Handheld: one Ink screen (A62).
    SystemBarIcons(statusBarOver = if (ui.handheld) Mode.Ink else Mode.Porcelain, navigationBarOver = Mode.Ink)
    if (ui.handheld) {
        // The guest's own sheet exists only in the facing layout, inside the guest half (A56).
        HandheldLayout(ui, actions, held, hold, open, ownerSheet)
    } else {
        FacingLayout(ui, actions, held, hold, open, ownerSheet, guestSheet)
    }
}

/**
 * Facing mode: the guest's half above, turned 180°, the owner's below, and the seam across the line between
 * them. The app draws under the system bars: both surfaces reach the screen's edges, the content keeps to the
 * safe-drawing area, and the line between the halves is the vertical centre of that area, so the halves share its
 * height equally (A18). The seam band (112 dp) lies across that line, under the controls rows, as in Figma A1: a
 * tap that misses the controls reaches it. In push-to-talk mode each half shows its talk button at the reader's
 * edge. Each half draws its sheet inside itself, turned with it.
 */
@Composable
private fun FacingLayout(
    ui: ConversationUi,
    actions: ConversationActions,
    held: Who?,
    hold: (Who, Boolean) -> Unit,
    open: (LanguageSheet) -> Unit,
    ownerSheet: @Composable () -> Unit,
    guestSheet: @Composable () -> Unit,
) {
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
    val ptt = ui.mode == ListenMode.ptt
    @Composable
    fun talk(who: Who, lang: Lang) {
        val label = strings.get(if (held == who) "ptt.release" else "ptt.hold", lang)
        // Centred in the half, as in Figma 09.
        TalkControl(who, held == who, label, { hold(who, it) }, description = label, captionIsDescription = true, Modifier.fillMaxWidth())
    }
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
                        LanguageChip(guestName, { open(LanguageSheet.guest) })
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
                    footer = if (ptt) { { talk(Who.guest, guest) } } else null,
                    sheet = guestSheet,
                )
                val mineName = strings.languageName(mine, mine)
                Half(
                    side = Side.owner,
                    lines = ui.owner,
                    caption = ui.ownerCaption,
                    controls = {
                        LanguageChip(mineName, { open(LanguageSheet.mine) })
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
                    footer = if (ptt) { { talk(Who.me, mine) } } else null,
                    sheet = ownerSheet,
                )
            }
        }
    }
}

/**
 * A talk button of [role] (Figma `Button/Talk`, 9:103) with [label] under it in Label/M (Figma 09 Push to talk,
 * 13:634): `text/secondary` at rest, the role's text colour while [held]; 8 dp between them. [description] is what
 * a screen reader says for the button; when it is the label itself ([captionIsDescription]) the label is not read a
 * second time.
 */
@Composable
internal fun TalkControl(
    role: Who,
    held: Boolean,
    label: String,
    onHold: (Boolean) -> Unit,
    description: String,
    captionIsDescription: Boolean,
    modifier: Modifier = Modifier,
) {
    val p = LocalPalette.current
    val color = when {
        !held -> p.textSecondary
        role == Who.me -> p.meText
        else -> p.guestText
    }
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(Tokens.space[2])) {
        TalkButton(role, held, onHold, description)
        BasicText(
            label,
            if (captionIsDescription) Modifier.clearAndSetSemantics {} else Modifier,
            style = Type.labelM.copy(color = color, textAlign = TextAlign.Center),
        )
    }
}

/**
 * The description of the seam and the handheld listen button: pause while it listens, resume while paused or while a tap starts
 * a new session; none while it is Off and a tap does nothing (push-to-talk, reconnecting).
 */
internal fun seamDescription(ui: ConversationUi, strings: Strings): String? = when {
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

            override fun replayForGuest() = viewModel.replayForGuest()
            override fun openFix(id: String, flag: Int) = viewModel.openFix(id, flag)
            override fun talk(who: Who, down: Boolean) = viewModel.talk(who, down)
            override fun chooseFix(replacement: String) = viewModel.chooseFix(replacement)
            override fun keepWord() = viewModel.keepWord()
            override fun dismissFix() = viewModel.dismissFix()
            override fun setGuestLanguage(lang: Lang) = viewModel.setGuestLanguage(lang)
            override fun replay(text: String, lang: Lang) = viewModel.replay(text, lang)
        }
    }
    ConversationScreen(ui, actions)
}
