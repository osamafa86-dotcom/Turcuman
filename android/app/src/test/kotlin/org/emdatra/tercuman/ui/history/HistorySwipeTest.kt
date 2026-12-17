package org.emdatra.tercuman.ui.history

import androidx.activity.ComponentActivity
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performTouchInput
import kotlin.math.abs
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.nav.AppHarness
import org.emdatra.tercuman.ui.nav.at
import org.emdatra.tercuman.ui.theme.Tokens
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

/**
 * A history row swiped part of the way (ruling A70): the row has moved to the right and the strip it uncovers at its
 * trailing edge (the left) shows the trash icon on `me/solid`. Read from the drawn pixels.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class HistorySwipeTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private val app = AppHarness(rule)
    private val p = Tokens.porcelain // the light system setting of the tests

    private fun near(a: Color, b: Color) = abs(a.red - b.red) < 0.03f && abs(a.green - b.green) < 0.03f && abs(a.blue - b.blue) < 0.03f

    @Test fun `a row swiped part of the way shows the trash icon in the strip it uncovers`() {
        app.history.seed(at(15, 9, 0), listOf(SavedExchange(Who.me, "السطر الأول", "Birinci")))
        app.launch()
        app.tapDescription("history.title")
        val row = rule.onNodeWithText("السطر الأول")
        val before = row.fetchSemanticsNode().boundsInRoot
        val dragDp = 80f // past the icon (24 + 22 dp from the left), short of the 96 dp that deletes on release

        row.performTouchInput {
            down(centerLeft + Offset(20f, 0f))
            repeat(8) { moveBy(Offset(dragDp * density / 8f, 0f)) }
        }
        rule.waitForIdle()
        val after = row.fetchSemanticsNode().boundsInRoot
        assertTrue(after.left > before.left + 40 * rule.density.density, "the row moved to the right: $before -> $after")

        val image = rule.onRoot().captureToImage().toPixelMap()
        val top = before.top.toInt()
        val bottom = before.bottom.toInt()
        val stripEnd = after.left.toInt() // the uncovered strip, from the screen's left edge to the moved row
        var red = 0
        var icon = 0
        for (x in 0 until stripEnd) for (y in top until bottom) {
            val c = image[x, y]
            if (near(c, p.meSolid)) red++
            if (near(c, p.textOnAccent)) icon++
        }
        assertTrue(red > 0, "the uncovered strip is me/solid")
        assertTrue(icon > 20, "the trash icon is drawn in the uncovered strip ($icon pixels)")

        // Let go short of the threshold: nothing is deleted.
        row.performTouchInput { up() }
        rule.waitForIdle()
        assertEquals(1, app.history.all().size)
    }
}
