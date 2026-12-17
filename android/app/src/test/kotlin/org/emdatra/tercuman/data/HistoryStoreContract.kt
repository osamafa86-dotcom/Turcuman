package org.emdatra.tercuman.data

import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.Who
import org.junit.Test

private val AR_TR = LanguagePair(Lang.ar, Lang.tr)
private val AR_EN = LanguagePair(Lang.ar, Lang.en)

/** The four exchanges of `rent-dialogue`, as the conversation saves them. */
private val RENT_DIALOGUE = listOf(
    SavedExchange(Who.me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?"),
    SavedExchange(Who.guest, "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
    SavedExchange(Who.me, "ممكن أشوفه اليوم بعد العصر؟", "Bugün ikindiden sonra görebilir miyim?"),
    SavedExchange(Who.guest, "Tabii, beşte olur mu?", "طبعاً، هل الساعة الخامسة مناسبة لك؟"),
)

/**
 * The contract of [HistoryStore] (iOS ruling I33 and the `HistoryStore` doc comment), run against each store: the
 * Swift core's `MemoryHistoryStoreTests` ported one for one, then the cases of the plan's brief and of the notes.
 */
abstract class HistoryStoreContract {
    /** A new, empty store. */
    abstract fun store(): HistoryStore

    private fun test(body: suspend HistoryStore.() -> Unit) = runBlocking { store().body() }

    private suspend fun HistoryStore.ids(query: String = "") = list(query).first().map { it.id }

    private suspend fun HistoryStore.saveOne(startedAt: Long, source: String, target: String, pair: LanguagePair = AR_TR) =
        save(null, startedAt, pair, listOf(SavedExchange(Who.me, source, target)))

    // --- ported from the iPhone core ---

    @Test
    fun `save with no id inserts and returns a new id, save with an id replaces that conversation`() = test {
        val a = save(null, 10, AR_TR, listOf(SavedExchange(Who.me, "مرحبا", "Merhaba")))
        val b = save(null, 20, AR_EN, listOf(SavedExchange(Who.guest, "Hi", "أهلا")))
        assertTrue(a != b)
        val replaced = save(a, 10, AR_TR, listOf(SavedExchange(Who.me, "مرحبا", "Merhaba"), SavedExchange(Who.guest, "Evet", "نعم")))
        assertEquals(a, replaced)
        assertEquals(SavedConversation(a, 10, Lang.ar, Lang.tr, "مرحبا", 2), conversation(a))
        assertEquals(listOf("مرحبا", "Evet"), exchanges(a).map { it.source })
        assertEquals(listOf(b, a), ids(), "newest first")
    }

    @Test
    fun `a save under an id that is not there writes nothing and answers that id`() = test {
        assertEquals(7L, save(7, 1, AR_TR, listOf(SavedExchange(Who.me, "a", "b"))))
        assertEquals(emptyList(), ids())
        assertNull(conversation(7))
        val a = saveOne(2, "c", "d")
        delete(a)
        assertEquals(a, save(a, 2, AR_TR, listOf(SavedExchange(Who.me, "c", "d"))))
        assertNull(conversation(a), "a deleted conversation is never created again")
        assertEquals(emptyList(), exchanges(a))
        val b = save(null, 3, AR_TR, emptyList())
        assertTrue(b != a, "ids are not reused")
    }

    @Test
    fun `list matches source and target by the search rules, delete and delete all remove`() = test {
        val a = saveOne(1, "أهلا", "KİRALIK")
        val b = save(null, 2, AR_TR, listOf(SavedExchange(Who.guest, "Evet", "نعم")))
        assertEquals(listOf(a), ids("kiralık"), "Turkish case rules, on the target")
        assertEquals(listOf(a), ids("اهلا"), "alef forms, on the source")
        assertEquals(listOf(b, a), ids("  "))
        assertEquals(emptyList(), ids("yok"))
        delete(a)
        assertNull(conversation(a))
        assertEquals(emptyList(), exchanges(a))
        assertEquals(listOf(b), ids())
        deleteAll()
        assertEquals(emptyList(), ids())
    }

    @Test
    fun `the title is the first source line`() = test {
        val id = save(null, 1, AR_TR, emptyList())
        assertEquals("", conversation(id)?.title)
        assertEquals(0, conversation(id)?.count)
    }

    // --- the brief ---

    @Test
    fun `save then list - title is the first source line, count is the number of exchanges`() = test {
        val id = save(null, 1_000, AR_TR, RENT_DIALOGUE)
        assertEquals(listOf(SavedConversation(id, 1_000, Lang.ar, Lang.tr, "مرحبا، البيت لسّا للإيجار؟", 4)), list("").first())
        assertEquals(RENT_DIALOGUE, exchanges(id))
    }

    @Test
    fun `saving again with the same id updates in place`() = test {
        val id = save(null, 1_000, AR_TR, RENT_DIALOGUE.take(1))
        save(id, 1_000, AR_TR, RENT_DIALOGUE)
        val all = list("").first()
        assertEquals(1, all.size)
        assertEquals(4, all.single().count)
        assertEquals(RENT_DIALOGUE, exchanges(id))
    }

    @Test
    fun `search matches Arabic and Turkish text, ignoring Arabic diacritics and case`() = test {
        val id = save(null, 1_000, AR_TR, RENT_DIALOGUE)
        saveOne(2_000, "شكرا", "Teşekkürler")
        assertEquals(listOf(id), ids("ايجار"))
        assertEquals(listOf(id), ids("KİRALIK"))
        assertEquals(listOf(id), ids("kiralik"))
        assertEquals(listOf(id), ids("لسا"), "the shadda is ignored")
    }

    @Test
    fun `delete one, delete all`() = test {
        val a = save(null, 1_000, AR_TR, RENT_DIALOGUE)
        val b = saveOne(2_000, "شكرا", "Teşekkürler")
        val c = saveOne(3_000, "نعم", "Evet")
        delete(b)
        assertEquals(listOf(c, a), ids())
        assertNull(conversation(b))
        assertEquals(emptyList(), exchanges(b), "its exchanges went with it")
        assertEquals(RENT_DIALOGUE, exchanges(a))
        deleteAll()
        assertEquals(emptyList(), ids())
        assertEquals(emptyList(), exchanges(a))
        assertEquals(emptyList(), exchanges(c))
        assertEquals(emptyList(), ids("kiralık"), "no exchange is left to be found")
    }

    // --- the notes ---

    @Test
    fun `kiralik and KIRALIK with a dotted capital both find the Turkish word`() = test {
        val id = saveOne(1, "مرحبا", "Merhaba, ev hâlâ kiralık mı?")
        assertEquals(listOf(id), ids("kiralik"))
        assertEquals(listOf(id), ids("KİRALIK"))
    }

    @Test
    fun `is finds an English Is`() = test {
        val id = saveOne(1, "بعيد؟", "Is it far?", AR_EN)
        assertEquals(listOf(id), ids("is"))
    }

    @Test
    fun `100 percent finds only text that contains 100 percent`() = test {
        val off = saveOne(1, "خصم", "%100 indirim, 100% off")
        saveOne(2, "مئة", "100 lira")
        saveOne(3, "حروف", "abc")
        assertEquals(listOf(off), ids("100%"))
        assertEquals(emptyList(), ids("a_c"), "_ is a character like any other")
        assertEquals(emptyList(), ids("a\\c"), "and so is the backslash")
    }

    @Test
    fun `a number typed with plain spaces finds the stored number`() = test {
        val id = save(null, 1, AR_TR, listOf(SavedExchange(Who.guest, "Numaram 0532 555 12 34", "رقمي 0532 555 12 34")))
        assertEquals(listOf(id), ids("0532 555 12 34"))
    }

    @Test
    fun `a query whose key is empty lists every conversation with an exchange`() = test {
        val a = saveOne(1, "مرحبا", "Merhaba")
        save(null, 2, AR_TR, emptyList())
        assertEquals(listOf(a), ids("\u0640"))
    }

    @Test
    fun `ids are never used again - not after the newest is deleted, not after delete all`() = test {
        val a = saveOne(1, "a", "b")
        val b = saveOne(2, "c", "d")
        delete(b)
        val c = saveOne(3, "e", "f")
        assertTrue(c > b, "the newest's id is not given again")
        deleteAll()
        val d = saveOne(4, "g", "h")
        assertTrue(d > c, "numbering continues after delete all")
        assertTrue(a < b)
    }

    @Test
    fun `conversations that started at the same time are listed newest id first`() = test {
        val a = saveOne(5, "a", "b")
        val b = saveOne(5, "c", "d")
        val c = saveOne(1, "e", "f")
        assertEquals(listOf(b, a, c), ids())
    }
}

class MemoryHistoryStoreTest : HistoryStoreContract() {
    override fun store(): HistoryStore = MemoryHistoryStore()
}
