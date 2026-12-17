package org.emdatra.tercuman.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class StringsTest {
    private val raw = File(System.getProperty("repo.root"), "design/strings.json").readText()
    private val design = Json.parseToJsonElement(raw).jsonObject

    @Test fun `load returns the 75 keys of design strings json`() {
        val s = Strings.load()
        assertEquals(75, s.keys.size)
        assertEquals(design.keys, s.keys)
        // the packed copy is the same bytes as the design file
        assertEquals(raw, Strings::class.java.getResourceAsStream("/strings.json")!!.readBytes().decodeToString())
    }

    @Test fun `every text of the design file is returned unchanged`() {
        val s = Strings.load()
        for ((key, langs) in design) for ((lang, text) in langs.jsonObject) {
            if ("{guestLanguage}" in text.jsonPrimitive.content) continue
            assertEquals(text.jsonPrimitive.content, s.get(key, Lang.valueOf(lang)), "$key.$lang")
        }
    }

    @Test fun `arguments are filled in`() {
        val s = Strings.load()
        assertEquals("أترجم كلامك إلى التركية فور سماعه.", s.get("idle.body", Lang.ar, mapOf("guestLanguage" to "التركية")))
    }

    @Test fun `a missing key or a missing language throws`() {
        val s = Strings.load()
        assertFailsWith<IllegalArgumentException> { s.get("no.such.key", Lang.ar) }
        assertFailsWith<IllegalArgumentException> { s.get("languages.mine.title", Lang.tr) }
        assertFailsWith<IllegalArgumentException> { s.get("languages.guest.title", Lang.ar) }
    }

    @Test fun `language names - all nine pairs`() {
        val s = Strings.load()
        val expected = mapOf(
            Lang.ar to mapOf(Lang.ar to "العربية", Lang.tr to "العربية", Lang.en to "العربية"),
            Lang.tr to mapOf(Lang.ar to "التركية", Lang.tr to "Türkçe", Lang.en to "Türkçe"),
            Lang.en to mapOf(Lang.ar to "الإنجليزية", Lang.tr to "English", Lang.en to "English"),
        )
        for ((of, byIn) in expected) for ((inLang, name) in byIn) assertEquals(name, s.languageName(of, inLang), "$of in $inLang")
    }
}
