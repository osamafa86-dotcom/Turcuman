package org.emdatra.tercuman.ui.theme

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.BasicText
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import org.emdatra.tercuman.shot
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ThemeScreenshotTest {

    // All 25 icons, drawn twice the design size, to compare by eye with design/icons/*.svg. Four to a row: five
    // labelled cells do not fit in 412 dp.
    @Test fun icons() = shot("icons") {
        TercumanTheme(Mode.Porcelain) {
            val p = LocalPalette.current
            Column(
                Modifier.background(p.surfaceBase).padding(Tokens.space[4]),
                verticalArrangement = Arrangement.spacedBy(Tokens.space[4]),
            ) {
                Icons.names.sorted().chunked(4).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(Tokens.space[2])) {
                        row.forEach { name ->
                            Column(Modifier.width(88.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                TercumanIcon(name, p.textPrimary, Modifier.size(48.dp))
                                BasicText(name, style = Type.caption.copy(color = p.textSecondary))
                            }
                        }
                    }
                }
            }
        }
    }

    // Readex Pro at the three weights the type scale uses: three visibly different weights prove the
    // variable font's weight axis is applied.
    @Test fun font_weights() = shot("font_weights") {
        TercumanTheme(Mode.Porcelain) {
            val p = LocalPalette.current
            Column(Modifier.background(p.surfaceBase).padding(Tokens.space[4])) {
                listOf(400, 500, 600).forEach { w ->
                    BasicText(
                        "$w  مرحبا، كيف حالك؟  Merhaba, nasılsın? 0123456789",
                        style = Type.bodyL.copy(fontWeight = FontWeight(w), color = p.textPrimary),
                    )
                }
            }
        }
    }
}
