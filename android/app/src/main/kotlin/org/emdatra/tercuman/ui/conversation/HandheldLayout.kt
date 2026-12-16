package org.emdatra.tercuman.ui.conversation

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.CaptionKind
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Line
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.ExchangeBlock
import org.emdatra.tercuman.ui.components.IconButton
import org.emdatra.tercuman.ui.components.LanguageChip
import org.emdatra.tercuman.ui.components.ListenButton
import org.emdatra.tercuman.ui.components.SeamState
import org.emdatra.tercuman.ui.components.StatusCaption
import org.emdatra.tercuman.ui.components.Waveform
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Mode
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens

// Figma iOS 10 Handheld (13:784), drawn in Ink as spec §5 says (the frame is Porcelain; A7). Measured from the
// frame: the controls row 6 dp under the status bar, the transcript 16 dp under it and 24 dp from the sides, the
// exchanges 20 dp apart, the 112 dp waveform band 16 dp under the transcript and 8 dp above the home indicator.

/** Opacity of the exchange before the newest one (Figma instance 13:869). */
private const val PREVIOUS_ALPHA = 0.8f

/** Opacity of every older exchange (Figma instances 13:837 and 13:853). */
private const val OLDER_ALPHA = 0.5f

/** The most a replayed text may hold (A16). */
private const val MAX_REPLAY = 2000

/** One utterance as handheld mode shows it: its line on the owner half ([mine], Arabic) and on the guest half. */
internal data class ExchangeLines(val id: String, val role: Who, val mine: Line?, val guest: Line?)

/**
 * The utterances of [owner] and [guest] (both oldest first, both in the order of the conversation), each with its
 * line on either half. A line on one half only (not translated yet) is placed among the others in its own list's
 * order.
 */
internal fun exchanges(owner: List<Line>, guest: List<Line>): List<ExchangeLines> {
    val ownerIds = owner.mapTo(HashSet()) { it.id }
    val guestById = guest.associateBy { it.id }
    val out = mutableListOf<ExchangeLines>()
    var j = 0
    for (line in owner) {
        if (line.id in guestById) {
            // Guest-only lines that come before this shared one.
            while (j < guest.size && guest[j].id != line.id) {
                if (guest[j].id !in ownerIds) out += ExchangeLines(guest[j].id, guest[j].role, null, guest[j])
                j++
            }
            j++
            out += ExchangeLines(line.id, line.role, line, guestById[line.id])
        } else {
            out += ExchangeLines(line.id, line.role, line, null)
        }
    }
    while (j < guest.size) {
        if (guest[j].id !in ownerIds) out += ExchangeLines(guest[j].id, guest[j].role, null, guest[j])
        j++
    }
    return out
}

/**
 * Handheld mode (spec §5): one Ink, right-to-left screen. A controls row (both language chips at the leading
 * edge, then `history`, `layout-handheld` and `settings`), the exchanges with the newest at the bottom, and the
 * listen button over the [Waveform]; in push-to-talk mode two talk buttons stand in its place (A26). The open
 * [sheet] covers everything under the controls row. [held] is the talk button that is down.
 */
@Composable
internal fun HandheldLayout(
    ui: ConversationUi,
    actions: ConversationActions,
    held: Who?,
    onHold: (Who, Boolean) -> Unit,
    onOpenSheet: (LanguageSheet) -> Unit,
    sheet: @Composable () -> Unit,
) {
    val strings = LocalStrings.current
    TercumanTheme(Mode.Ink) {
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
            val p = LocalPalette.current
            Box(Modifier.fillMaxSize().background(p.surfaceBase)) {
                Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(top = 6.dp)) {
                    Row(
                        Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(horizontal = Tokens.space[4]),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        LanguageChip(strings.languageName(ui.pair.mine, ui.pair.mine), { onOpenSheet(LanguageSheet.mine) })
                        Spacer(Modifier.width(Tokens.space[2]))
                        // The guest's language reads left to right, chevron on its right, as in frame 10; like the
                        // Arabic chip it opens the owner's language sheet (A56).
                        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
                            LanguageChip(strings.languageName(ui.pair.guest, ui.pair.guest), { onOpenSheet(LanguageSheet.mine) })
                        }
                        Spacer(Modifier.weight(1f))
                        Row(horizontalArrangement = Arrangement.spacedBy(Tokens.space[1])) {
                            IconButton("history", false, strings.get("history.title", Lang.ar), actions::openHistory)
                            IconButton("layout-handheld", false, strings.get("a11y.layout.toFacing", Lang.ar), actions::toggleLayout)
                            IconButton("settings", false, strings.get("settings.title", Lang.ar), actions::openSettings)
                        }
                    }
                    Box(Modifier.weight(1f).fillMaxWidth()) {
                        Column(Modifier.fillMaxSize()) {
                            Spacer(Modifier.height(Tokens.space[4]))
                            Exchanges(ui, actions, Modifier.weight(1f).fillMaxWidth().padding(horizontal = Tokens.space[6]))
                            Spacer(Modifier.height(Tokens.space[4]))
                            if (ui.mode == ListenMode.ptt) {
                                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
                                    for (who in listOf(Who.me, Who.guest)) {
                                        val down = held == who
                                        TalkControl(
                                            who, down,
                                            label = strings.get(if (down) "ptt.release" else "ptt.hold", Lang.ar),
                                            onHold = { onHold(who, it) },
                                            description = strings.get(if (who == Who.me) "a11y.speaker.me" else "a11y.speaker.guest", Lang.ar),
                                            captionIsDescription = false,
                                        )
                                    }
                                }
                            } else {
                                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                                    Waveform(waveSpeaker(ui))
                                    val inert = ui.seam == SeamState.Off && ui.ended == null
                                    // Reconnecting, a tap does nothing: not announced, though the view-model gets it (A10).
                                    ListenButton(
                                        ui.seam, actions::toggleListening, seamDescription(ui, strings),
                                        if (inert) Modifier.semantics { hideFromAccessibility() } else Modifier,
                                    )
                                }
                            }
                            Spacer(Modifier.height(Tokens.space[2]))
                        }
                        Box(Modifier.fillMaxSize().padding(top = Tokens.space[3])) { sheet() }
                    }
                }
            }
        }
    }
}

/** Whose voice the waveform shows: the speaker while a voice is heard (listening) or spoken (reading); else none. */
private fun waveSpeaker(ui: ConversationUi): Who? {
    val voiced = listOf(ui.ownerCaption, ui.guestCaption).any { it?.kind == CaptionKind.listening || it?.kind == CaptionKind.reading }
    return if (voiced) ui.speaker else null
}

/**
 * The exchanges, newest at the bottom: the newest Live, the one before it at [PREVIOUS_ALPHA], older ones at
 * [OLDER_ALPHA] (marker and both texts alike, as Figma fades whole instances). The owner's caption stands over the
 * newest; with no exchange it stands alone, the idle hint centred.
 */
@Composable
private fun Exchanges(ui: ConversationUi, actions: ConversationActions, modifier: Modifier) {
    val strings = LocalStrings.current
    val items = remember(ui.owner, ui.guest) { exchanges(ui.owner, ui.guest) }
    val caption = ui.ownerCaption
    val look = caption?.let { captionLook(it, ui.speaker) }
    val captionTap: (() -> Unit)? = if (ui.ended != null) actions::toggleListening else null
    if (items.isEmpty()) {
        Box(modifier) {
            if (caption?.body != null) {
                StatusCaption(caption, Who.me, Modifier.align(Alignment.Center), onTap = captionTap)
            } else {
                StatusCaption(caption, look?.role, Modifier.align(Alignment.BottomStart).padding(start = TEXT_INSET), icon = look?.icon, onTap = captionTap)
            }
        }
        return
    }
    val newestFirst = items.asReversed()
    val state = rememberLazyListState()
    LaunchedEffect(items.last().id) { state.scrollToItem(0) }
    val replay = strings.get("a11y.replay", Lang.ar)
    val fix = strings.get("a11y.fix", Lang.ar)
    LazyColumn(
        modifier,
        state = state,
        reverseLayout = true,
        verticalArrangement = Arrangement.spacedBy(Tokens.space[5], Alignment.Bottom),
    ) {
        items(newestFirst.size, key = { newestFirst[it].id }) { i ->
            val e = newestFirst[i]
            Column(verticalArrangement = Arrangement.spacedBy(Tokens.space[1])) {
                if (i == 0 && caption != null) {
                    // Over the exchanges the idle hint is its title alone, as on the owner half.
                    StatusCaption(
                        if (caption.body != null) Caption(caption.title) else caption,
                        if (caption.body != null) null else look?.role,
                        Modifier.padding(start = TEXT_INSET),
                        icon = if (caption.body != null) null else look?.icon,
                        onTap = captionTap,
                    )
                }
                Exchange(e, live = i == 0, ui, actions, replay, fix, Modifier.alpha(if (i == 0) 1f else if (i == 1) PREVIOUS_ALPHA else OLDER_ALPHA))
            }
        }
    }
}

/**
 * One exchange: the Arabic as the headline (the reader's language) and the guest's language under it. A flag in
 * an exchange of `me` opens the fix sheet, by a tap or a screen reader's action. Its replay button speaks the
 * translation again: the guest's line for `me`, the Arabic for the guest; texts as stored, never as drawn.
 */
@Composable
private fun Exchange(
    e: ExchangeLines,
    live: Boolean,
    ui: ConversationUi,
    actions: ConversationActions,
    replayDescription: String,
    fixLabel: String,
    modifier: Modifier,
) {
    val head = e.mine ?: e.guest ?: return
    val other = if (e.mine != null) e.guest else null
    val target = if (e.role == Who.me) e.guest else e.mine
    val fixable = e.role == Who.me && e.mine != null
    val flags = if (fixable) head.flags.filter { it.start >= 0 && it.start < it.end && it.end <= head.text.length } else emptyList()
    // A screen reader reads the exchange as one node, as a line of the owner half: the speaker, then both texts as
    // stored (never as drawn), with one fix action per flag; the replay button is its own node.
    val strings = LocalStrings.current
    val speaker = strings.get(if (e.role == Who.me) "a11y.speaker.me" else "a11y.speaker.guest", Lang.ar)
    val spoken = listOfNotNull(speaker, head.text, other?.text?.takeIf { it.isNotEmpty() }).joinToString("\n")
    ExchangeBlock(
        role = e.role,
        text = head.text,
        otherLanguage = other?.text.orEmpty(),
        live = live,
        onReplay = target?.let { t -> { actions.replay(t.text, t.lang) } },
        modifier = modifier,
        replayEnabled = target != null && ui.canReplay && target.text.length <= MAX_REPLAY,
        replayDescription = replayDescription,
        flags = head.flags,
        otherFlags = other?.flags.orEmpty(),
        onFlagTap = if (fixable) { n -> actions.openFix(e.id, n) } else null,
        textSemantics = {
            contentDescription = spoken
            if (flags.isNotEmpty()) {
                customActions = flags.map { f ->
                    CustomAccessibilityAction(fixLabel + " " + head.text.substring(f.start, f.end)) {
                        actions.openFix(e.id, f.n)
                        true
                    }
                }
            }
        },
    )
}
