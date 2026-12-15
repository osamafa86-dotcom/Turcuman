package org.emdatra.tercuman.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull

private val testJson = Json { ignoreUnknownKeys = true; classDiscriminator = "type" }

fun decodeClientForTest(json: String): ClientMsg = testJson.decodeFromString(ClientMsg.serializer(), json)

private fun normalize(e: JsonElement): JsonElement = when (e) {
    is JsonObject -> JsonObject(e.mapValues { normalize(it.value) })
    is JsonArray -> JsonArray(e.map { normalize(it) })
    is JsonPrimitive ->
        if (e.isString || e is JsonNull) e
        else e.content.toDoubleOrNull()?.let { JsonPrimitive(it) } ?: e
}

/** Compares parsed JSON; numbers are equal when their values are equal (`1` and `1.0`). */
fun assertJsonEquals(expected: String, actual: String, message: String? = null) =
    assertEquals(
        normalize(Json.parseToJsonElement(expected)),
        normalize(Json.parseToJsonElement(actual)),
        message ?: "expected $expected but was $actual",
    )

class ProtocolTest {
    private val fixtures = File(System.getProperty("repo.root"), "protocol/fixtures").listFiles { f -> f.extension == "jsonl" }!!

    private fun lines(dir: String) = fixtures.flatMap { it.readLines() }
        .map { Json.parseToJsonElement(it).jsonObject }
        .filter { it["dir"]!!.jsonPrimitive.content == dir && "msg" in it }

    @Test fun `every server line of every fixture decodes`() {
        assertEquals(7, fixtures.size)
        lines("s2c").forEach { assertNotNull(Wire.decodeServer(it["msg"].toString()), it.toString()) }
    }

    @Test fun `every client line re-encodes to the same JSON`() {
        lines("c2s").forEach { line ->
            val msg = decodeClientForTest(line["msg"].toString())
            assertJsonEquals(line["msg"].toString(), Wire.encodeClient(msg))
        }
    }

    @Test fun `hello carries every field of the spec`() = assertJsonEquals(
        """{"type":"hello","v":1,"mine":"ar","guest":"tr","mode":"auto","speak":true,"voice":"calm","rate":1}""",
        Wire.encodeClient(ClientMsg.Hello(Lang.ar, Lang.tr, ListenMode.auto, true, Voice.calm, 1.0)),
    )

    @Test fun `unknown type, unknown field, malformed`() {
        assertNull(Wire.decodeServer("""{"type":"future","x":1}"""))
        assertEquals(ServerMsg.Unflagged("u1"), Wire.decodeServer("""{"type":"unflagged","id":"u1","extra":true}"""))
        assertNull(Wire.decodeServer("{"))
    }

    @Test fun `config omits absent fields and never writes null`() {
        assertEquals("""{"type":"config","guest":"en"}""", Wire.encodeClient(ClientMsg.Config(guest = Lang.en)))
        assertEquals("""{"type":"config"}""", Wire.encodeClient(ClientMsg.Config()))
        assertJsonEquals(
            """{"type":"config","guest":"tr","mode":"ptt","speak":false,"voice":"clear","rate":0.85}""",
            Wire.encodeClient(ClientMsg.Config(Lang.tr, ListenMode.ptt, false, Voice.clear, 0.85)),
        )
    }

    @Test fun `timing decodes with and without firstAudioMs`() {
        assertEquals(
            ServerMsg.Timing("u1", 1200.0, 1500.0, 1900.0, 2400.0),
            Wire.decodeServer("""{"type":"timing","id":"u1","endpointMs":1200,"finalMs":1500,"firstTextMs":1900,"firstAudioMs":2400}"""),
        )
        assertEquals(
            ServerMsg.Timing("u2", 10.0, 20.0, 30.0, null),
            Wire.decodeServer("""{"type":"timing","id":"u2","endpointMs":10,"finalMs":20,"firstTextMs":30}"""),
        )
    }

    @Test fun `remaining client messages encode to the exact spec JSON`() {
        assertEquals("""{"type":"playback","id":"u1","state":"started"}""", Wire.encodeClient(ClientMsg.Playback("u1", PlaybackState.started)))
        assertEquals("""{"type":"playback","id":"u1","state":"ended"}""", Wire.encodeClient(ClientMsg.Playback("u1", PlaybackState.ended)))
        assertEquals("""{"type":"speak","id":"r1","text":"مرحبا","lang":"ar"}""", Wire.encodeClient(ClientMsg.Speak("r1", "مرحبا", Lang.ar)))
        assertEquals("""{"type":"fix","id":"u1","flag":0,"replacement":"قصر"}""", Wire.encodeClient(ClientMsg.Fix("u1", 0, "قصر")))
        assertEquals("""{"type":"keep","id":"u1","flag":0}""", Wire.encodeClient(ClientMsg.Keep("u1", 0)))
        assertEquals("""{"type":"ptt","who":"guest","down":true}""", Wire.encodeClient(ClientMsg.Ptt(Who.guest, true)))
        assertEquals("""{"type":"pause"}""", Wire.encodeClient(ClientMsg.Pause))
        assertEquals("""{"type":"resume"}""", Wire.encodeClient(ClientMsg.Resume))
        assertEquals("""{"type":"bye"}""", Wire.encodeClient(ClientMsg.Bye))
    }

    @Test fun `server messages decode to the expected values`() {
        assertEquals(ServerMsg.Ready("s1", 1800), Wire.decodeServer("""{"type":"ready","v":1,"session":"s1","maxSeconds":1800}"""))
        assertEquals(ServerMsg.State(Phase.hearing, Who.me), Wire.decodeServer("""{"type":"state","phase":"hearing","who":"me"}"""))
        assertEquals(ServerMsg.State(Phase.idle, null), Wire.decodeServer("""{"type":"state","phase":"idle"}"""))
        assertEquals(
            ServerMsg.Final("u1", Who.me, Lang.ar, "x", listOf(Flag(0, 1, 2))),
            Wire.decodeServer("""{"type":"final","id":"u1","who":"me","lang":"ar","text":"x","flags":[{"n":0,"start":1,"end":2}]}"""),
        )
        assertEquals(ServerMsg.Options("u1", 0, listOf("a", "b")), Wire.decodeServer("""{"type":"options","id":"u1","flag":0,"options":["a","b"]}"""))
        assertEquals(ServerMsg.AudioStart("u1", 24000), Wire.decodeServer("""{"type":"audio.start","id":"u1","sampleRate":24000}"""))
        assertEquals(ServerMsg.AudioEnd("u1"), Wire.decodeServer("""{"type":"audio.end","id":"u1"}"""))
        assertEquals(ServerMsg.Dropped("u1", DropReason.echo), Wire.decodeServer("""{"type":"dropped","id":"u1","reason":"echo"}"""))
        assertEquals(
            ServerMsg.Error("bad_message", "m", null, true),
            Wire.decodeServer("""{"type":"error","code":"bad_message","message":"m","fatal":true}"""),
        )
    }
}
