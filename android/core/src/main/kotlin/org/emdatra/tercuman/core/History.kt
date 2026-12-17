package org.emdatra.tercuman.core

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.TemporalAccessor
import java.util.Locale

// Saved conversations and the texts the history screens show (spec §5 "History"; iOS rulings I35, I36).

/**
 * One saved conversation as the history list shows it; [title] is its first source line. [startedAt] is in
 * milliseconds since the epoch.
 */
data class SavedConversation(val id: Long, val startedAt: Long, val mine: Lang, val guest: Lang, val title: String, val count: Int)

/** One utterance of a saved conversation: who said it, what was heard and its translation. */
data class SavedExchange(val who: Who, val source: String, val target: String)

/** One row of the history list. */
data class HistoryRow(
    /** The saved conversation's id. */
    val id: Long,
    /** Its first source line. */
    val title: String,
    /** The guest language's Arabic name. */
    val meta: String,
    /** The start's time of day, `HH:mm`. */
    val time: String,
)

/** The rows of one day under their header, newest first. */
data class HistorySection(
    /** `history.today`, `history.yesterday` or the date (see [historyDay]); one per day, so it identifies the section. */
    val header: String,
    val rows: List<HistoryRow>,
)

/**
 * The history list by day: [conversations] (newest first, as the store lists them) under one header per day, in
 * that order; a day without a conversation has no section. The day is counted in [zone] (the phone's).
 */
fun historySections(conversations: List<SavedConversation>, now: Long, zone: ZoneId, strings: Strings): List<HistorySection> {
    val text = DateText(zone)
    val rows = LinkedHashMap<LocalDate, MutableList<HistoryRow>>()
    for (c in conversations) {
        rows.getOrPut(text.dayOf(c.startedAt)) { mutableListOf() } += HistoryRow(
            id = c.id, title = c.title, meta = strings.languageName(c.guest, Lang.ar), time = text.time(c.startedAt),
        )
    }
    return rows.map { (day, list) -> HistorySection(text.day(day, now, strings), list) }
}

/**
 * The day of [date] as the history's headers write it: `history.today`, `history.yesterday`, the weekday, day and
 * month for another day of the year of [now] (`الأحد 13 ديسمبر`), or the day, month and year (`13 ديسمبر 2025`).
 * Gregorian, the Arabic month names and Western digits, whatever the phone's region and calendar.
 */
fun historyDay(date: Long, now: Long, zone: ZoneId, strings: Strings): String {
    val text = DateText(zone)
    return text.day(text.dayOf(date), now, strings)
}

/** The saved conversation's title: its day as the history header writes it, ` · ` and its start time (`اليوم · 14:20`). */
fun savedTitle(startedAt: Long, now: Long, zone: ZoneId, strings: Strings): String =
    historyDay(startedAt, now, zone, strings) + SEPARATOR + DateText(zone).time(startedAt)

/** The saved conversation's meta line: the two languages' Arabic names, mine first (`العربية · التركية`). */
fun savedMeta(pair: LanguagePair, strings: Strings): String =
    strings.languageName(pair.mine, Lang.ar) + SEPARATOR + strings.languageName(pair.guest, Lang.ar)

/**
 * What `saved.copy` puts on the clipboard and the share button offers: for each exchange its source line, its
 * translation line and an empty line, each ending with a newline; an exchange without translation gives its source
 * line and the empty line. The stored texts, never the drawn ones.
 */
fun savedCopyText(exchanges: List<SavedExchange>): String =
    exchanges.joinToString("") { e -> if (e.target.isEmpty()) "${e.source}\n\n" else "${e.source}\n${e.target}\n\n" }

/** A space, a middle dot and a space. */
private const val SEPARATOR = " \u00B7 "

private val ARABIC: Locale = Locale.forLanguageTag("ar")

/** Direction marks a platform may put in Arabic dates: LRM, RLM and the Arabic letter mark. */
private val MARKS = setOf('\u200E', '\u200F', '\u061C')

/**
 * Dates in Arabic with Western digits on the Gregorian (ISO) calendar, with explicit patterns. `DateTimeFormatter`
 * writes ASCII digits unless it is given another decimal style.
 */
private class DateText(private val zone: ZoneId) {
    private fun at(millis: Long): ZonedDateTime = Instant.ofEpochMilli(millis).atZone(zone)

    fun dayOf(millis: Long): LocalDate = at(millis).toLocalDate()

    /** A calendar day, not an instant: a day whose midnight a clock change skipped is still one day. */
    fun day(day: LocalDate, now: Long, strings: Strings): String {
        val today = dayOf(now)
        if (day == today) return strings.get("history.today", Lang.ar)
        if (day == today.minusDays(1)) return strings.get("history.yesterday", Lang.ar)
        return format(day, if (day.year == today.year) "EEEE d MMMM" else "d MMMM y")
    }

    fun time(millis: Long): String = format(at(millis), "HH:mm")

    private fun format(value: TemporalAccessor, pattern: String): String =
        DateTimeFormatter.ofPattern(pattern, ARABIC).format(value).filterNot { it in MARKS }
}
