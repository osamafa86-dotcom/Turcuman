package org.emdatra.tercuman.ui.components

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Tokens

// The sheet of A2 Fix a word (node 15:237), with `Sheet/Handle` (9:137) and its scrim (15:236).

/** Elevation/Sheet in Figma: a #0B1423 shadow at 28 % (0x47), 40 blur, 12 up. #0B1423 is Ink `surface/base`. */
private val SheetShadow = Tokens.ink.surfaceBase.copy(alpha = 0x47 / 255f)

/**
 * A sheet drawn inside its parent (a half of the conversation), never in a window of its own, so it turns with
 * the half. While [visible] it fills the parent with an opaque `surface/sunken` scrim (a tap on it calls
 * [onDismiss], as does system back) and raises a `surface/raised` sheet from the bottom edge: 28 dp top
 * corners, the handle, then [content] 20 dp apart, 24 dp from the sides and 36 dp from the bottom. Content
 * taller than the room under the handle (large font scale, a short half, the keyboard's share) scrolls under the
 * handle, which stays; content that fits is laid out as if there were no scrolling (A57).
 */
@Composable
fun HalfSheet(visible: Boolean, onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    if (!visible) return
    BackHandler(onBack = onDismiss)
    val p = LocalPalette.current
    val shape = RoundedCornerShape(topStart = Tokens.radius.getValue("28"), topEnd = Tokens.radius.getValue("28"))
    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier
                .fillMaxSize()
                .background(p.surfaceSunken)
                .clickable(interactionSource = null, indication = null, onClick = onDismiss),
        )
        Column(
            Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .shadow(40.dp, shape, ambientColor = SheetShadow, spotColor = SheetShadow)
                .background(p.surfaceRaised, shape)
                // A tap on the sheet itself must not reach the scrim below it.
                .pointerInput(Unit) { detectTapGestures {} }
                .padding(start = Tokens.space[6], end = Tokens.space[6], top = Tokens.space[3]),
            verticalArrangement = Arrangement.spacedBy(Tokens.space[5]),
        ) {
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Box(Modifier.size(36.dp, 5.dp).background(p.textTertiary, RoundedCornerShape(3.dp)))
            }
            Column(
                Modifier
                    .fillMaxWidth()
                    // At most the room left under the handle; less when the content is shorter.
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState())
                    .padding(bottom = 36.dp),
                verticalArrangement = Arrangement.spacedBy(Tokens.space[5]),
                content = content,
            )
        }
    }
}
