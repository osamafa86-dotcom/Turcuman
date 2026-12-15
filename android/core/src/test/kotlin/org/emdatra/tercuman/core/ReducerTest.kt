package org.emdatra.tercuman.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ReducerTest {
    private val pair = LanguagePair(Lang.ar, Lang.tr)
    private val flag = Flag(0, 0, 3)

    private fun run(vararg msgs: ServerMsg, from: ConversationState = ConversationState(), p: LanguagePair = pair) =
        msgs.fold(from) { s, m -> reduce(s, m, p) }

    private fun ConversationState.byId(id: String) = utterances.single { it.id == id }

    private val translatedMe = arrayOf(
        ServerMsg.Ready("s", 1800),
        ServerMsg.State(Phase.translating, Who.me),
        ServerMsg.Partial("u1", Who.me, Lang.ar, "x"),
        ServerMsg.Final("u1", Who.me, Lang.ar, "كلمة", listOf(flag)),
        ServerMsg.Delta("u1", "söz"),
        ServerMsg.Translated("u1", Lang.tr, "söz", listOf(flag)),
        ServerMsg.Options("u1", 0, listOf("a", "b")),
        ServerMsg.Partial("u2", Who.guest, Lang.tr, "Evet"),
    )

    @Test fun `revised clears the translation and stops nothing else`() {
        val before = run(*translatedMe, ServerMsg.AudioStart("u1", 24000))
        assertEquals("u1", before.playing)
        val after = reduce(before, ServerMsg.Revised("u1", "كلمات", listOf(Flag(1, 0, 5))), pair)

        val u = after.byId("u1")
        assertEquals("", u.target)
        assertTrue(u.targetFlags.isEmpty())
        assertTrue(u.options.isEmpty())
        assertEquals(false, u.translated)
        assertNull(u.failed)
        assertEquals("كلمات", u.source)
        assertEquals(listOf(Flag(1, 0, 5)), u.sourceFlags)

        // nothing else moves: the other utterance, phase, who, connection and playing are as before
        assertEquals(before.byId("u2"), after.byId("u2"))
        assertEquals(before.copy(utterances = emptyList()), after.copy(utterances = emptyList()))
        assertEquals("u1", after.playing)
        assertEquals(before.byId("u1").copy(source = u.source, sourceFlags = u.sourceFlags, target = "",
            targetFlags = emptyList(), options = emptyMap(), translated = false, failed = null), u)
    }

    @Test fun `revised clears an earlier failure`() {
        val s = run(*translatedMe, ServerMsg.Error("translation_failed", "m", "u1", false), ServerMsg.Revised("u1", "y", emptyList()))
        assertNull(s.byId("u1").failed)
    }

    @Test fun `delta for an unknown id is ignored`() {
        val before = run(*translatedMe)
        assertEquals(before, reduce(before, ServerMsg.Delta("nope", "x"), pair))
    }

    @Test fun `messages for an unknown id are ignored except partial and final`() {
        val before = run(ServerMsg.Ready("s", 1))
        listOf(
            ServerMsg.Translated("z", Lang.tr, "t", emptyList()), ServerMsg.Options("z", 0, listOf("a")),
            ServerMsg.Revised("z", "t", emptyList()), ServerMsg.Unflagged("z"), ServerMsg.Dropped("z", DropReason.echo),
            ServerMsg.Error("translation_failed", "m", "z", false),
        ).forEach { assertEquals(before, reduce(before, it, pair), it.toString()) }
        assertEquals(1, reduce(before, ServerMsg.Final("z", Who.me, Lang.ar, "t", emptyList()), pair).utterances.size)
    }

    @Test fun `fatal error sets connection offline, non-fatal with id marks the utterance`() {
        val online = run(*translatedMe)
        assertEquals(Connection.online, online.connection)

        val fatal = reduce(online, ServerMsg.Error("server_busy", "m", null, true), pair)
        assertEquals(Connection.offline, fatal.connection)
        assertEquals(online.utterances, fatal.utterances)

        val marked = reduce(online, ServerMsg.Error("tts_failed", "m", "u1", false), pair)
        assertEquals("tts_failed", marked.byId("u1").failed)
        assertEquals(Connection.online, marked.connection)
        assertNull(marked.byId("u2").failed)

        val both = reduce(online, ServerMsg.Error("x", "m", "u2", true), pair)
        assertEquals(Connection.offline, both.connection)
        assertEquals("x", both.byId("u2").failed)

        val noId = reduce(online, ServerMsg.Error("x", "m", null, false), pair)
        assertEquals(online, noId)
    }

    @Test fun `targetLang is the other language of the pair`() {
        val s = run(
            ServerMsg.Partial("a", Who.guest, Lang.tr, "x"),
            ServerMsg.Partial("b", Who.me, Lang.ar, "y"),
        )
        assertEquals(Lang.ar, s.byId("a").targetLang)
        assertEquals(Lang.tr, s.byId("b").targetLang)
        val en = run(ServerMsg.Partial("a", Who.guest, Lang.en, "x"), ServerMsg.Partial("b", Who.me, Lang.ar, "y"),
            p = LanguagePair(Lang.ar, Lang.en))
        assertEquals(Lang.ar, en.byId("a").targetLang)
        assertEquals(Lang.en, en.byId("b").targetLang)
    }

    @Test fun `a later partial that re-attributes the utterance recomputes targetLang`() {
        val s = run(
            ServerMsg.Partial("u1", Who.me, Lang.ar, "x"),
            ServerMsg.Partial("u1", Who.guest, Lang.tr, "y"),
        )
        assertEquals(listOf(Who.guest, Lang.tr, Lang.ar), s.byId("u1").let { listOf(it.who, it.sourceLang, it.targetLang) })
    }

    @Test fun `a final that re-attributes the utterance recomputes targetLang`() {
        val s = run(
            ServerMsg.Partial("u1", Who.me, Lang.ar, "x"),
            ServerMsg.Final("u1", Who.guest, Lang.tr, "y", emptyList()),
        )
        assertEquals(listOf(Who.guest, Lang.tr, Lang.ar), s.byId("u1").let { listOf(it.who, it.sourceLang, it.targetLang) })
    }

    @Test fun `partial creates at the end and final adds flags`() {
        val s = run(
            ServerMsg.Partial("a", Who.me, Lang.ar, "x"),
            ServerMsg.Partial("b", Who.guest, Lang.tr, "y"),
            ServerMsg.Partial("a", Who.me, Lang.ar, "xx"),
            ServerMsg.Final("a", Who.me, Lang.ar, "xxx", listOf(flag)),
        )
        assertEquals(listOf("a", "b"), s.utterances.map { it.id })
        assertEquals("xxx", s.byId("a").source)
        assertEquals(listOf(flag), s.byId("a").sourceFlags)
        assertEquals(true, s.byId("a").final)
        assertEquals(false, s.byId("b").final)
    }

    @Test fun `unflagged, dropped, audio and state`() {
        val s = run(*translatedMe, ServerMsg.Unflagged("u1"))
        assertTrue(s.byId("u1").sourceFlags.isEmpty() && s.byId("u1").targetFlags.isEmpty() && s.byId("u1").options.isEmpty())
        assertEquals("söz", s.byId("u1").target)

        val d = reduce(s, ServerMsg.Dropped("u2", DropReason.noise), pair)
        assertEquals(listOf("u1"), d.utterances.map { it.id })

        val p = reduce(d, ServerMsg.AudioStart("u1", 24000), pair)
        assertEquals("u1", p.playing)
        assertNull(reduce(p, ServerMsg.AudioEnd("u1"), pair).playing)

        assertEquals(Phase.idle to null, reduce(p, ServerMsg.State(Phase.idle, null), pair).let { it.phase to it.who })
        assertEquals(p, reduce(p, ServerMsg.Timing("u1", 1.0, 2.0, 3.0, null), pair))
    }

    @Test fun `options are stored per flag`() {
        val s = run(ServerMsg.Partial("a", Who.me, Lang.ar, "x"), ServerMsg.Options("a", 1, listOf("p")), ServerMsg.Options("a", 0, listOf("q", "r")))
        assertEquals(mapOf(1 to listOf("p"), 0 to listOf("q", "r")), s.byId("a").options)
    }

    @Test fun `snapshot json has sorted keys, string option keys and empty object`() {
        val s = run(ServerMsg.Ready("s", 1), ServerMsg.Partial("a", Who.me, Lang.ar, "x"), ServerMsg.Options("a", 2, listOf("p")))
        val json = s.toSnapshotJson()
        assertTrue(json.indexOf("\"connection\"") < json.indexOf("\"phase\"") && json.indexOf("\"phase\"") < json.indexOf("\"playing\""), json)
        assertTrue(json.contains("\"options\":{\"2\":[\"p\"]}"), json)
        assertTrue(json.contains("\"who\":null") && json.contains("\"playing\":null") && json.contains("\"failed\":null"), json)
        assertTrue(ConversationState().toSnapshotJson().contains("\"utterances\":[]"))
    }
}
