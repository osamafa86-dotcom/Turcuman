package org.emdatra.tercuman.ui

import androidx.compose.runtime.ProvidableCompositionLocal
import androidx.compose.runtime.staticCompositionLocalOf
import org.emdatra.tercuman.core.Strings

/**
 * The interface copy (`design/strings.json`) for every composable that draws or speaks text. The app provides
 * `AppContainer.strings` at the root of its content; tests provide `Strings.load()`. There is no default.
 */
val LocalStrings: ProvidableCompositionLocal<Strings> = staticCompositionLocalOf { error("LocalStrings is not provided") }
