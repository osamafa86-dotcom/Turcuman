package org.emdatra.tercuman.ui.theme

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider

/**
 * Gives [content] the palette of [mode] through [LocalPalette]. Inside the conversation each half sets its
 * own mode (owner Ink, guest Porcelain); elsewhere the caller picks it from the system setting.
 */
@Composable
fun TercumanTheme(mode: Mode, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalPalette provides Tokens.palette(mode), content = content)
}
