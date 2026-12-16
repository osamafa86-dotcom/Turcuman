package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.layout.width
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.click
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Level
import org.emdatra.tercuman.core.Line
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.theme.Mode
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class UtteranceTextTest {
    @get:Rule val rule = createComposeRule()

    private val arabic = "ممكن أشوفه اليوم بعد القصر؟"
    private val line = Line(
        id = "u1", role = Who.me, lang = Lang.ar, text = arabic,
        flags = listOf(Flag(n = 1, start = 21, end = 26)), level = Level.live, failed = false,
    )

    @Test fun `tapping the flagged word calls onFlagTap with its n, tapping elsewhere does not`() {
        val tapped = mutableListOf<Int>()
        rule.setContent {
            TercumanTheme(Mode.Ink) {
                UtteranceText(line, onFlagTap = { tapped += it }, modifier = Modifier.width(360.dp))
            }
        }
        val node = rule.onNodeWithText(arabic)
        val layouts = mutableListOf<TextLayoutResult>()
        node.fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action!!.invoke(layouts)
        val layout = layouts.single()

        // "بعد" (17..20) is not flagged.
        node.performTouchInput { click(layout.getBoundingBox(18).center) }
        rule.waitForIdle()
        assertEquals(emptyList(), tapped)

        // The middle of "القصر" (21..26).
        node.performTouchInput { click(layout.getBoundingBox(23).center) }
        rule.waitForIdle()
        assertEquals(listOf(1), tapped)
    }

    @Test fun `the flagged range is underlined and uses flag text colour`() {
        val flagColor = Tokens.ink.flagText
        val text = annotatedLine(arabic, line.flags, flagColor)
        assertEquals(arabic, text.text)
        val flagged = text.spanStyles.filter { it.item.textDecoration == TextDecoration.Underline }
        assertEquals(1, flagged.size)
        assertEquals(21, flagged[0].start)
        assertEquals(26, flagged[0].end)
        assertEquals(flagColor, flagged[0].item.color)
        // nothing else is styled
        assertEquals(1, text.spanStyles.size)
    }

    @Test fun `flag offsets outside the text are ignored, not a crash`() {
        val bad = listOf(Flag(0, 90, 99), Flag(2, 5, 3), Flag(3, -1, 4), Flag(4, 20, 99))
        val text = annotatedLine(arabic, bad, Tokens.ink.flagText)
        assertEquals(arabic, text.text)
        assertTrue(text.spanStyles.isEmpty())

        // and the composable draws such a line
        rule.setContent {
            TercumanTheme(Mode.Ink) { UtteranceText(line.copy(flags = bad), onFlagTap = {}) }
        }
        rule.onNodeWithText(arabic).fetchSemanticsNode()
    }

    // A number written in groups is drawn wrapped (U+2066 … U+2069); the flag must follow its word.
    private val numberText = "رقمي 0532 555 12 34 صحيح"
    private val flaggedWord = "صحيح"
    private val numberLine = line.copy(
        text = numberText,
        flags = listOf(Flag(n = 7, start = numberText.indexOf(flaggedWord), end = numberText.length)),
    )
    // Wrapped, and with no-break spaces inside the number so that it stays on one line.
    private val drawn = "رقمي \u20660532\u00A0555\u00A012\u00A034\u2069 صحيح"

    @Test fun `a line with a grouped number underlines exactly the flagged word`() {
        rule.setContent { TercumanTheme(Mode.Ink) { UtteranceText(numberLine, onFlagTap = {}, modifier = Modifier.width(360.dp)) } }
        val node = rule.onNode(hasText(flaggedWord, substring = true))
        val text = node.fetchSemanticsNode().config[SemanticsProperties.Text].single()
        assertEquals(drawn, text.text)
        val underlined = text.spanStyles.filter { it.item.textDecoration == TextDecoration.Underline }
        assertEquals(1, underlined.size)
        assertEquals(flaggedWord, text.text.substring(underlined[0].start, underlined[0].end))
    }

    @Test fun `tapping the flagged word of a line with a grouped number reports the flag n`() {
        val tapped = mutableListOf<Int>()
        rule.setContent {
            TercumanTheme(Mode.Ink) { UtteranceText(numberLine, onFlagTap = { tapped += it }, modifier = Modifier.width(360.dp)) }
        }
        val node = rule.onNode(hasText(flaggedWord, substring = true))
        val layouts = mutableListOf<TextLayoutResult>()
        node.fetchSemanticsNode().config[SemanticsActions.GetTextLayoutResult].action!!.invoke(layouts)
        val layout = layouts.single()

        // The number is not flagged.
        node.performTouchInput { click(layout.getBoundingBox(drawn.indexOf("555")).center) }
        rule.waitForIdle()
        assertEquals(emptyList(), tapped)

        node.performTouchInput { click(layout.getBoundingBox(drawn.indexOf(flaggedWord) + 2).center) }
        rule.waitForIdle()
        assertEquals(listOf(7), tapped)
    }
}
