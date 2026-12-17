package org.emdatra.tercuman

import android.content.Context
import android.graphics.drawable.AdaptiveIconDrawable
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import java.io.File
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

// The launcher label comes from design/strings.json, the icon's layers from design/brand/app-icon.svg (colour,
// glyphs) and design/brand/symbol.svg (the themed-icon layer). The golden icon/launcher_layers is compared by eye
// with app-icon.svg.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class LauncherIconTest {
    private val repoRoot = File(System.getProperty("repo.root"))
    private val drawables = File(System.getProperty("user.dir"), "src/main/res/drawable")
    private val context get() = ApplicationProvider.getApplicationContext<Context>()

    private fun svg(name: String) = File(repoRoot, "design/brand/$name").readText()

    private fun drawable(name: String) = File(drawables, name).readText()

    /** The `d` of every path of an SVG, in order. */
    private fun svgPaths(text: String) = Regex("""<path d="([^"]+)"""").findAll(text).map { it.groupValues[1] }.toList()

    private fun xmlPaths(text: String) = Regex("""android:pathData="([^"]+)"""").findAll(text).map { it.groupValues[1] }.toList()

    @Test fun `the launcher label is the app name of the design strings`() {
        val strings = Json.parseToJsonElement(File(repoRoot, "design/strings.json").readText()).jsonObject
        val name = strings.getValue("app.name").jsonObject.getValue("ar").jsonPrimitive.content
        assertEquals(name, context.getString(R.string.app_name))
        assertEquals(name, context.packageManager.getApplicationLabel(context.applicationInfo).toString())
        assertEquals(R.string.app_name, context.applicationInfo.labelRes)
    }

    @Test fun `the launcher icon is an adaptive icon with a themed layer`() {
        assertEquals(R.mipmap.ic_launcher, context.applicationInfo.icon)
        val icon = context.getDrawable(R.mipmap.ic_launcher)
        assertIs<AdaptiveIconDrawable>(icon)
        assertNotNull(icon.background)
        assertNotNull(icon.foreground)
        assertNotNull(icon.monochrome)
        assertIs<AdaptiveIconDrawable>(context.getDrawable(R.mipmap.ic_launcher_round))
    }

    @Test fun `the foreground carries the three glyphs of app-icon svg and the background its colour`() {
        val icon = svg("app-icon.svg")
        // The first path is the rounded square: its fill is the background layer; the other three are the glyphs.
        val square = Regex("""<rect[^>]*fill="(#[0-9A-Fa-f]{6})"""").find(icon)!!.groupValues[1]
        assertTrue(drawable("ic_launcher_background.xml").contains("#FF" + square.drop(1).uppercase()))
        assertEquals(svgPaths(icon), xmlPaths(drawable("ic_launcher_foreground.xml")))
        // Every colour of the glyphs, as an opaque ARGB.
        val glyphColours = Regex("""(?:fill|stroke)="(#[0-9A-Fa-f]{6})"""").findAll(icon.substringAfter("<path"))
            .map { "#FF" + it.groupValues[1].drop(1).uppercase() }.toSet()
        val foreground = drawable("ic_launcher_foreground.xml")
        glyphColours.forEach { assertTrue(foreground.contains(it), it) }
        assertEquals(glyphColours, Regex("""#FF[0-9A-F]{6}""").findAll(foreground).map { it.value }.toSet())
    }

    @Test fun `the monochrome layer carries the three paths of symbol svg`() {
        assertEquals(svgPaths(svg("symbol.svg")), xmlPaths(drawable("ic_launcher_monochrome.xml")))
    }

    // The two layers composed, as a launcher shows them: the middle 72 dp of the 108 dp canvas under a circle and
    // under a rounded square, then the themed (monochrome) layer tinted light on a dark plate.
    @Test fun launcher_layers() = shot("icon/launcher_layers") {
        Row(
            Modifier.background(Color.Gray).padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Cell(CircleShape)
            Cell(RoundedCornerShape(22.dp))
            Box(
                Modifier.size(108.dp).clip(CircleShape).background(Color.DarkGray),
                contentAlignment = Alignment.Center,
            ) {
                Image(
                    painterResource(R.drawable.ic_launcher_monochrome), null,
                    Modifier.requiredSize(162.dp),
                    colorFilter = ColorFilter.tint(Color.White),
                )
            }
        }
    }

    @androidx.compose.runtime.Composable
    private fun Cell(shape: androidx.compose.ui.graphics.Shape) {
        // 1.5x: the window is 72 dp x 1.5 = 108 dp, the canvas 162 dp.
        Box(Modifier.size(108.dp).clip(shape), contentAlignment = Alignment.Center) {
            Image(painterResource(R.drawable.ic_launcher_background), null, Modifier.requiredSize(162.dp))
            Image(painterResource(R.drawable.ic_launcher_foreground), null, Modifier.requiredSize(162.dp))
        }
    }
}
