package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

// Figma `Button` (6:48), `Button/Icon` (6:38), `Button/Talk` (9:103), `Toggle` (6:51 / 6:54).

/** Opacity of a control that cannot be used now (not drawn in Figma). */
internal const val DISABLED_ALPHA = 0.35f

/** The one main action of a screen: `surface/inverse`, label `text/on-inverse`. */
@Composable
fun PrimaryButton(label: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val p = LocalPalette.current
    TextButton(label, p.textOnInverse, onClick, modifier.background(p.surfaceInverse, ButtonShape), enabled)
}

/** Beside the primary action: a 1.5 dp `border/strong` outline, label `text/primary`. */
@Composable
fun SecondaryButton(label: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val p = LocalPalette.current
    TextButton(label, p.textPrimary, onClick, modifier.border(1.5.dp, p.borderStrong, ButtonShape), enabled)
}

/** For dismissals: no fill, label `text/secondary`. */
@Composable
fun QuietButton(label: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    TextButton(label, LocalPalette.current.textSecondary, onClick, modifier, enabled)
}

private val ButtonShape = RoundedCornerShape(Tokens.radius.getValue("16"))

@Composable
private fun TextButton(label: String, color: Color, onClick: () -> Unit, modifier: Modifier, enabled: Boolean) {
    Box(
        modifier
            .clip(ButtonShape)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .alpha(if (enabled) 1f else DISABLED_ALPHA)
            .height(52.dp)
            .padding(horizontal = Tokens.space[6]),
        contentAlignment = Alignment.Center,
    ) {
        BasicText(label, style = Type.labelL.copy(color = color), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * A 40 dp round control holding one 22 dp design [icon] in `text/primary`. Tonal adds the `surface/raised` fill
 * and a `border/subtle` outline. [contentDescription] is what a screen reader says.
 */
@Composable
fun IconButton(
    icon: String,
    tonal: Boolean,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val p = LocalPalette.current
    Box(
        modifier
            .size(40.dp)
            .clip(CircleShape)
            .then(if (tonal) Modifier.background(p.surfaceRaised).border(1.dp, p.borderSubtle, CircleShape) else Modifier)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .semantics { this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        TercumanIcon(icon, p.textPrimary, Modifier.size(22.dp).alpha(if (enabled) 1f else DISABLED_ALPHA))
    }
}

/**
 * Push-to-talk for [role]: an 84 dp disc with the microphone, outlined in the role's colour at rest; filled,
 * inside a 112 dp halo of the role's soft colour, while [held]. [onHold] gets `true` when a finger goes down
 * and `false` once, when that finger lifts — wherever it has moved — or the gesture is cancelled, or the button
 * leaves the screen mid-press.
 */
@Composable
fun TalkButton(role: Who, held: Boolean, onHold: (Boolean) -> Unit, contentDescription: String? = null) {
    val p = LocalPalette.current
    val solid = if (role == Who.me) p.meSolid else p.guestSolid
    val soft = if (role == Who.me) p.meSoft else p.guestSoft
    val text = if (role == Who.me) p.meText else p.guestText
    val currentOnHold by rememberUpdatedState(onHold)
    Box(
        Modifier
            .size(112.dp)
            .pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    currentOnHold(true)
                    try {
                        // The hold lasts until this finger lifts, wherever it drifts meanwhile: releasing ends the
                        // sentence. A system cancel also arrives as the pointer going up.
                        do {
                            val event = awaitPointerEvent()
                            val finger = event.changes.firstOrNull { it.id == down.id }
                            finger?.consume()
                        } while (finger?.pressed == true)
                    } finally {
                        // Exactly once per press: on lift, on cancel, and when the button leaves mid-press.
                        currentOnHold(false)
                    }
                }
            }
            .semantics {
                this.role = Role.Button
                if (contentDescription != null) this.contentDescription = contentDescription
            },
        contentAlignment = Alignment.Center,
    ) {
        if (held) Box(Modifier.size(112.dp).background(soft, CircleShape))
        Box(
            Modifier
                .size(84.dp)
                .then(
                    if (held) Modifier.background(solid, CircleShape)
                    else Modifier.background(p.surfaceRaised, CircleShape).border(1.5.dp, solid, CircleShape),
                ),
            contentAlignment = Alignment.Center,
        ) {
            TercumanIcon("mic", if (held) p.textOnAccent else text, Modifier.size(30.dp))
        }
    }
}

/**
 * The 52×32 switch of a setting row. On: `surface/inverse` track, knob at the trailing edge (the left in
 * right-to-left, as drawn in Figma). Off: `border/subtle` track, `surface/raised` knob at the leading edge.
 */
@Composable
internal fun Toggle(checked: Boolean, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    Box(
        modifier.size(52.dp, 32.dp).background(if (checked) p.surfaceInverse else p.borderSubtle, CircleShape).padding(3.dp),
        contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
    ) {
        Box(Modifier.size(26.dp).background(if (checked) p.textOnInverse else p.surfaceRaised, CircleShape))
    }
}
