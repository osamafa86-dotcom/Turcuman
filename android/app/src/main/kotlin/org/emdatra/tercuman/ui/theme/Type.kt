package org.emdatra.tercuman.ui.theme

import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.sp
import org.emdatra.tercuman.R

// The type scale of design/tokens.json (spec §6). ThemeParityTest holds it equal to the file.

private fun readexPro(weight: Int) = Font(
    R.font.readex_pro,
    weight = FontWeight(weight),
    // The file is variable (axes wght and HEXP); HEXP stays at its default.
    variationSettings = FontVariation.Settings(FontVariation.weight(weight)),
)

/** Readex Pro, one variable file, at the three weights the type scale uses. */
val ReadexPro: FontFamily = FontFamily(readexPro(400), readexPro(500), readexPro(600))

private fun style(weight: Int, size: Int, line: Int) = TextStyle(
    fontFamily = ReadexPro,
    fontWeight = FontWeight(weight),
    fontSize = size.sp,
    lineHeight = line.sp,
    // As in Figma: the glyphs sit in the middle of the line box, and the first and last lines keep their
    // full line height.
    lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None),
)

object Type {
    val displayHero = style(600, 40, 54)
    val displayLive = style(500, 28, 44)
    val titleL = style(600, 24, 36)
    val titleM = style(600, 20, 32)
    val bodyL = style(400, 18, 30)
    val bodyM = style(400, 16, 26)
    val bodyMStrong = style(500, 16, 26)
    val labelL = style(500, 15, 22)
    val labelM = style(500, 13, 18)
    val caption = style(400, 12, 18)

    /** The styles by their name in design/tokens.json. */
    val byToken: Map<String, TextStyle> = mapOf(
        "Display/Hero" to displayHero,
        "Display/Live" to displayLive,
        "Title/L" to titleL,
        "Title/M" to titleM,
        "Body/L" to bodyL,
        "Body/M" to bodyM,
        "Body/M Strong" to bodyMStrong,
        "Label/L" to labelL,
        "Label/M" to labelM,
        "Caption" to caption,
    )
}
