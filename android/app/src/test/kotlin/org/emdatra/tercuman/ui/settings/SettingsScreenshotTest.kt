package org.emdatra.tercuman.ui.settings

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.shot
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.nav.S
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

// Goldens under app/src/test/snapshots/settings/, compared by eye with design/reference/ios/13.png: in the frame's
// mode (dark) and once in the other (no frame). The device is the shared one (412×915 dp, 2x).
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SettingsScreenshotTest {
    /** Frame 13's values: speaking on, calm voice, normal rate, automatic listening, saving on. */
    @Composable
    private fun Screen() = CompositionLocalProvider(LocalStrings provides S) {
        SettingsScreen(
            settings = Settings(),
            onBack = {}, onToggleSpeak = {}, onChoose = {}, onMode = {}, onToggleSave = {}, onDeleteAll = {},
        )
    }

    // Figma iOS 13 (dark system setting).
    @Config(qualifiers = "+night")
    @Test fun settings_ink() = shot("settings/settings") { Screen() }

    // No frame: frame 13's layout in the Porcelain tokens of a light system setting.
    @Test fun settings_porcelain() = shot("settings/settings_light") { Screen() }
}
