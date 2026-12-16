package org.emdatra.tercuman.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Level
import org.emdatra.tercuman.core.Line
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.core.DisplayText
import org.emdatra.tercuman.core.displayText
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Palette
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

// Figma `Utterance` (6:142) and `Marker` (5:137).

/** Opacity of the marker of an Old line (measured on the Figma board: the faded diamond and circle). */
private const val OLD_MARKER_ALPHA = 0.45f

/**
 * [text] as a line draws it: [displayText] (each number written in groups wrapped in U+2066 … U+2069, the flags
 * moved with it), and inside each wrapped number the spaces made no-break, so that the number does not break
 * across lines. Same length as [displayText]'s text, so the flags still fit. For drawing only.
 */
internal fun drawnText(text: String, flags: List<Flag> = emptyList()): DisplayText {
    val display = displayText(text, flags)
    val out = StringBuilder(display.text)
    var inside = false
    for (i in out.indices) {
        when (out[i]) {
            '\u2066' -> inside = true
            '\u2069' -> inside = false
            ' ' -> if (inside) out.setCharAt(i, '\u00A0')
        }
    }
    return display.copy(text = out.toString())
}

/** The text direction of [lang]: Arabic right-to-left, the others left-to-right. */
internal fun directionOf(lang: Lang): LayoutDirection = if (lang == Lang.ar) LayoutDirection.Rtl else LayoutDirection.Ltr

/**
 * One line of a half: the marker of who spoke at its leading edge, then the text. Live is Display/Live in
 * `text/primary`; Recent and Old are Body/L in `text/secondary` and `text/tertiary`, and an Old line's marker
 * fades. The line lays itself out in the direction of [Line.lang], whatever its parent's direction.
 * A number written in groups is drawn as one left-to-right unit that does not break (see [drawnText]); the text of [line] is not
 * changed. A flagged range is underlined in `flag/text`. [onFlagTap] gets the `n` of a tapped flag; null makes the
 * flags plain text that cannot be tapped (the guest half).
 */
@Composable
fun UtteranceText(line: Line, onFlagTap: ((flag: Int) -> Unit)?, modifier: Modifier = Modifier) {
    val p = LocalPalette.current
    val dir = directionOf(line.lang)
    val (style, color) = when (line.level) {
        Level.live -> Type.displayLive to p.textPrimary
        Level.recent -> Type.bodyL to p.textSecondary
        Level.old -> Type.bodyL to p.textTertiary
    }
    // Drawn from the display text: numbers written in groups are wrapped, the flags move with them.
    val display = remember(line.text, line.flags) { drawnText(line.text, line.flags) }
    val text = remember(display, p.flagText) { annotatedLine(display.text, display.flags, p.flagText) }
    // The marker sits in the middle of the first line, which grows with the font scale.
    val lineHeight = with(LocalDensity.current) { style.lineHeight.toDp() }
    CompositionLocalProvider(LocalLayoutDirection provides dir) {
        Row(modifier, horizontalArrangement = Arrangement.spacedBy(Tokens.space[3])) {
            Box(Modifier.width(12.dp).height(lineHeight), contentAlignment = Alignment.Center) {
                Marker(line.role, markerColor(line.role, p), alpha = if (line.level == Level.old) OLD_MARKER_ALPHA else 1f)
            }
            var layout by remember { mutableStateOf<TextLayoutResult?>(null) }
            val currentFlags by rememberUpdatedState(display.flags)
            val currentOnFlagTap by rememberUpdatedState(onFlagTap)
            val tap = if (onFlagTap == null) Modifier else Modifier.pointerInput(Unit) {
                detectTapGestures { position ->
                    val l = layout ?: return@detectTapGestures
                    flagAt(l, currentFlags, position)?.let { currentOnFlagTap?.invoke(it.n) }
                }
            }
            BasicText(
                text = text,
                modifier = Modifier.weight(1f).then(tap),
                style = style.copy(
                    color = color,
                    textAlign = TextAlign.Start,
                    textDirection = if (dir == LayoutDirection.Rtl) TextDirection.Rtl else TextDirection.Ltr,
                ),
                onTextLayout = { layout = it },
            )
        }
    }
}

/**
 * [text] with each flagged range underlined in [flagColor]. A flag whose range is empty or lies outside the
 * text is ignored.
 */
internal fun annotatedLine(text: String, flags: List<Flag>, flagColor: Color): AnnotatedString = buildAnnotatedString {
    append(text)
    flags.filter { it.fitsIn(text) }.forEach {
        addStyle(SpanStyle(color = flagColor, textDecoration = TextDecoration.Underline), it.start, it.end)
    }
}

/**
 * The flag whose glyphs hold [position]. The offset under the finger comes from `getOffsetForPosition`; it is
 * the caret nearest to the finger, so the glyph on either side of it is checked against [position].
 */
internal fun flagAt(layout: TextLayoutResult, flags: List<Flag>, position: Offset): Flag? {
    val caret = layout.getOffsetForPosition(position)
    val glyph = listOf(caret, caret - 1).firstOrNull { it in 0 until layout.layoutInput.text.length && layout.getBoundingBox(it).contains(position) }
        ?: return null
    return flags.firstOrNull { glyph >= it.start && glyph < it.end }
}

private fun Flag.fitsIn(text: String) = start >= 0 && end <= text.length && start < end

internal fun markerColor(who: Who, p: Palette): Color = if (who == Who.me) p.meSolid else p.guestSolid

/**
 * Who spoke: a diamond for the owner, a circle for the guest, drawn in [color]. [size] is the box of the
 * Figma marker (12 in lines, 14 or 20 in the seam and the listen button, 16 over the idle hint).
 */
@Composable
fun Marker(who: Who, color: Color, modifier: Modifier = Modifier, size: Dp = 12.dp, alpha: Float = 1f) {
    Canvas(modifier.size(size)) { drawMarker(who, color, center, this.size.minDimension, alpha) }
}

/** The marker of [who] in a [box]-wide square centred on [center]; geometry as the Figma vectors. */
internal fun DrawScope.drawMarker(who: Who, color: Color, center: Offset, box: Float, alpha: Float = 1f) {
    val u = box / 12f
    if (who == Who.me) {
        val r = 4.8f * u
        val path = Path().apply {
            moveTo(center.x, center.y - r)
            lineTo(center.x + r, center.y)
            lineTo(center.x, center.y + r)
            lineTo(center.x - r, center.y)
            close()
        }
        drawPath(path, color, alpha)
        drawPath(path, color, alpha, style = Stroke(width = 1.4f * u, join = StrokeJoin.Round))
    } else {
        drawCircle(color, radius = 4.6f * u, center = center, alpha = alpha)
    }
}
