package org.emdatra.tercuman.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlin.test.Test
import kotlin.test.assertEquals
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

@RunWith(Parameterized::class)
class FixtureConformanceTest(private val name: String) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun names() = listOf("rent-dialogue", "fix-a-word", "keep-a-word", "ptt", "pause-resume", "echo-and-noise", "failures")
    }

    @Test
    fun `replaying the server lines gives the expected snapshot`() {
        val dir = fixtureDir()
        val pair = LanguagePair(Lang.ar, Lang.tr)
        var state = ConversationState()
        fixtureLines(File(dir, "$name.jsonl"), "s2c")
            .mapNotNull { Wire.decodeServer(it["msg"].toString()) }
            .forEach { state = reduce(state, it, pair) }
        assertEquals(
            Json.parseToJsonElement(File(dir, "$name.expected.json").readText()),
            Json.parseToJsonElement(state.toSnapshotJson()),
        )
    }
}
