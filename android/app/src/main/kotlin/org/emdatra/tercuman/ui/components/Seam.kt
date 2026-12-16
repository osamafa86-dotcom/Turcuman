package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.Tokens

// Figma `Seam` (6:308) and `Button/Listen` (9:128).

/** Idle; Me and Guest while that person is heard, translated or voiced; Paused; Off (push-to-talk, or not online). */
enum class SeamState { Idle, Me, Guest, Paused, Off }

/** Opacity of the marker of the person who is not speaking, and of the bars while paused (Figma). */
private const val QUIET_MARKER_ALPHA = 0.35f
private const val PAUSED_BAR_ALPHA = 0.4f

// Bar heights of the speaking states, left group then right group, each left to right (Figma, dp). The handheld
// [Waveform] draws the same bars.
internal val LEFT_BARS = listOf(5, 8, 7, 11, 20, 6, 16, 12, 24, 15, 13, 9, 22, 18, 6, 9)
internal val RIGHT_BARS = listOf(16, 6, 20, 11, 7, 8, 5, 9, 6, 18, 22, 9, 13, 15, 24, 12)

/**
 * The 112 dp band between the two halves, and the main control: a tap anywhere on it calls [onTap] in every
 * state (pause, resume, or a new session after the connection ended — the caller decides). Without [onTap] it is
 * a picture (Welcome): it takes no taps and is no control for a screen reader. It draws no
 * background: the caller lays it over the line between the guest half (above) and the owner half (below).
 * The colours are fixed, as in Figma: bars in Porcelain; the button's upper half (the guest's side) Ink with the
 * guest's circle, its lower half (the owner's side) Porcelain with the owner's diamond.
 */
@Composable
fun Seam(state: SeamState, onTap: (() -> Unit)?, modifier: Modifier = Modifier, contentDescription: String? = null) {
    val bars = Tokens.porcelain
    Box(
        modifier
            .fillMaxWidth()
            .height(112.dp)
            .then(
                if (onTap == null) {
                    Modifier
                } else {
                    Modifier
                        .clickable(interactionSource = null, indication = null, role = Role.Button, onClick = onTap)
                        .semantics { if (contentDescription != null) this.contentDescription = contentDescription }
                },
            ),
        contentAlignment = Alignment.Center,
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val cy = size.height / 2
            val u = 1.dp.toPx()
            // The bars start and end 20 dp from the band's edges and stand 8 dp apart (Figma).
            val inset = Tokens.space[5].toPx()
            val step = Tokens.space[2].toPx()
            when (state) {
                SeamState.Off -> {
                    // One dotted line across the band, no button.
                    var x = inset
                    while (x + 3 * u <= size.width - inset) {
                        drawBar(bars.textTertiary, x, cy, 3 * u)
                        x += step
                    }
                }
                else -> {
                    val color = when (state) {
                        SeamState.Me -> bars.meSolid
                        SeamState.Guest -> bars.guestSolid
                        else -> bars.textTertiary
                    }
                    val speaking = state == SeamState.Me || state == SeamState.Guest
                    val alpha = if (state == SeamState.Paused) PAUSED_BAR_ALPHA else 1f
                    LEFT_BARS.forEachIndexed { i, h ->
                        drawBar(color, inset + step * i, cy, (if (speaking) h else 3) * u, alpha)
                    }
                    val rightStart = size.width - inset - 3 * u - step * (RIGHT_BARS.size - 1)
                    RIGHT_BARS.forEachIndexed { i, h ->
                        drawBar(color, rightStart + step * i, cy, (if (speaking) h else 3) * u, alpha)
                    }
                    if (state != SeamState.Paused) drawSplitButton(state, Offset(size.width / 2, cy))
                }
            }
        }
        if (state == SeamState.Paused) {
            Box(
                Modifier.size(80.dp).clip(CircleShape).background(bars.surfaceRaised).border(1.dp, bars.borderSubtle, CircleShape),
                contentAlignment = Alignment.Center,
            ) { TercumanIcon("mic", bars.textPrimary, Modifier.size(30.dp)) }
        }
    }
}

/** One 3 dp bar of [height], rounded, centred vertically on [cy], its leading edge at [x]. */
internal fun DrawScope.drawBar(color: Color, x: Float, cy: Float, height: Float, alpha: Float = 1f) {
    val w = 3.dp.toPx()
    drawRoundRect(color, Offset(x, cy - height / 2), Size(w, height), CornerRadius(w / 2), alpha = alpha)
}

/** The 80 dp seam button for Idle, Me and Guest: the guest's side above, the owner's below. */
private fun DrawScope.drawSplitButton(state: SeamState, center: Offset) {
    val u = 1.dp.toPx()
    val r = 40 * u
    val topLeft = Offset(center.x - r, center.y - r)
    val box = Size(2 * r, 2 * r)
    val guest = Tokens.ink
    val owner = Tokens.porcelain
    drawArc(guest.surfaceBase, 180f, 180f, useCenter = true, topLeft = topLeft, size = box)
    drawArc(owner.surfaceBase, 0f, 180f, useCenter = true, topLeft = topLeft, size = box)
    val guestAt = Offset(center.x, center.y - 19 * u)
    val ownerAt = Offset(center.x, center.y + 19 * u)
    when (state) {
        SeamState.Me -> {
            drawMarker(Who.guest, guest.guestSolid, guestAt, 14 * u, QUIET_MARKER_ALPHA)
            drawCircle(owner.meSoft, 17 * u, ownerAt)
            drawMarker(Who.me, owner.meSolid, ownerAt, 20 * u)
        }
        SeamState.Guest -> {
            drawCircle(guest.guestSoft, 17 * u, guestAt)
            drawMarker(Who.guest, guest.guestSolid, guestAt, 20 * u)
            drawMarker(Who.me, owner.meSolid, ownerAt, 14 * u, QUIET_MARKER_ALPHA)
        }
        else -> {
            drawMarker(Who.guest, guest.guestSolid, guestAt, 14 * u)
            drawMarker(Who.me, owner.meSolid, ownerAt, 14 * u)
        }
    }
}

/**
 * The 72 dp control of handheld mode: pauses and resumes, like the seam. The two markers sit side by side as
 * in the wordmark (guest left, owner right); the speaker's grows and the other fades. Paused shows the
 * microphone. Off (not in Figma) shows both markers faded. Colours follow the surrounding palette.
 */
@Composable
fun ListenButton(state: SeamState, onTap: () -> Unit, contentDescription: String? = null, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    val paused = state == SeamState.Paused
    Box(
        modifier
            .size(72.dp)
            .clip(CircleShape)
            .background(if (paused) p.surfaceRaised else p.surfaceInverse)
            .then(if (paused) Modifier.border(1.dp, p.borderSubtle, CircleShape) else Modifier)
            .clickable(role = Role.Button, onClick = onTap)
            .semantics { if (contentDescription != null) this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        if (paused) {
            TercumanIcon("mic", p.textPrimary, Modifier.size(28.dp))
        } else {
            Canvas(Modifier.fillMaxSize()) {
                val u = 1.dp.toPx()
                val cy = size.height / 2
                fun box(who: Who) = (if ((who == Who.me && state == SeamState.Me) || (who == Who.guest && state == SeamState.Guest)) 20 else 14) * u
                fun alpha(who: Who) = when (state) {
                    SeamState.Off -> QUIET_MARKER_ALPHA
                    SeamState.Me -> if (who == Who.me) 1f else QUIET_MARKER_ALPHA
                    SeamState.Guest -> if (who == Who.guest) 1f else QUIET_MARKER_ALPHA
                    else -> 1f
                }
                drawMarker(Who.guest, p.guestSolid, Offset(25 * u, cy), box(Who.guest), alpha(Who.guest))
                drawMarker(Who.me, p.meSolid, Offset(47 * u, cy), box(Who.me), alpha(Who.me))
            }
        }
    }
}
