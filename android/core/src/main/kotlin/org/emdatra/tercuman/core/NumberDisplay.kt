package org.emdatra.tercuman.core

/** A line as it is drawn: [text] with grouped numbers wrapped, [flags] moved to match. */
data class DisplayText(val text: String, val flags: List<Flag>)

private const val LTR_ISOLATE = '\u2066'
private const val POP_ISOLATE = '\u2069'

private const val GROUP = "(?:\\([0-9]+\\)|[0-9]+(?:[.,:/][0-9]+)*)"
private val NUMBER = Regex("\\+?$GROUP(?:[ -]?$GROUP)*")

/** A candidate is wrapped when it begins with `+`, or has a space, a bracket, or two or more hyphens. */
private fun MatchResult.isGrouped(): Boolean {
    val v = value
    return v.startsWith('+') || ' ' in v || '(' in v || v.count { it == '-' } >= 2
}

/**
 * The line as it is drawn (design/number-display.json): each number written in groups (a phone number, a date
 * with hyphens, an amount with a space) is wrapped in U+2066 … U+2069 so that it reads left to right inside a
 * right-to-left line, and [flags] move with the characters they covered. A flag that is empty or lies outside
 * [text] is left out. Offsets count UTF-16 code units. For drawing only: the stored text stays the original.
 */
fun displayText(text: String, flags: List<Flag> = emptyList()): DisplayText {
    val spans = NUMBER.findAll(text).filter { it.isGrouped() }.map { it.range.first until it.range.last + 1 }.toList()
    val out = StringBuilder()
    var last = 0
    for (s in spans) {
        out.append(text, last, s.first).append(LTR_ISOLATE).append(text, s.first, s.last + 1).append(POP_ISOLATE)
        last = s.last + 1
    }
    out.append(text, last, text.length)

    // Where character [i] of the original lands: two marks per wrapped number before it, and the opening mark
    // of the number it sits in.
    fun newIndex(i: Int): Int {
        var shift = 0
        for (s in spans) {
            if (s.last < i) shift += 2 else if (s.first <= i) shift += 1
        }
        return i + shift
    }
    val movedFlags = flags
        .filter { it.start >= 0 && it.start < it.end && it.end <= text.length }
        .map { it.copy(start = newIndex(it.start), end = newIndex(it.end - 1) + 1) }
    return DisplayText(out.toString(), movedFlags)
}
