package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.click
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import androidx.compose.ui.unit.width
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.Mode
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ComponentsBehaviourTest {
    @get:Rule val rule = createComposeRule()

    private val replay = Strings.load().get("a11y.replay", Lang.ar)

    private fun exchange(enabled: Boolean, onReplay: () -> Unit) = rule.setContent {
        TercumanTheme(Mode.Ink) {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                Column(Modifier.width(412.dp).padding(24.dp)) {
                    ExchangeBlock(
                        Who.guest, "نعم، ما زال للإيجار.", "Evet, hâlâ kiralık.", live = false,
                        onReplay = onReplay, replayEnabled = enabled, replayDescription = replay,
                    )
                }
            }
        }
    }

    @Test fun `the replay target is at least 48 dp and a tap beside the 20 dp icon replays`() {
        var replays = 0
        exchange(enabled = true) { replays++ }
        val node = rule.onNodeWithContentDescription(replay)
        val bounds = node.getUnclippedBoundsInRoot()
        assertTrue(bounds.width >= 48.dp && bounds.height >= 48.dp, "replay target is $bounds")

        // 3 dp below the top of the round target, on its centre line: inside the target, 11 dp above the 20 dp
        // icon centred in it.
        val inset = with(rule.density) { 3.dp.toPx() }
        node.performTouchInput { click(Offset(center.x, inset)) }
        rule.waitForIdle()
        assertEquals(1, replays)
    }

    @Test fun `a disabled replay does not replay`() {
        var replays = 0
        exchange(enabled = false) { replays++ }
        rule.onNodeWithContentDescription(replay).performTouchInput { click(center) }
        rule.waitForIdle()
        assertEquals(0, replays)
    }

    @Test fun `a talk hold lasts while the finger drifts off the button and ends once on lift`() {
        val holds = mutableListOf<Boolean>()
        rule.setContent {
            TercumanTheme(Mode.Ink) { TalkButton(Who.me, held = false, onHold = { holds += it }, contentDescription = "talk") }
        }
        val node = rule.onNode(SemanticsMatcher.expectValue(SemanticsProperties.ContentDescription, listOf("talk")))
        node.performTouchInput {
            down(center)
            moveTo(Offset(center.x + width * 3, center.y + height * 3))
        }
        rule.waitForIdle()
        assertEquals(listOf(true), holds)

        node.performTouchInput { up() }
        rule.waitForIdle()
        assertEquals(listOf(true, false), holds)
    }

    @Test fun `an exchange block draws its grouped numbers wrapped and unbroken`() {
        val own = "رقمي 0532 555 12 34"
        val other = "Numaram 0532 555 12 34."
        rule.setContent {
            TercumanTheme(Mode.Ink) {
                Column(Modifier.width(412.dp).padding(24.dp)) {
                    ExchangeBlock(Who.me, own, other, live = false, onReplay = null)
                }
            }
        }
        // Wrapped, with no-break spaces inside the number.
        rule.onNodeWithText("رقمي \u20660532\u00A0555\u00A012\u00A034\u2069").assertExists()
        rule.onNodeWithText("Numaram \u20660532\u00A0555\u00A012\u00A034\u2069.").assertExists()
        rule.onNodeWithText(own).assertDoesNotExist()
        rule.onNodeWithText(other).assertDoesNotExist()
    }
}
