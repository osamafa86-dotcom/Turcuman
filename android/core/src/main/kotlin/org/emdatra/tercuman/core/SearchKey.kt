package org.emdatra.tercuman.core

import java.text.Normalizer
import java.util.Locale

private val TURKISH: Locale = Locale.forLanguageTag("tr")

/**
 * The form in which history text and queries are compared (spec §5 "History"), step for step as the iPhone's
 * `searchKey`: canonical composition (NFC) first; Arabic diacritics (U+064B–U+065F, U+0670) and tatweel removed and
 * the alef forms `أ إ آ ٱ` folded to a bare alef; lower-cased with Turkish rules; then the combining dot above
 * (U+0307) removed and the dotless `ı` written as `i`, so that dotted and dotless i are one letter.
 */
fun searchKey(text: String): String {
    val composed = Normalizer.normalize(text, Normalizer.Form.NFC)
    val folded = StringBuilder(composed.length)
    for (c in composed) {
        when (c.code) {
            in 0x064B..0x065F, 0x0670, 0x0640 -> Unit // Arabic diacritics and tatweel
            0x0623, 0x0625, 0x0622, 0x0671 -> folded.append('\u0627') // alef forms -> bare alef
            else -> folded.append(c)
        }
    }
    val lowered = folded.toString().lowercase(TURKISH)
    val result = StringBuilder(lowered.length)
    for (c in lowered) {
        when (c.code) {
            0x0307 -> Unit // combining dot above
            0x0131 -> result.append('i') // dotless i
            else -> result.append(c)
        }
    }
    return result.toString()
}

/** Whether [query] finds [text]. A blank query finds everything, and so does one whose key is empty (a lone mark). */
fun matches(query: String, text: String): Boolean {
    val trimmed = query.trim()
    if (trimmed.isEmpty()) return true
    val key = searchKey(trimmed)
    if (key.isEmpty()) return true // the empty string is in every text
    return searchKey(text).contains(key)
}
