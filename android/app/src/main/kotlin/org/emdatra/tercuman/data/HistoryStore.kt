package org.emdatra.tercuman.data

import kotlinx.coroutines.flow.Flow
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.SavedExchange

/**
 * Saved conversations (spec §5 "History"). The app keeps them on the phone with Room ([HistoryRepository]); the
 * tests use a store in memory with the same contract.
 */
interface HistoryStore {
    /**
     * Newest first (by start, then by id); a blank query lists everything, otherwise the conversations with an
     * exchange whose source or target text matches it by the spec's rules (`org.emdatra.tercuman.core.matches`).
     */
    fun list(query: String): Flow<List<SavedConversation>>

    suspend fun conversation(id: Long): SavedConversation?

    /** In the order they were saved; empty for a conversation that is not there. */
    suspend fun exchanges(id: Long): List<SavedExchange>

    /**
     * Inserts a new conversation (when [id] is null) and returns its new id, or replaces conversation [id] and
     * returns [id]. When the store has no conversation [id] (it was deleted), nothing is written and [id] is
     * returned: a deleted conversation is never created again, and ids are never used again, not even after
     * [deleteAll].
     */
    suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long

    /** Deletes conversation [id] and its exchanges. */
    suspend fun delete(id: Long)

    suspend fun deleteAll()
}
