package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.clickable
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.Type

// Figma `Exchange` (11:146).

/**
 * One sentence in both languages, for handheld mode and saved conversations: the marker of [role] at the
 * leading edge, the reader's [text] as the headline (Display/Live when [live], else Body/L), [otherLanguage]
 * under it in Body/M `text/secondary`, both aligned to the leading edge of the layout. With [onReplay] a 20 dp
 * speaker at the trailing edge replays the translation ([replayDescription] is what a screen reader says);
 * [replayEnabled] false shows it dimmed and inert (paused, offline, text too long).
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
    replayDescription: String? = null,
) {
    val p = LocalPalette.current
    val headline = if (live) Type.displayLive else Type.bodyL
    val lineHeight = with(LocalDensity.current) { headline.lineHeight.toDp() }
    // Each line takes its direction from its own text (a Turkish line keeps its "?" at the end), and both line up
    // with the leading edge of the layout, as in Figma.
    val align = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextAlign.Right else TextAlign.Left
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.width(12.dp).height(lineHeight), contentAlignment = Alignment.Center) {
            Marker(role, markerColor(role, p))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            BasicText(text, style = headline.copy(color = p.textPrimary, textAlign = align, textDirection = TextDirection.Content))
            BasicText(otherLanguage, style = Type.bodyM.copy(color = p.textSecondary, textAlign = align, textDirection = TextDirection.Content))
        }
        if (onReplay != null) {
            Box(Modifier.height(lineHeight), contentAlignment = Alignment.Center) {
                Box(
                    Modifier
                        .size(20.dp)
                        .clip(CircleShape)
                        .clickable(enabled = replayEnabled, role = Role.Button, onClick = onReplay)
                        .semantics { if (replayDescription != null) contentDescription = replayDescription },
                ) {
                    TercumanIcon("speaker", p.textSecondary, Modifier.size(20.dp).alpha(if (replayEnabled) 1f else DISABLED_ALPHA))
                }
            }
        }
    }
}
