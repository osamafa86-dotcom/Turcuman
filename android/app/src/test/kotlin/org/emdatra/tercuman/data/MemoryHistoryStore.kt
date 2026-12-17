package org.emdatra.tercuman.data

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.matches

/** A [HistoryStore] that lives as long as the process, with the same contract as [HistoryRepository]; the tests' store. */
class MemoryHistoryStore : HistoryStore {
    private class Entry(val conversation: SavedConversation, val exchanges: List<SavedExchange>)

    private val entries = MutableStateFlow<Map<Long, Entry>>(emptyMap())
    private var nextId = 1L

    override fun list(query: String): Flow<List<SavedConversation>> = entries.map { all ->
        all.values
            .filter { e -> query.isBlank() || e.exchanges.any { matches(query, it.source) || matches(query, it.target) } }
            .map { it.conversation }
            .sortedWith(compareByDescending<SavedConversation> { it.startedAt }.thenByDescending { it.id })
    }

    override suspend fun conversation(id: Long): SavedConversation? = entries.value[id]?.conversation

    override suspend fun exchanges(id: Long): List<SavedExchange> = entries.value[id]?.exchanges.orEmpty()

    override suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long {
        if (id != null && id !in entries.value) return id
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
