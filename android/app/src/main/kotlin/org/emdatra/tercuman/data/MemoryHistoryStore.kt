package org.emdatra.tercuman.data

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import org.emdatra.tercuman.core.LanguagePair

/**
 * A [HistoryStore] that lives as long as the process: the app's store until Task 13 adds Room, and the tests'.
 * Search here is a plain case-insensitive match on source and target; the spec's full rules come with Room.
 */
class MemoryHistoryStore : HistoryStore {
    private class Entry(val conversation: SavedConversation, val exchanges: List<SavedExchange>)

    private val entries = MutableStateFlow<Map<Long, Entry>>(emptyMap())
    private var nextId = 1L

    override fun list(query: String): Flow<List<SavedConversation>> = entries.map { all ->
        all.values
            .filter { e -> query.isBlank() || e.exchanges.any { it.source.contains(query, true) || it.target.contains(query, true) } }
            .map { it.conversation }
            .sortedByDescending { it.startedAt }
    }

    override suspend fun conversation(id: Long): SavedConversation? = entries.value[id]?.conversation

    override suspend fun exchanges(id: Long): List<SavedExchange> = entries.value[id]?.exchanges.orEmpty()

    override suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long {
        val key = id ?: nextId
        nextId = maxOf(nextId, key + 1)
        val conversation = SavedConversation(
            id = key, startedAt = startedAt, mine = pair.mine, guest = pair.guest,
            title = exchanges.firstOrNull()?.source.orEmpty(), count = exchanges.size,
        )
        entries.update { it + (key to Entry(conversation, exchanges)) }
        return key
    }

    override suspend fun delete(id: Long) = entries.update { it - id }

    override suspend fun deleteAll() = entries.update { emptyMap() }
}
