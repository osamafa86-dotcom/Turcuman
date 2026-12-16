package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.TercumanIcon
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

/**
 * What the app is doing for this half (Figma `Status`, 9:72): an optional 16 dp [icon] and the caption's title in
 * Label/M, in the colour of [role] (`me/text`, `guest/text`; `text/secondary` when null, for captions that
 * belong to no one: paused, offline, ended). A caption with a body is the idle hint (iOS 03 Ready, node 10:63):
 * the role's marker, the title in Title/L and the body in Body/M, centred. Null draws nothing. With [onTap] the
 * caption is a button (the ended-connection caption starts a new session).
 */
@Composable
fun StatusCaption(
    caption: Caption?,
    role: Who?,
    modifier: Modifier = Modifier,
    icon: String? = null,
    onTap: (() -> Unit)? = null,
) {
    if (caption == null) return
    val p = LocalPalette.current
    val tap = if (onTap == null) Modifier else Modifier.clickable(role = Role.Button, onClick = onTap)
    if (caption.body != null) {
        Column(
            modifier.then(tap),
            verticalArrangement = Arrangement.spacedBy(Tokens.space[3]),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            if (role != null) Marker(role, markerColor(role, p), size = 16.dp)
            BasicText(caption.title, style = Type.titleL.copy(color = p.textPrimary, textAlign = TextAlign.Center))
            BasicText(
                caption.body!!,
                Modifier.padding(horizontal = Tokens.space[7]),
                style = Type.bodyM.copy(color = p.textSecondary, textAlign = TextAlign.Center),
            )
        }
    } else {
        val color = when (role) {
            Who.me -> p.meText
            Who.guest -> p.guestText
            null -> p.textSecondary
        }
        Row(modifier.then(tap), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) TercumanIcon(icon, color, Modifier.size(16.dp))
            BasicText(caption.title, style = Type.labelM.copy(color = color))
        }
    }
}
