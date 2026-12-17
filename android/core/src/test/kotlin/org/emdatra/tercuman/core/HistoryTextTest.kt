package org.emdatra.tercuman.core

import java.io.File
import java.time.LocalDateTime
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

private val STRINGS = Strings.load()
private val ISTANBUL: ZoneId = ZoneId.of("Europe/Istanbul")
private val UTC: ZoneId = ZoneId.of("UTC")

/** The instant (epoch milliseconds) of a wall-clock time in [zone], on the Gregorian calendar. */
private fun at(y: Int, m: Int, d: Int, h: Int, min: Int, zone: ZoneId = ISTANBUL): Long =
    LocalDateTime.of(y, m, d, h, min).atZone(zone).toInstant().toEpochMilli()

/** "Now" in these tests: Wednesday 2026-12-16, 15:00 in Istanbul (12:00 UTC). */
private val NOW = at(2026, 12, 16, 15, 0)

private fun saved(id: Long, startedAt: Long, guest: Lang = Lang.tr, title: String = "مرحبا") =
    SavedConversation(id, startedAt, Lang.ar, guest, title, 4)

private fun sections(vararg c: SavedConversation, now: Long = NOW, zone: ZoneId = ISTANBUL) =
    historySections(c.toList(), now, zone, STRINGS)

/** Every text a section list holds. */
private fun texts(sections: List<HistorySection>): List<String> =
    sections.flatMap { s -> listOf(s.header) + s.rows.flatMap { listOf(it.title, it.meta, it.time) } }

/** Direction marks and digits other than Western ones, as hex. */
private fun foreignChars(text: String): List<String> = text.filter { c ->
    c.code in setOf(0x200E, 0x200F, 0x061C) || c.code in 0x0660..0x0669 || c.code in 0x06F0..0x06F9
}.map { it.code.toString(16) }

/** The exchanges of `rent-dialogue`, as the conversation logic saves them: each translated line, in order. */
private fun rentDialogue(): List<SavedExchange> {
    val pair = LanguagePair(Lang.ar, Lang.tr)
    var state = ConversationState()
    for (line in fixtureLines(File(fixtureDir(), "rent-dialogue.jsonl"), "s2c")) {
        val msg = Wire.decodeServer(line["msg"].toString()) ?: continue
        state = reduce(state, msg, pair)
    }
    return state.utterances.filter { it.translated }.map { SavedExchange(it.who, it.source, it.target) }
}

/** Ported one for one from the iPhone core's `HistorySectionsTests`, `SavedConversationTextTests` and `SavedCopyTextTests`. */
class HistoryTextTest {
    // --- sections ---

    @Test fun `today and yesterday use their strings`() {
        val s = sections(saved(2, at(2026, 12, 16, 14, 20)), saved(1, at(2026, 12, 15, 9, 15)))
        assertEquals(listOf("اليوم", "أمس"), s.map { it.header })
        assertEquals(listOf(listOf(2L), listOf(1L)), s.map { sec -> sec.rows.map { it.id } })
        assertEquals(listOf(listOf("14:20"), listOf("09:15")), s.map { sec -> sec.rows.map { it.time } })
    }

    @Test fun `an older day of this year has its weekday, day and month`() {
        assertEquals(listOf("الأحد 13 ديسمبر"), sections(saved(1, at(2026, 12, 13, 12, 30))).map { it.header })
    }

    @Test fun `a day of another year has its day, month and year`() {
        assertEquals(listOf("13 ديسمبر 2025"), sections(saved(1, at(2025, 12, 13, 12, 30))).map { it.header })
        assertEquals(listOf("5 يناير 2025"), sections(saved(1, at(2025, 1, 5, 8, 0))).map { it.header })
    }

    @Test fun `conversations of one day share one header, newest first`() {
        val s = sections(saved(3, at(2026, 12, 13, 18, 5)), saved(2, at(2026, 12, 13, 9, 0)), saved(1, at(2026, 12, 12, 9, 0)))
        assertEquals(listOf("الأحد 13 ديسمبر", "السبت 12 ديسمبر"), s.map { it.header })
        assertEquals(listOf(listOf(3L, 2L), listOf(1L)), s.map { sec -> sec.rows.map { it.id } })
        assertEquals(listOf("18:05", "09:00"), s[0].rows.map { it.time })
    }

    @Test fun `midnight separates days`() {
        val s = sections(saved(2, at(2026, 12, 15, 0, 0)), saved(1, at(2026, 12, 14, 23, 59)))
        assertEquals(listOf("أمس", "الاثنين 14 ديسمبر"), s.map { it.header })
        assertEquals(listOf(listOf("00:00"), listOf("23:59")), s.map { sec -> sec.rows.map { it.time } })
    }

    @Test fun `the day is counted in the given time zone`() {
        // 22:30 UTC on the 15th is 01:30 on the 16th in Istanbul.
        val instant = at(2026, 12, 15, 22, 30, UTC)
        val inIstanbul = sections(saved(1, instant))
        val inUtc = sections(saved(1, instant), zone = UTC)
        assertEquals(listOf("اليوم"), inIstanbul.map { it.header })
        assertEquals(listOf("01:30"), inIstanbul[0].rows.map { it.time })
        assertEquals(listOf("أمس"), inUtc.map { it.header })
        assertEquals(listOf("22:30"), inUtc[0].rows.map { it.time })
    }

    @Test fun `yesterday is found after a spring change that skips midnight`() {
        // Beirut moves from 00:00 to 01:00 on 2026-03-29: that day starts at 01:00.
        val beirut = ZoneId.of("Asia/Beirut")
        val s = sections(
            saved(3, at(2026, 3, 29, 9, 0, beirut)), saved(2, at(2026, 3, 28, 0, 0, beirut)), saved(1, at(2026, 3, 27, 23, 59, beirut)),
            now = at(2026, 3, 29, 12, 0, beirut), zone = beirut,
        )
        assertEquals(listOf("اليوم", "أمس", "الجمعة 27 مارس"), s.map { it.header })
        assertEquals(listOf(listOf("09:00"), listOf("00:00"), listOf("23:59")), s.map { sec -> sec.rows.map { it.time } })
    }

    @Test fun `yesterday is found after Cairo's spring change`() {
        // Cairo moves from 00:00 to 01:00 on 2026-04-24.
        val cairo = ZoneId.of("Africa/Cairo")
        val s = sections(
            saved(3, at(2026, 4, 24, 10, 0, cairo)), saved(2, at(2026, 4, 23, 18, 0, cairo)), saved(1, at(2026, 4, 22, 18, 0, cairo)),
            now = at(2026, 4, 24, 12, 0, cairo), zone = cairo,
        )
        assertEquals(listOf("اليوم", "أمس", "الأربعاء 22 أبريل"), s.map { it.header })
    }

    @Test fun `yesterday is found around an autumn change`() {
        // Beirut goes back from 00:00 to 23:00 on the night of 2026-10-24: that day has 25 hours.
        val beirut = ZoneId.of("Asia/Beirut")
        val c = arrayOf(saved(2, at(2026, 10, 25, 9, 0, beirut)), saved(1, at(2026, 10, 24, 9, 0, beirut)))
        val onTheDayAfter = sections(*c, now = at(2026, 10, 25, 12, 0, beirut), zone = beirut)
        assertEquals(listOf("اليوم", "أمس"), onTheDayAfter.map { it.header })
        val twoDaysAfter = sections(*c, now = at(2026, 10, 26, 12, 0, beirut), zone = beirut)
        assertEquals(listOf("أمس", "السبت 24 أكتوبر"), twoDaysAfter.map { it.header })
    }

    @Test fun `a row shows the title and the guest language's Arabic name`() {
        val s = sections(saved(2, at(2026, 12, 16, 14, 20), guest = Lang.en, title = "Hello"), saved(1, at(2026, 12, 16, 9, 15)))
        assertEquals(1, s.size)
        assertEquals(
            listOf(HistoryRow(2, "Hello", "الإنجليزية", "14:20"), HistoryRow(1, "مرحبا", "التركية", "09:15")),
            s[0].rows,
        )
    }

    @Test fun `no history has no section`() {
        assertEquals(emptyList(), sections())
    }

    @Test fun `digits are Western and no direction mark is written`() {
        val s = sections(
            saved(5, at(2026, 12, 16, 14, 20)), saved(4, at(2026, 12, 15, 9, 15)), saved(3, at(2026, 11, 29, 23, 59)),
            saved(2, at(2025, 12, 13, 0, 0)), saved(1, at(2019, 2, 8, 10, 7)),
        )
        val all = texts(s) + listOf(
            savedTitle(at(2025, 12, 13, 0, 0), NOW, ISTANBUL, STRINGS),
            savedMeta(LanguagePair(Lang.ar, Lang.en), STRINGS),
        )
        assertEquals(22, all.size)
        for (text in all) assertEquals(emptyList(), foreignChars(text), text)
        assertEquals(listOf("اليوم", "أمس", "الأحد 29 نوفمبر", "13 ديسمبر 2025", "8 فبراير 2019"), s.map { it.header })
    }

    @Test fun `historyDay writes the day as the headers do`() {
        assertEquals("اليوم", historyDay(at(2026, 12, 16, 0, 0), NOW, ISTANBUL, STRINGS))
        assertEquals("أمس", historyDay(at(2026, 12, 15, 23, 59), NOW, ISTANBUL, STRINGS))
        assertEquals("الأحد 13 ديسمبر", historyDay(at(2026, 12, 13, 12, 30), NOW, ISTANBUL, STRINGS))
    }

    // --- the saved conversation's bar ---

    @Test fun `the title is the day text and the time`() {
        assertEquals("اليوم · 14:20", savedTitle(at(2026, 12, 16, 14, 20), NOW, ISTANBUL, STRINGS))
        assertEquals("الأحد 13 ديسمبر · 12:30", savedTitle(at(2026, 12, 13, 12, 30), NOW, ISTANBUL, STRINGS))
        assertEquals("أمس · 09:05", savedTitle(at(2026, 12, 15, 9, 5), NOW, ISTANBUL, STRINGS))
        assertEquals("13 ديسمبر 2025 · 12:30", savedTitle(at(2025, 12, 13, 12, 30), NOW, ISTANBUL, STRINGS))
    }

    @Test fun `the separator is a spaced middle dot`() {
        val title = savedTitle(at(2026, 12, 16, 14, 20), NOW, ISTANBUL, STRINGS)
        assertTrue(title.contains('\u00B7'))
        assertEquals("اليوم" + " \u00B7 " + "14:20", title)
    }

    @Test fun `the meta line names both languages, mine first`() {
        assertEquals("العربية · التركية", savedMeta(LanguagePair(Lang.ar, Lang.tr), STRINGS))
        assertEquals("العربية · الإنجليزية", savedMeta(LanguagePair(Lang.ar, Lang.en), STRINGS))
    }

    // --- copy and share ---

    @Test fun `each exchange gives source, translation and an empty line`() {
        val exchanges = rentDialogue()
        assertEquals(4, exchanges.size)
        val text = savedCopyText(exchanges)
        assertTrue(text.startsWith("مرحبا، البيت لسّا للإيجار؟\nMerhaba, ev hâlâ kiralık mı?\n\n"))
        assertEquals(
            "مرحبا، البيت لسّا للإيجار؟\nMerhaba, ev hâlâ kiralık mı?\n\n" +
                "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.\nنعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.\n\n" +
                "ممكن أشوفه اليوم بعد العصر؟\nBugün ikindiden sonra görebilir miyim?\n\n" +
                "Tabii, beşte olur mu?\nطبعاً، هل الساعة الخامسة مناسبة لك؟\n\n",
            text,
        )
    }

    @Test fun `an exchange without translation gives its source and the empty line`() {
        val text = savedCopyText(listOf(SavedExchange(Who.me, "مرحبا", ""), SavedExchange(Who.guest, "Merhaba", "مرحبا")))
        assertEquals("مرحبا\n\nMerhaba\nمرحبا\n\n", text)
    }

    @Test fun `the stored text is copied as it is`() {
        val text = savedCopyText(listOf(SavedExchange(Who.guest, "Numaram 0532 555 12 34", "رقمي 0532 555 12 34")))
        assertEquals("Numaram 0532 555 12 34\nرقمي 0532 555 12 34\n\n", text)
        assertTrue(text.none { it.code in setOf(0x2066, 0x2069, 0x00A0) })
    }

    @Test fun `no exchange gives no text`() {
        assertEquals("", savedCopyText(emptyList()))
    }
}
