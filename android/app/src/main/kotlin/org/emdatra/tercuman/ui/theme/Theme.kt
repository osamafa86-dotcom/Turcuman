package org.emdatra.tercuman.ui.theme

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalView
import androidx.core.view.WindowCompat

/**
 * Gives [content] the palette of [mode] through [LocalPalette]. Inside the conversation each half sets its
 * own mode (owner Ink, guest Porcelain); elsewhere the caller picks it from the system setting ([systemMode]).
 */
@Composable
fun TercumanTheme(mode: Mode, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalPalette provides Tokens.palette(mode), content = content)
}

/**
 * The mode of a screen outside the conversation (spec §6): Ink while the system is set to dark, else Porcelain
 * (ruling A60). Welcome and the conversation have fixed colours and do not use it.
 */
@Composable
fun systemMode(): Mode = if (isSystemInDarkTheme()) Mode.Ink else Mode.Porcelain

/**
 * Makes the system bar icons readable on what is drawn under them (ruling A62): dark icons over Porcelain, light
 * icons over Ink, for the status bar ([statusBarOver]) and the navigation bar ([navigationBarOver]) each. Every
 * screen calls it with its own colours; the last screen shown sets them. Without an activity (a preview) it does
 * nothing.
 */
@Composable
fun SystemBarIcons(statusBarOver: Mode, navigationBarOver: Mode) {
    val activity = LocalActivity.current ?: return
    val view = LocalView.current
    DisposableEffect(activity, view, statusBarOver, navigationBarOver) {
        WindowCompat.getInsetsController(activity.window, view).apply {
            isAppearanceLightStatusBars = statusBarOver == Mode.Porcelain
            isAppearanceLightNavigationBars = navigationBarOver == Mode.Porcelain
        }
        onDispose { }
    }
}
