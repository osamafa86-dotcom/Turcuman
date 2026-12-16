package org.emdatra.tercuman.ui.onboarding

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.testTag
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.text.BasicText
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.VectorGroup
import androidx.compose.ui.graphics.vector.VectorPath
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.R
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.PrimaryButton
import org.emdatra.tercuman.ui.components.Seam
import org.emdatra.tercuman.ui.components.SeamState
import org.emdatra.tercuman.ui.theme.LocalPalette
import org.emdatra.tercuman.ui.theme.Mode
import org.emdatra.tercuman.ui.theme.SystemBarIcons
import org.emdatra.tercuman.ui.theme.TercumanTheme
import org.emdatra.tercuman.ui.theme.Tokens
import org.emdatra.tercuman.ui.theme.Type

// Test tags: the guest's part, the Latin wordmark in it, and the seam on the line.
internal const val WELCOME_GUEST_PART = "welcome.guest"
internal const val WELCOME_LATIN = "welcome.latin"
internal const val WELCOME_SEAM = "welcome.seam"

// Measured in Figma iOS 01 Welcome (14:870) from the line between the two parts; values off the token scale.
private val LATIN_ABOVE_LINE = 134.dp // the Latin wordmark's lower edge (its top as the guest reads it)
private val LATIN_WIDTH = 236.dp
private val LATIN_HEIGHT = 40.165.dp
private val ARABIC_BELOW_LINE = 96.dp
private val ARABIC_WIDTH = 208.dp
private val ARABIC_HEIGHT = 64.1.dp
private val PITCH_BELOW_WORDMARK = 44.dp
private val LANGUAGES_BELOW_PITCH = 100.dp
private val SEAM_HALF = 56.dp // the seam band is 112 dp, centred on the line
private val BUTTON_HEIGHT = 52.dp // `Button` (6:48)

/**
 * The first screen (spec §5, Figma iOS 01, ruling A59), the same whatever the system setting: above, the guest's
 * part in Porcelain with the Latin wordmark turned 180°; below, the owner's part in Ink, right-to-left, with the
 * Arabic wordmark, `welcome.title`, `welcome.body`, `welcome.languages` and the `welcome.start` button. The seam,
 * idle, lies on the line between them as the brand symbol; it is a picture here, not a control. The surfaces
 * reach the screen's edges; the content keeps inside the safe area. On a short screen or at a large font scale
 * the button stays at the bottom and the owner's text above it scrolls, and the guest's part keeps its wordmark
 * inside itself. Copy comes from [LocalStrings].
 */
@Composable
fun WelcomeScreen(onStart: () -> Unit) {
    val strings = LocalStrings.current
    SystemBarIcons(statusBarOver = Mode.Porcelain, navigationBarOver = Mode.Ink)
    val density = LocalDensity.current
    val insets = WindowInsets.safeDrawing
    val topInset = with(density) { insets.getTop(density).toDp() }
    val bottomInset = with(density) { insets.getBottom(density).toDp() }
    CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            // The owner's part takes what its content needs, up to what leaves the guest's part room for its
            // wordmark above the seam. Beyond that its upper content scrolls; the button stays at the bottom.
            val pitchMax = (maxHeight - topInset - LATIN_HEIGHT - SEAM_HALF - bottomInset - BUTTON_HEIGHT - Tokens.space[4])
                .coerceAtLeast(0.dp)
            Column(Modifier.fillMaxSize()) {
                val guestPart = Modifier.weight(1f).fillMaxWidth()
                TercumanTheme(Mode.Porcelain) {
                    BoxWithConstraints(guestPart.background(LocalPalette.current.surfaceBase).clipToBounds().testTag(WELCOME_GUEST_PART)) {
                        // 134 dp above the line, or as high as the part allows under the status bar.
                        val above = (maxHeight - topInset - LATIN_HEIGHT).coerceIn(0.dp, LATIN_ABOVE_LINE)
                        BrandMark(
                            R.drawable.brand_wordmark_latin,
                            Modifier
                                .align(Alignment.BottomCenter)
                                .padding(bottom = above)
                                .size(LATIN_WIDTH, LATIN_HEIGHT)
                                .rotate(180f)
                                .testTag(WELCOME_LATIN),
                        )
                    }
                }
                TercumanTheme(Mode.Ink) {
                    val p = LocalPalette.current
                    Box(Modifier.fillMaxWidth().background(p.surfaceBase)) {
                        Column(
                            Modifier
                                .fillMaxWidth()
                                .windowInsetsPadding(insets.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom)),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Column(
                                Modifier.fillMaxWidth().heightIn(max = pitchMax).verticalScroll(rememberScrollState()),
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Spacer(Modifier.height(ARABIC_BELOW_LINE))
                                BrandMark(R.drawable.brand_wordmark_ar, Modifier.size(ARABIC_WIDTH, ARABIC_HEIGHT))
                                Spacer(Modifier.height(PITCH_BELOW_WORDMARK))
                                Column(
                                    Modifier.fillMaxWidth().padding(horizontal = Tokens.space[8]),
                                    verticalArrangement = Arrangement.spacedBy(Tokens.space[3]),
                                ) {
                                    BasicText(
                                        strings.get("welcome.title", Lang.ar),
                                        Modifier.fillMaxWidth(),
                                        style = Type.titleL.copy(color = p.textPrimary, textAlign = TextAlign.Center),
                                    )
                                    BasicText(
                                        strings.get("welcome.body", Lang.ar),
                                        Modifier.fillMaxWidth(),
                                        style = Type.bodyM.copy(color = p.textSecondary, textAlign = TextAlign.Center),
                                    )
                                }
                                Spacer(Modifier.height(LANGUAGES_BELOW_PITCH))
                                BasicText(
                                    strings.get("welcome.languages", Lang.ar),
                                    Modifier.fillMaxWidth(),
                                    style = Type.labelM.copy(color = p.textTertiary, textAlign = TextAlign.Center),
                                )
                                Spacer(Modifier.height(Tokens.space[5]))
                            }
                            PrimaryButton(
                                strings.get("welcome.start", Lang.ar),
                                onStart,
                                Modifier.fillMaxWidth().padding(horizontal = Tokens.space[6]),
                            )
                            Spacer(Modifier.height(Tokens.space[4]))
                        }
                        // A picture here: no taps, nothing for a screen reader.
                        Seam(
                            SeamState.Idle,
                            onTap = null,
                            modifier = Modifier
                                .align(Alignment.TopCenter)
                                .offset(y = -SEAM_HALF)
                                .clearAndSetSemantics { testTag = WELCOME_SEAM },
                        )
                    }
                }
            }
        }
    }
}

/**
 * A brand vector of `design/brand/` ([id]: `brand_wordmark_ar`, `brand_wordmark_latin`) in the colours of the
 * surrounding palette: the paths named `me` in `me/solid`, `guest` in `guest/solid`, the rest (`letters`) in
 * `text/primary`. Decorative.
 */
@Composable
private fun BrandMark(@DrawableRes id: Int, modifier: Modifier) {
    val p = LocalPalette.current
    val source = ImageVector.vectorResource(id)
    val vector = remember(source, p) {
        source.recoloured { name ->
            when (name) {
                "me" -> p.meSolid
                "guest" -> p.guestSolid
                else -> p.textPrimary
            }
        }
    }
    Image(rememberVectorPainter(vector), contentDescription = null, modifier = modifier)
}

/** This vector with every path filled in [colour] of the path's name. */
private fun ImageVector.recoloured(colour: (String) -> Color): ImageVector {
    val builder = ImageVector.Builder(name, defaultWidth, defaultHeight, viewportWidth, viewportHeight)
    fun copy(group: VectorGroup) {
        for (node in group) {
            when (node) {
                is VectorPath -> builder.addPath(
                    pathData = node.pathData,
                    pathFillType = node.pathFillType,
                    name = node.name,
                    fill = SolidColor(colour(node.name)),
                    fillAlpha = node.fillAlpha,
                )
                is VectorGroup -> {
                    builder.addGroup(
                        node.name, node.rotation, node.pivotX, node.pivotY, node.scaleX, node.scaleY,
                        node.translationX, node.translationY, node.clipPathData,
                    )
                    copy(node)
                    builder.clearGroup()
                }
            }
        }
    }
    copy(root)
    return builder.build()
}
