package org.emdatra.tercuman.data

import kotlinx.coroutines.flow.Flow
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.Who

/** One saved conversation as the history list shows it; [title] is its first source line. */
data class SavedConversation(val id: Long, val startedAt: Long, val mine: Lang, val guest: Lang, val title: String, val count: Int)

/** One utterance of a saved conversation: who said it, what was heard and its translation. */
data class SavedExchange(val who: Who, val source: String, val target: String)

/** Saved conversations (spec §5 "History"); Room-backed from Task 13, [MemoryHistoryStore] until then and in tests. */
interface HistoryStore {
    fun list(query: String): Flow<List<SavedConversation>>

    suspend fun conversation(id: Long): SavedConversation?

    suspend fun exchanges(id: Long): List<SavedExchange>

    /** Inserts (when [id] is null) or replaces conversation [id]; returns its id. */
    suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long

    suspend fun delete(id: Long)

    suspend fun deleteAll()
}
