package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

// Figma `Chip/Language` (6:25) and `Chip/Choice` (9:135).

/**
 * The language of a half, which opens the language list: [label] in Label/L and a 16 dp chevron at its
 * trailing edge, on `surface/raised` with a `border/subtle` outline, 40 dp high.
 */
@Composable
fun LanguageChip(label: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    Row(
        modifier
            .clip(CircleShape)
            .background(p.surfaceRaised)
            .border(1.dp, p.borderSubtle, CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            // As in Figma the outline adds to the size: 1 + 8 + 22 + 8 + 1 = 40 dp.
            .padding(1.dp)
            .padding(horizontal = Tokens.space[3], vertical = Tokens.space[2]),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        BasicText(label, style = Type.labelL.copy(color = p.textPrimary), maxLines = 1)
        TercumanIcon("chevron-down", p.textSecondary, Modifier.size(16.dp))
    }
}

/**
 * One of a few alternatives (other words the app may have heard): Body/M Strong; `surface/raised` with a
 * `border/subtle` outline, or `surface/inverse` when [selected].
 */
@Composable
fun ChoiceChip(label: String, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    Box(
        modifier
            .clip(CircleShape)
            .then(
                if (selected) Modifier.background(p.surfaceInverse)
                // As in Figma the outline adds to the size (44 dp, 42 when selected).
                else Modifier.background(p.surfaceRaised).border(1.dp, p.borderSubtle, CircleShape).padding(1.dp),
            )
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { this.selected = selected }
            .padding(horizontal = Tokens.space[4], vertical = Tokens.space[2]),
    ) {
        BasicText(label, style = Type.bodyMStrong.copy(color = if (selected) p.textOnInverse else p.textPrimary), maxLines = 1)
    }
}
