package org.emdatra.tercuman.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Ported one for one from the iPhone core's `SearchKeyTests`, so the two phones find the same conversations. */
class SearchKeyTest {
    private val texts = listOf(
        "Merhaba, ev hâlâ kiralık mı?",
        "Is it far?",
        "this",
        "مرحبا، البيت لسّا للإيجار؟",
        "\u0645\u064E\u0631\u0652\u062D\u064E\u0628\u0640\u0640\u0640\u0627\u064B",
        "مرحبا",
        "%100 indirim, 100% off",
        "100 lira",
        "abc",
        "Numaram 0532 555 12 34.",
        "İstanbul",
        "ISPARTA",
        "",
    )

    @Test fun `turkish queries find kiralik`() {
        for (query in listOf("kiralik", "KİRALIK", "KIRALIK", "kiralık")) {
            assertTrue(matches(query, "Merhaba, ev hâlâ kiralık mı?"), query)
        }
    }

    @Test fun `dotted and dotless i are one`() {
        assertTrue(matches("is", "Is it far?"))
        assertTrue(matches("IS", "this"))
    }

    @Test fun `arabic alef forms find ijar`() {
        for (query in listOf("ايجار", "إيجار", "أيجار")) assertTrue(matches(query, "مرحبا، البيت لسّا للإيجار؟"), query)
    }

    @Test fun `diacritics and tatweel are ignored both ways`() {
        val marked = "\u0645\u064E\u0631\u0652\u062D\u064E\u0628\u0640\u0640\u0640\u0627\u064B"
        assertTrue(matches("مرحبا", marked))
        assertTrue(matches(marked, "مرحبا"))
    }

    @Test fun `marks are removed`() {
        for (mark in listOf("\u064B", "\u0652", "\u0670", "\u0640")) {
            val key = searchKey("a" + mark + "b")
            assertEquals("ab", key)
            assertFalse(key.contains(mark))
        }
    }

    @Test fun `a blank query finds everything`() {
        for (query in listOf("", "   ", "\t")) {
            assertTrue(matches(query, "anything"))
            assertTrue(matches(query, ""))
        }
    }

    @Test fun `query characters have no special meaning`() {
        assertTrue(matches("100%", "%100 indirim, 100% off"))
        assertFalse(matches("100%", "100 lira"))
        assertFalse(matches("a_c", "abc"))
    }

    @Test fun `spaced digits are found`() {
        assertTrue(matches("0532 555 12 34", "Numaram 0532 555 12 34."))
    }

    @Test fun `the search key is idempotent`() {
        for (text in texts) assertEquals(searchKey(text), searchKey(searchKey(text)), text)
    }

    @Test fun `turkish dotted capital and dotless capital`() {
        val key = searchKey("İstanbul")
        assertEquals("istanbul", key)
        assertFalse(key.contains('\u0307'))
        assertEquals("isparta", searchKey("ISPARTA"))
    }

    @Test fun `a query with an empty key finds everything`() {
        for (query in listOf("\u0640", "\u064E", "\u0307", " \u0640 ")) {
            assertTrue(matches(query, "abc"), query)
            assertTrue(matches(query, ""), query)
        }
    }

    @Test fun `composed and decomposed letters are one`() {
        assertTrue(matches("\u015F", "s\u0327eker"))
        assertTrue(matches("s\u0327", "\u015Feker"))
        assertEquals(searchKey("\u00E2"), searchKey("a\u0302"))
        for (text in listOf("s\u0327eker", "a\u0302", "\u0627\u0653")) assertEquals(searchKey(text), searchKey(searchKey(text)))
    }

    @Test fun `i variants end as plain i`() {
        assertEquals("i", searchKey("I\u0307"))
        assertEquals("i", searchKey("\u0131"))
    }

    @Test fun `unrelated texts are not found`() {
        assertFalse(matches("ايجار", "مرحبا"))
        assertFalse(matches("dag", "da\u011F"))
    }
}
