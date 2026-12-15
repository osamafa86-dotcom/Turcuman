package org.emdatra.tercuman.ui.theme

import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ProvidableCompositionLocal
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

// Values from design/tokens.json (spec §6). ThemeParityTest holds them equal to the file.

/** Porcelain is the light mode, Ink the dark one. */
enum class Mode { Porcelain, Ink }

/** One colour per colour token of design/tokens.json; `surface/base` is [surfaceBase], and so on. */
@Immutable
class Palette(
    val surfaceBase: Color,
    val surfaceRaised: Color,
    val surfaceSunken: Color,
    val surfaceInverse: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textTertiary: Color,
    val textOnInverse: Color,
    val textOnAccent: Color,
    val borderSubtle: Color,
    val borderStrong: Color,
    val meSolid: Color,
    val meText: Color,
    val meSoft: Color,
    val guestSolid: Color,
    val guestText: Color,
    val guestSoft: Color,
    val flagSolid: Color,
    val flagText: Color,
    val flagSoft: Color,
) {
    private val byToken: Map<String, Color> = mapOf(
        "surface/base" to surfaceBase,
        "surface/raised" to surfaceRaised,
        "surface/sunken" to surfaceSunken,
        "surface/inverse" to surfaceInverse,
        "text/primary" to textPrimary,
        "text/secondary" to textSecondary,
        "text/tertiary" to textTertiary,
        "text/on-inverse" to textOnInverse,
        "text/on-accent" to textOnAccent,
        "border/subtle" to borderSubtle,
        "border/strong" to borderStrong,
        "me/solid" to meSolid,
        "me/text" to meText,
        "me/soft" to meSoft,
        "guest/solid" to guestSolid,
        "guest/text" to guestText,
        "guest/soft" to guestSoft,
        "flag/solid" to flagSolid,
        "flag/text" to flagText,
        "flag/soft" to flagSoft,
    )

    /** The colour of the token named as in design/tokens.json, as `#RRGGBB`. Unknown names throw. */
    fun hex(token: String): String {
        val color = requireNotNull(byToken[token]) { "no colour for token $token" }
        return "#%06X".format(color.toArgb() and 0xFFFFFF)
    }

    companion object {
        /** The token names a palette covers, as in design/tokens.json. */
        val tokenNames: Set<String> get() = Tokens.porcelain.byToken.keys
    }
}

object Tokens {
    val porcelain = Palette(
        surfaceBase = Color(0xFFF4F1E9),
        surfaceRaised = Color(0xFFFFFFFF),
        surfaceSunken = Color(0xFFE9E4D8),
        surfaceInverse = Color(0xFF0B1423),
        textPrimary = Color(0xFF0B1423),
        textSecondary = Color(0xFF4B576E),
        textTertiary = Color(0xFF7E8798),
        textOnInverse = Color(0xFFF4F1E9),
        textOnAccent = Color(0xFFFFFFFF),
        borderSubtle = Color(0xFFDCD6C8),
        borderStrong = Color(0xFF0B1423),
        meSolid = Color(0xFFE4472B),
        meText = Color(0xFFC2371E),
        meSoft = Color(0xFFFADFD8),
        guestSolid = Color(0xFF0FA596),
        guestText = Color(0xFF0A7A70),
        guestSoft = Color(0xFFD5EEEA),
        flagSolid = Color(0xFFD8901F),
        flagText = Color(0xFF8F5C07),
        flagSoft = Color(0xFFF8E9CC),
    )

    val ink = Palette(
        surfaceBase = Color(0xFF0B1423),
        surfaceRaised = Color(0xFF142038),
        surfaceSunken = Color(0xFF070D18),
        surfaceInverse = Color(0xFFF4F1E9),
        textPrimary = Color(0xFFF4F1E9),
        textSecondary = Color(0xFFA5AFC2),
        textTertiary = Color(0xFF647089),
        textOnInverse = Color(0xFF0B1423),
        textOnAccent = Color(0xFF0B1423),
        borderSubtle = Color(0xFF1E2B45),
        borderStrong = Color(0xFFF4F1E9),
        meSolid = Color(0xFFFF6A4D),
        meText = Color(0xFFFF8A72),
        meSoft = Color(0xFF3B1C19),
        guestSolid = Color(0xFF2FD0BD),
        guestText = Color(0xFF5CDCCB),
        guestSoft = Color(0xFF0E2E33),
        flagSolid = Color(0xFFF2B54E),
        flagText = Color(0xFFF5C674),
        flagSoft = Color(0xFF3A2B0D),
    )

    /** The spacing scale, smallest first: `space[4]` is 16 dp. */
    val space: List<Dp> = listOf(2, 4, 8, 12, 16, 20, 24, 32, 40, 48).map { it.dp }

    /** Corner radii by token name: "8", "12", "16", "20", "28", "full". */
    val radius: Map<String, Dp> = mapOf(
        "8" to 8.dp,
        "12" to 12.dp,
        "16" to 16.dp,
        "20" to 20.dp,
        "28" to 28.dp,
        "full" to 999.dp,
    )

    fun palette(mode: Mode): Palette = when (mode) {
        Mode.Porcelain -> porcelain
        Mode.Ink -> ink
    }
}

/** The palette of the nearest [TercumanTheme]. */
val LocalPalette: ProvidableCompositionLocal<Palette> = staticCompositionLocalOf { Tokens.porcelain }
