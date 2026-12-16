package org.emdatra.tercuman.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class HalfViewTest {
    private val pair = LanguagePair(Lang.ar, Lang.tr)
    private val strings = Strings.load()

    private fun replay(name: String, pair: LanguagePair = this.pair, upTo: ((ServerMsg) -> Boolean)? = null): ConversationState {
        var state = ConversationState()
        for (line in fixtureLines(File(fixtureDir(), "$name.jsonl"), "s2c")) {
            val msg = Wire.decodeServer(line["msg"].toString()) ?: continue
            if (upTo != null && upTo(msg)) break
            state = reduce(state, msg, pair)
        }
        return state
    }

    private val state by lazy { replay("rent-dialogue") }

    @Test fun `owner half shows Arabic for both speakers, guest half shows Turkish`() {
        assertEquals(
            listOf(
                "مرحبا، البيت لسّا للإيجار؟", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.",
                "ممكن أشوفه اليوم بعد العصر؟", "طبعاً، هل الساعة الخامسة مناسبة لك؟",
            ),
            halfLines(state, Side.owner).map { it.text },
        )
        assertEquals("Tabii, beşte olur mu?", halfLines(state, Side.guest).last().text)
        assertEquals(listOf(Who.me, Who.guest, Who.me, Who.guest), halfLines(state, Side.guest).map { it.role })
        assertEquals(listOf(Lang.ar, Lang.ar, Lang.ar, Lang.ar), halfLines(state, Side.owner).map { it.lang })
        assertEquals(listOf(Lang.tr, Lang.tr, Lang.tr, Lang.tr), halfLines(state, Side.guest).map { it.lang })
        assertEquals(listOf("u1", "u2", "u3", "u4"), halfLines(state, Side.owner).map { it.id })
    }

    @Test fun `levels - newest live, two before recent, the rest old`() =
        assertEquals(listOf(Level.old, Level.recent, Level.recent, Level.live), halfLines(state, Side.owner).map { it.level })

    @Test fun `a single line is live and an empty state has no lines`() {
        assertEquals(emptyList(), halfLines(ConversationState(), Side.owner))
        val one = state.copy(utterances = state.utterances.take(1))
        assertEquals(listOf(Level.live), halfLines(one, Side.guest).map { it.level })
    }

    @Test fun `a line with no text yet is not shown on that half`() {
        val partial = replay("rent-dialogue") { it is ServerMsg.Final && it.id == "u1" }
        val pending = partial.utterances.single()
        assertTrue(pending.source.isNotEmpty() && pending.target.isEmpty() && !pending.final)
        assertEquals(listOf(pending.source), halfLines(partial, Side.owner).map { it.text })
        assertEquals(emptyList(), halfLines(partial, Side.guest))
        val others = halfLines(partial.copy(utterances = partial.utterances + state.utterances[1]), Side.owner)
        assertEquals(2, others.size)
        assertEquals(listOf(Level.recent, Level.live), others.map { it.level })
    }

    @Test fun `levels are counted over the lines shown on that half`() {
        val u = state.utterances
        val s = state.copy(utterances = u.take(3) + u[3].copy(target = "", targetFlags = emptyList()))
        // u4 is a guest utterance: the owner half shows its target, which is empty, so it is hidden there.
        assertEquals(listOf("u1", "u2", "u3"), halfLines(s, Side.owner).map { it.id })
        assertEquals(listOf(Level.recent, Level.recent, Level.live), halfLines(s, Side.owner).map { it.level })
        assertEquals(listOf("u1", "u2", "u3", "u4"), halfLines(s, Side.guest).map { it.id })
    }

    @Test fun `flags follow the side - source flags for the speaker's half, target flags for the other`() {
        val s = replay("fix-a-word") { it is ServerMsg.Revised }
        val u = s.utterances.single()
        assertEquals(Who.me, u.who)
        val owner = halfLines(s, Side.owner).single()
        val guest = halfLines(s, Side.guest).single()
        assertEquals(listOf(Flag(0, 21, 26)), owner.flags)
        assertEquals(u.sourceFlags, owner.flags)
        assertEquals(listOf(Flag(0, 6, 14)), guest.flags)
        assertEquals(u.targetFlags, guest.flags)
    }

    @Test fun `a failed utterance is marked failed`() {
        val s = state.copy(utterances = state.utterances.map { if (it.id == "u2") it.copy(failed = "translate_failed") else it })
        assertEquals(listOf(false, true, false, false), halfLines(s, Side.owner).map { it.failed })
    }

    private fun cap(phase: Phase, who: Who?, side: Side, p: LanguagePair = pair, connection: Connection = Connection.online, ended: EndReason? = null) =
        statusCaption(ConversationState(connection, phase, who), side, p, strings, ended)

    @Test fun captions() {
        assertEquals(Caption("تكلّم متى شئت", "أترجم كلامك إلى التركية فور سماعه.", kind = CaptionKind.idle), cap(Phase.idle, null, Side.owner))
        assertEquals(Caption("İstediğiniz zaman konuşun", "Söylediklerinizi anında Arapçaya çeviririm.", kind = CaptionKind.idle), cap(Phase.idle, null, Side.guest))
        assertEquals(Caption("أسمعك…", kind = CaptionKind.listening), cap(Phase.hearing, Who.me, Side.owner))
        assertEquals(Caption("Çeviriyorum…", kind = CaptionKind.translating), cap(Phase.hearing, Who.me, Side.guest))
        assertEquals(Caption("Dinliyorum…", kind = CaptionKind.listening), cap(Phase.hearing, Who.guest, Side.guest))
        assertEquals(Caption("أترجم…", kind = CaptionKind.translating), cap(Phase.hearing, Who.guest, Side.owner))
        assertEquals(Caption("أترجم…", kind = CaptionKind.translating), cap(Phase.translating, Who.me, Side.owner))
        assertEquals(Caption("Çeviriyorum…", kind = CaptionKind.translating), cap(Phase.translating, Who.guest, Side.guest))
        assertEquals(Caption("أقرأ الترجمة…", kind = CaptionKind.reading), cap(Phase.speaking, Who.me, Side.owner))
        assertNull(cap(Phase.speaking, Who.me, Side.guest))
        assertEquals(Caption("Çeviriyi okuyorum…", kind = CaptionKind.reading), cap(Phase.speaking, Who.guest, Side.guest))
        assertNull(cap(Phase.speaking, Who.guest, Side.owner))
        assertEquals(Caption("متوقف مؤقتاً", kind = CaptionKind.paused), cap(Phase.paused, null, Side.owner))
        assertEquals(Caption("Duraklatıldı", kind = CaptionKind.paused), cap(Phase.paused, null, Side.guest))
    }

    @Test fun `every caption names the key of its title`() {
        for (p in listOf(pair, LanguagePair(Lang.ar, Lang.en)))
            for (c in Connection.entries) for (phase in Phase.entries) for (who in listOf(null, Who.me, Who.guest))
                for (ended in listOf(null, EndReason.other, EndReason.limit)) for (side in Side.entries) {
                    val caption = cap(phase, who, side, p, c, ended) ?: continue
                    val lang = if (side == Side.owner) p.mine else p.guest
                    val kind = assertNotNull(caption.kind, "$caption")
                    assertEquals(strings.get(kind.key, lang), caption.title)
                }
    }

    @Test fun `offline caption wins over the phase`() {
        for (c in listOf(Connection.reconnecting, Connection.offline)) {
            for (phase in listOf(Phase.idle, Phase.hearing, Phase.paused, Phase.speaking)) {
                assertEquals(Caption("لا يوجد اتصال. أحاول من جديد…", kind = CaptionKind.offline), cap(phase, Who.me, Side.owner, connection = c))
                assertEquals(Caption("Bağlantı yok. Yeniden deniyorum…", kind = CaptionKind.offline), cap(phase, Who.me, Side.guest, connection = c))
            }
        }
    }

    @Test fun `guest English uses the English strings`() {
        val en = LanguagePair(Lang.ar, Lang.en)
        assertEquals(Caption("Listening…", kind = CaptionKind.listening), cap(Phase.hearing, Who.guest, Side.guest, en))
        assertEquals(Caption("Speak whenever you like", "I translate what you say into Arabic as you speak.", kind = CaptionKind.idle), cap(Phase.idle, null, Side.guest, en))
        assertEquals(Caption("تكلّم متى شئت", "أترجم كلامك إلى الإنجليزية فور سماعه.", kind = CaptionKind.idle), cap(Phase.idle, null, Side.owner, en))
        assertEquals(Caption("No connection. Trying again…", kind = CaptionKind.offline), cap(Phase.idle, null, Side.guest, en, Connection.reconnecting))
    }

    @Test fun `ended connection shows ended or limit on both halves, in each half's language`() {
        for (c in listOf(Connection.offline, Connection.reconnecting)) {
            assertEquals(Caption("انقطع الاتصال. المس للمحاولة من جديد.", kind = CaptionKind.ended), cap(Phase.idle, null, Side.owner, connection = c, ended = EndReason.other))
            assertEquals(Caption("Bağlantı kesildi. Yeniden denemek için dokunun.", kind = CaptionKind.ended), cap(Phase.idle, null, Side.guest, connection = c, ended = EndReason.other))
            assertEquals(Caption("انتهى وقت الترجمة المتاح لهذا اليوم.", kind = CaptionKind.limit), cap(Phase.hearing, Who.me, Side.owner, connection = c, ended = EndReason.limit))
            assertEquals(Caption("Bugünkü çeviri süresi doldu.", kind = CaptionKind.limit), cap(Phase.hearing, Who.me, Side.guest, connection = c, ended = EndReason.limit))
        }
        val en = LanguagePair(Lang.ar, Lang.en)
        assertEquals(Caption("Disconnected. Tap to try again.", kind = CaptionKind.ended), cap(Phase.idle, null, Side.guest, en, Connection.offline, EndReason.other))
        assertEquals(Caption("Today's translation time is used up.", kind = CaptionKind.limit), cap(Phase.idle, null, Side.guest, en, Connection.offline, EndReason.limit))
        assertEquals(Caption("انتهى وقت الترجمة المتاح لهذا اليوم.", kind = CaptionKind.limit), cap(Phase.idle, null, Side.owner, en, Connection.offline, EndReason.limit))
    }
}
