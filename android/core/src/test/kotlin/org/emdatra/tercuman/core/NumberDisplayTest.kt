package org.emdatra.tercuman.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class NumberDisplayTest {
    private class Case(val name: String, val text: String, val flags: List<Flag>, val display: String, val displayFlags: List<Flag>)

    private fun flagsOf(a: JsonArray) = a.map {
        val o = it.jsonObject
        Flag(o["n"]!!.jsonPrimitive.int, o["start"]!!.jsonPrimitive.int, o["end"]!!.jsonPrimitive.int)
    }

    private val cases: List<Case> by lazy {
        val file = File(System.getProperty("repo.root"), "design/number-display.json")
        val root: JsonObject = Json.parseToJsonElement(file.readText()).jsonObject
        root["cases"]!!.jsonArray.map {
            val o = it.jsonObject
            Case(
                o["name"]!!.jsonPrimitive.content,
                o["text"]!!.jsonPrimitive.content,
                flagsOf(o["flags"]!!.jsonArray),
                o["display"]!!.jsonPrimitive.content,
                flagsOf(o["displayFlags"]!!.jsonArray),
            )
        }
    }

    @Test fun `every case of the shared file gives its display text and flags`() {
        cases.forEach {
            assertEquals(DisplayText(it.display, it.displayFlags), displayText(it.text, it.flags), "case: ${it.name}")
        }
    }

    @Test fun `the shared file holds at least 37 cases`() {
        assertTrue(cases.size >= 37, "only ${cases.size} cases")
    }

    @Test fun `removing the two isolate marks from display gives the original text`() {
        cases.forEach {
            assertEquals(it.text, it.display.replace("\u2066", "").replace("\u2069", ""), "case: ${it.name}")
        }
    }

    @Test fun `a text without a flags argument returns an empty flag list`() {
        assertEquals(emptyList(), displayText("0532 555 12 34").flags)
    }
}
