package org.emdatra.tercuman.ui.conversation

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Line
import org.emdatra.tercuman.core.Side
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.StatusCaption
import org.emdatra.tercuman.ui.components.UtteranceText
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Mode
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens

// Layout of a half as in Figma A1 (15:2), measured from the seam: the controls row 24 dp from the line between
// the halves and 40 dp high, the transcript 16 dp below it, 24 dp from the sides and 16 dp from the outer edge.

/** Height of the controls row (Figma `Chip/Language` and `Button/Icon`). */
private val CONTROLS_HEIGHT = 40.dp

/** Width of a line's marker column and the gap after it: a status row starts where the text starts. */
internal val TEXT_INSET = 12.dp + Tokens.space[3]

/**
 * One half of the conversation, drawn for its reader: the owner's (Ink, right-to-left) as it stands, the guest's
 * (Porcelain, left-to-right) turned 180°. Its top, as its reader sees it, is the seam: the [controls] row first,
 * then the transcript, whose newest line sits at the reader's edge, the far side from the seam, as in Figma A1
 * and iOS 03/05 (spec §5: lines are bottom-aligned towards the reader). Older lines scroll up towards the
 * controls row and fade into the surface under it. The [caption] stands over the newest line; with no line it
 * stands where the newest line would be, and the idle hint (a caption with a body) is centred in the half.
 * Once there are lines the idle hint is reduced to its title.
 *
 * The half draws no background: the conversation screen paints both surfaces under the seam, so that the seam
 * band can lie under the controls rows and still receive the taps that miss them.
 *
 * [title] names the half as a pane for a screen reader. Every line is read as its speaker and then its text.
 * With [onFlagTap] (the owner half) a tap on a flagged word calls it with the line's id and the flag's `n`, and
 * each flag is also offered to a screen reader as an action. [captionRole] colours the caption by speaker,
 * [captionIcon] goes before it, and [onCaptionTap] makes it a button. [footer] (the push-to-talk button) stands
 * under the transcript, 12 dp from it, at the reader's edge. [sheet] is drawn over everything below the controls
 * row, in this half's theme and direction and turned with it.
 */
@Composable
fun Half(
    side: Side,
    lines: List<Line>,
    caption: Caption?,
    controls: @Composable RowScope.() -> Unit,
    onFlagTap: ((id: String, flag: Int) -> Unit)?,
    modifier: Modifier = Modifier,
    title: String? = null,
    captionRole: Who? = null,
    captionIcon: String? = null,
    onCaptionTap: (() -> Unit)? = null,
    footer: (@Composable () -> Unit)? = null,
    sheet: @Composable () -> Unit = {},
) {
    val guest = side == Side.guest
    TercumanTheme(if (guest) Mode.Porcelain else Mode.Ink) {
        CompositionLocalProvider(LocalLayoutDirection provides if (guest) LayoutDirection.Ltr else LayoutDirection.Rtl) {
            Column(
                modifier
                    .then(if (guest) Modifier.graphicsLayer { rotationZ = 180f } else Modifier)
                    .semantics { if (title != null) paneTitle = title }
                    .fillMaxSize()
                    .padding(top = Tokens.space[6]),
            ) {
                Row(
                    // At least 40 dp: a larger font scale makes the language chip taller.
                    Modifier.fillMaxWidth().heightIn(min = CONTROLS_HEIGHT).padding(horizontal = Tokens.space[4]),
                    verticalAlignment = Alignment.CenterVertically,
                    content = controls,
                )
                Box(Modifier.weight(1f).fillMaxWidth()) {
                    Column(Modifier.fillMaxSize().padding(top = Tokens.space[4], bottom = Tokens.space[4])) {
                        Transcript(
                            side, lines, caption, onFlagTap, captionRole, captionIcon, onCaptionTap,
                            Modifier.weight(1f).fillMaxWidth().padding(horizontal = Tokens.space[6]),
                        )
                        if (footer != null) {
                            Spacer(Modifier.height(Tokens.space[3]))
                            footer()
                        }
                    }
                    // A sheet covers the transcript (and the footer) from 12 dp under the controls row to the half's
                    // outer edge, and rises from that edge, as in Figma A2 (15:171) and iOS 07 / 08; the controls
                    // row stays in view.
                    Box(Modifier.fillMaxSize().padding(top = Tokens.space[3])) { sheet() }
                }
            }
        }
    }
}

@Composable
private fun Transcript(
    side: Side,
    lines: List<Line>,
    caption: Caption?,
    onFlagTap: ((id: String, flag: Int) -> Unit)?,
    captionRole: Who?,
    captionIcon: String?,
    onCaptionTap: (() -> Unit)?,
    modifier: Modifier,
) {
    if (lines.isEmpty()) {
        Box(modifier) {
            if (caption?.body != null) {
                // The idle hint, with the marker of this half's reader (iOS 03).
                StatusCaption(caption, if (side == Side.owner) Who.me else Who.guest, Modifier.align(Alignment.Center), onTap = onCaptionTap)
            } else {
                StatusCaption(
                    caption, captionRole, Modifier.align(Alignment.BottomStart).padding(start = TEXT_INSET),
                    icon = captionIcon, onTap = onCaptionTap,
                )
            }
        }
        return
    }
    val newestFirst = lines.asReversed()
    val state = rememberLazyListState()
    // The list sticks to the newest line: each new line brings it back to the reader's edge.
    LaunchedEffect(lines.last().id) { state.scrollToItem(0) }
    val surface = LocalPalette.current.surfaceBase
    LazyColumn(
        modifier.drawWithContent {
            drawContent()
            // Older lines fade into the surface towards the controls row.
            val fade = Tokens.space[9].toPx()
            drawRect(
                Brush.verticalGradient(0f to surface, 1f to Color.Transparent, startY = 0f, endY = fade),
                topLeft = Offset.Zero,
                size = Size(size.width, fade),
            )
        },
        state = state,
        reverseLayout = true,
        // Bottom: with reverseLayout the lines gather at the reader's edge, not at the seam's side.
        verticalArrangement = Arrangement.spacedBy(Tokens.space[4], Alignment.Bottom),
    ) {
        items(newestFirst.size, key = { newestFirst[it].id }) { i ->
            val line = newestFirst[i]
            if (i == 0 && caption != null) {
                Column(verticalArrangement = Arrangement.spacedBy(Tokens.space[1])) {
                    StatusCaption(
                        // Over a conversation the idle hint is its title alone, like any other status.
                        if (caption.body != null) Caption(caption.title) else caption,
                        if (caption.body != null) null else captionRole,
                        Modifier.padding(start = TEXT_INSET),
                        icon = if (caption.body != null) null else captionIcon,
                        onTap = onCaptionTap,
                    )
                    LineText(line, onFlagTap)
                }
            } else {
                LineText(line, onFlagTap)
            }
        }
    }
}

/** One line, read by a screen reader as its speaker and then its text, with one action per flag on the owner half. */
@Composable
private fun LineText(line: Line, onFlagTap: ((id: String, flag: Int) -> Unit)?) {
    val strings = LocalStrings.current
    // The screen reader belongs to the owner: the speaker and the fix action are Arabic on both halves.
    val speaker = strings.get(if (line.role == Who.me) "a11y.speaker.me" else "a11y.speaker.guest", Lang.ar)
    val fix = strings.get("a11y.fix", Lang.ar)
    val flags = if (onFlagTap == null) emptyList() else line.flags.filter { it.start >= 0 && it.start < it.end && it.end <= line.text.length }
    UtteranceText(
        line,
        onFlagTap = onFlagTap?.let { tap -> { n: Int -> tap(line.id, n) } },
        modifier = Modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = speaker + "\n" + line.text
            if (flags.isNotEmpty() && onFlagTap != null) {
                customActions = flags.map { f ->
                    CustomAccessibilityAction(fix + " " + line.text.substring(f.start, f.end)) {
                        onFlagTap(line.id, f.n)
                        true
                    }
                }
            }
        },
    )
}
