package org.emdatra.tercuman.ui.theme

import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.test.core.app.ApplicationProvider
import android.content.Context
import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

// Every value typed in ui/theme is checked here against design/tokens.json and design/icons/.
@RunWith(RobolectricTestRunner::class)
class ThemeParityTest {
    private val repoRoot = File(System.getProperty("repo.root"))
    private val tokens = Json.parseToJsonElement(File(repoRoot, "design/tokens.json").readText()).jsonObject

    @Test fun `every colour token equals tokens json in both modes`() {
        val colors = tokens["color"]!!.jsonObject
        colors.forEach { (name, v) ->
            assertEquals(v.jsonObject["porcelain"]!!.jsonPrimitive.content, Tokens.porcelain.hex(name), name)
            assertEquals(v.jsonObject["ink"]!!.jsonPrimitive.content, Tokens.ink.hex(name), name)
        }
        // and the palette has no colour the file does not
        assertEquals(colors.keys, Palette.tokenNames)
    }

    @Test fun `space scale equals tokens json`() {
        val space = tokens["space"]!!.jsonArray.map { it.jsonPrimitive.int.dp }
        assertEquals(space, Tokens.space)
    }

    @Test fun `radius scale equals tokens json`() {
        val radius = tokens["radius"]!!.jsonObject.mapValues { it.value.jsonPrimitive.int.dp }
        assertEquals(radius, Tokens.radius)
    }

    @Test fun `type styles equal tokens json`() {
        val type = tokens["type"]!!.jsonObject
        assertEquals(10, type.size)
        assertEquals(type.keys, Type.byToken.keys)
        type.forEach { (name, v) ->
            val spec = v.jsonObject
            val style = Type.byToken.getValue(name)
            assertEquals(FontWeight(spec["weight"]!!.jsonPrimitive.int), style.fontWeight, name)
            assertEquals(spec["size"]!!.jsonPrimitive.int.sp, style.fontSize, name)
            assertEquals(spec["line"]!!.jsonPrimitive.int.sp, style.lineHeight, name)
            assertEquals(ReadexPro, style.fontFamily, name)
        }
        assertEquals(Type.displayHero, Type.byToken["Display/Hero"])
        assertEquals(Type.caption, Type.byToken["Caption"])
    }

    @Test fun `every icon in design icons has a drawable`() {
        val names = File(repoRoot, "design/icons").listFiles()!!
            .filter { it.extension == "svg" }.map { it.nameWithoutExtension }.toSet()
        assertEquals(25, names.size)
        assertEquals(names, Icons.names)
        val context = ApplicationProvider.getApplicationContext<Context>()
        names.forEach { name ->
            val id = Icons.drawable(name)
            assertEquals("ic_" + name.replace('-', '_'), context.resources.getResourceEntryName(id), name)
            assertNotNull(context.getDrawable(id), name)
        }
    }
}
