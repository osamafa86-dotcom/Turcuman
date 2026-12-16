package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Tokens

// Figma `Waveform` (instance 13:908 in 10 Handheld, 402×112): the bars of the `Seam` (6:308) without its button,
// in the speaker's colour.

/**
 * The bars behind the handheld listen button, across the full width and 112 dp high. While [speaker] is heard or
 * spoken they stand at the heights of the seam's speaking states in that person's `solid` colour (Figma draws the
 * guest's); otherwise they rest flat (3 dp) in `text/tertiary`, as the seam's Idle state. Colours follow the
 * surrounding palette. It draws nothing for a screen reader.
 */
@Composable
fun Waveform(speaker: Who?, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    val color = when (speaker) {
        Who.me -> p.meSolid
        Who.guest -> p.guestSolid
        null -> p.textTertiary
    }
    Canvas(modifier.fillMaxWidth().height(112.dp)) {
        val u = 1.dp.toPx()
        val cy = size.height / 2
        // As the seam: 20 dp from the edges, 8 dp apart.
        val inset = Tokens.space[5].toPx()
        val step = Tokens.space[2].toPx()
        LEFT_BARS.forEachIndexed { i, h -> drawBar(color, inset + step * i, cy, (if (speaker != null) h else 3) * u) }
        val rightStart = size.width - inset - 3 * u - step * (RIGHT_BARS.size - 1)
        RIGHT_BARS.forEachIndexed { i, h -> drawBar(color, rightStart + step * i, cy, (if (speaker != null) h else 3) * u) }
    }
}
