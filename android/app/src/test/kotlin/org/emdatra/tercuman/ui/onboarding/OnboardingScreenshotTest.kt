package org.emdatra.tercuman.ui.onboarding

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.shot
import org.emdatra.tercuman.ui.LocalStrings
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

// Goldens under app/src/test/snapshots/onboarding/, compared by eye with design/reference/ios/01.png and 02.png
// and Figma 14:870 and 14:942. The device is the shared one (412×915 dp, 2x); Robolectric gives no system bars.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class OnboardingScreenshotTest {
    private val strings = Strings.load()

    @Composable
    private fun WithStrings(content: @Composable () -> Unit) {
        CompositionLocalProvider(LocalStrings provides strings, content = content)
    }

    // Figma iOS 01 (14:870), whatever the system setting (ruling A59).
    @Test fun welcome() = shot("onboarding/welcome") {
        WithStrings { WelcomeScreen(onStart = {}) }
    }

    // Figma iOS 02 (14:942): route `mic`, light system setting (ruling A60, A61).
    @Test fun microphone() = shot("onboarding/microphone") {
        WithStrings { MicPermissionScreen(openSettings = false, onAllow = {}, onLater = {}) }
    }

    // No frame: the layout of 02 in the conversation's place, with the history and settings controls and without
    // "not now", in the Ink tokens of a dark system setting.
    @Config(qualifiers = "+night")
    @Test fun microphone_in_place_dark() = shot("onboarding/microphone_in_place_dark") {
        WithStrings {
            MicPermissionScreen(openSettings = false, onAllow = {}, onLater = null, onOpenHistory = {}, onOpenSettings = {})
        }
    }
}
