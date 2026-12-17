package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsPropertyReceiver
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

// Figma `Exchange` (11:146).

private val REPLAY_ICON = 20.dp

/** The smallest comfortable touch target (Android accessibility guidance). */
private val REPLAY_TARGET = 48.dp

/**
 * One sentence in both languages, for handheld mode and saved conversations: the marker of [role] at the
 * leading edge, the reader's [text] as the headline (Display/Live when [live], else Body/L), [otherLanguage]
 * under it in Body/M `text/secondary`, both aligned to the leading edge of the layout. With [onReplay] a 20 dp
 * speaker at the trailing edge replays the translation ([replayDescription] is what a screen reader says);
 * Numbers written in groups are drawn left to right and kept on one line ([drawnText]). [replayEnabled] false shows it dimmed and
 * inert (paused, offline, text too long); [replayActive] draws it in the speaker's colour (`me/text`, `guest/text`)
 * while its replay is asked for or playing (as the iPhone's block; a screen reader is told nothing more than
 * [replayDescription]). [flags] and [otherFlags] index into [text] and [otherLanguage]; each
 * flagged range is underlined in `flag/text`, and with [onFlagTap] a tap on a flagged word of the headline gets its
 * `n`. An empty [otherLanguage] (not translated yet) draws no second line. With [textSemantics] the two lines
 * are one screen-reader node holding only what it sets (the drawn strings are not exposed); the replay button
 * stays a node of its own.
 */
@Composable
fun ExchangeBlock(
    role: Who,
    text: String,
    otherLanguage: String,
    live: Boolean,
    onReplay: (() -> Unit)?,
    modifier: Modifier = Modifier,
    replayEnabled: Boolean = true,
    replayActive: Boolean = false,
    replayDescription: String? = null,
    flags: List<Flag> = emptyList(),
    otherFlags: List<Flag> = emptyList(),
    onFlagTap: ((flag: Int) -> Unit)? = null,
    textSemantics: (SemanticsPropertyReceiver.() -> Unit)? = null,
) {
    val p = LocalPalette.current
    val headline = if (live) Type.displayLive else Type.bodyL
    val lineHeight = with(LocalDensity.current) { headline.lineHeight.toDp() }
    // Each line takes its direction from its own text (a Turkish line keeps its "?" at the end), and both line up
    // with the leading edge of the layout, as in Figma.
    val align = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextAlign.Right else TextAlign.Left
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(Tokens.space[3])) {
        Box(Modifier.width(12.dp).height(lineHeight), contentAlignment = Alignment.Center) {
            Marker(role, markerColor(role, p))
        }
        Column(
            Modifier.weight(1f).then(if (textSemantics != null) Modifier.clearAndSetSemantics(textSemantics) else Modifier),
            verticalArrangement = Arrangement.spacedBy(Tokens.space[0])) {
            // Drawn from the display text: numbers written in groups are wrapped, the flags move with them.
            val shown = remember(text, flags) { drawnText(text, flags) }
            val shownText = remember(shown, p.flagText) { annotatedLine(shown.text, shown.flags, p.flagText) }
            var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
            val currentFlags by rememberUpdatedState(shown.flags)
            val currentOnFlagTap by rememberUpdatedState(onFlagTap)
            val tap = if (onFlagTap == null) Modifier else Modifier.pointerInput(Unit) {
                detectTapGestures { position ->
                    val l = layout ?: return@detectTapGestures
                    flagAt(l, currentFlags, position)?.let { currentOnFlagTap?.invoke(it.n) }
                }
            }
            BasicText(
                shownText,
                tap,
                style = headline.copy(color = p.textPrimary, textAlign = align, textDirection = TextDirection.Content),
                onTextLayout = { layout = it },
            )
            if (otherLanguage.isNotEmpty()) {
                val other = remember(otherLanguage, otherFlags) { drawnText(otherLanguage, otherFlags) }
                BasicText(
                    remember(other, p.flagText) { annotatedLine(other.text, other.flags, p.flagText) },
                    style = Type.bodyM.copy(color = p.textSecondary, textAlign = align, textDirection = TextDirection.Content),
                )
            }
        }
        if (onReplay != null) {
            Box(Modifier.height(lineHeight), contentAlignment = Alignment.Center) {
                Box(
                    Modifier
                        // The 20 dp icon of Figma keeps its 20 dp slot in the layout; the touch target around it is
                        // 48 dp, centred on the icon, reaching past the slot without moving anything.
                        .layout { measurable, _ ->
                            val target = REPLAY_TARGET.roundToPx()
                            val slot = REPLAY_ICON.roundToPx()
                            val placeable = measurable.measure(Constraints.fixed(target, target))
                            layout(slot, slot) { placeable.place((slot - target) / 2, (slot - target) / 2) }
                        }
                        .clip(CircleShape)
                        .clickable(enabled = replayEnabled, role = Role.Button, onClick = onReplay)
                        .semantics { if (replayDescription != null) contentDescription = replayDescription },
                    contentAlignment = Alignment.Center,
                ) {
                    val tint = when {
                        !replayActive -> p.textSecondary
                        role == Who.me -> p.meText
                        else -> p.guestText
                    }
                    TercumanIcon("speaker", tint, Modifier.size(REPLAY_ICON).alpha(if (replayEnabled) 1f else DISABLED_ALPHA))
                }
            }
        }
    }
}
