package org.emdatra.tercuman.ui.history

import androidx.activity.ComponentActivity
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.performClick
import kotlin.math.abs
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.emdatra.tercuman.audio.PlaybackEvent
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.conversation.READY
import org.emdatra.tercuman.ui.conversation.audioStart
import org.emdatra.tercuman.ui.nav.AppHarness
import org.emdatra.tercuman.ui.nav.RENT_LINES
import org.emdatra.tercuman.ui.nav.Routes
import org.emdatra.tercuman.ui.nav.at
import org.emdatra.tercuman.ui.theme.Tokens
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

/**
 * A line's replay button takes its speaker's colour while its replay is asked for or playing, so the tap is seen at
 * once (iOS ruling I38). Read from the drawn pixels: the colour is the state's only sign, as on the iPhone.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SavedReplayActiveTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private val app = AppHarness(rule)
    private val p = Tokens.porcelain // the light system setting of the tests

    /** Whether the replay button of line [index] draws any pixel in [color]. */
    private fun draws(index: Int, color: Color): Boolean {
        val pixels = app.replayButton(index).captureToImage().toPixelMap()
        for (x in 0 until pixels.width) for (y in 0 until pixels.height) {
            val c = pixels[x, y]
            if (abs(c.red - color.red) < 0.03f && abs(c.green - color.green) < 0.03f && abs(c.blue - color.blue) < 0.03f) return true
        }
        return false
    }

    private fun active(index: Int): Boolean {
        val colour = if (RENT_LINES[index].who == Who.me) p.meText else p.guestText
        return draws(index, colour)
    }

    @Test fun `a line's replay is active at once when tapped, while it plays, and no longer once its playback ended`() {
        app.history.seed(at(15, 14, 20), RENT_LINES)
        app.launch()
        app.tapDescription("history.title")
        app.clickText(RENT_LINES[0].source)
        assertEquals(Routes.SAVED, app.route())
        assertFalse(active(0))
        assertFalse(active(1))
        assertTrue(draws(1, p.textSecondary), "at rest the speaker is text/secondary")

        // Waiting: the session is not even online yet.
        app.replayButton(1).performClick()
        rule.waitForIdle()
        assertEquals(1, app.controllers.single().ui.value.waiting)
        assertTrue(active(1), "active at once")
        assertFalse(active(0))

        val connection = app.replayConnections.single()
        app.serve(connection, READY)
        app.serve(connection, audioStart("r1"))
        rule.runOnIdle { app.player.report(PlaybackEvent.Started("r1")) }
        rule.waitForIdle()
        assertEquals(1, app.controllers.single().ui.value.playing)
        assertTrue(active(1), "active while it plays")
        assertFalse(active(0))

        rule.runOnIdle { app.player.report(PlaybackEvent.Ended("r1")) }
        rule.waitForIdle()
        assertEquals(null, app.controllers.single().ui.value.playing)
        assertFalse(active(1), "no longer active once its playback ended")
        assertFalse(active(0))
    }
}
