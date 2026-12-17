package org.emdatra.tercuman.data

import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedConversation
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.core.searchKey

/**
 * The [HistoryStore] of the app, on Room. Each exchange keeps the search keys of its texts
 * (`org.emdatra.tercuman.core.searchKey`); a query's key is looked for in them with `LIKE`, its `%`, `_` and `\`
 * escaped, so it finds what `matches` finds.
 */
class HistoryRepository(db: HistoryDb) : HistoryStore {
    private val dao = db.dao()

    override fun list(query: String): Flow<List<SavedConversation>> {
        val trimmed = query.trim()
        val rows = if (trimmed.isEmpty()) dao.all() else dao.search(containsPattern(searchKey(trimmed)))
        return rows.map { list -> list.map(::saved) }
    }

    override suspend fun conversation(id: Long): SavedConversation? = dao.conversation(id)?.let(::saved)

    override suspend fun exchanges(id: Long): List<SavedExchange> =
        dao.exchanges(id).map { SavedExchange(Who.valueOf(it.who), it.source, it.target) }

    override suspend fun save(id: Long?, startedAt: Long, pair: LanguagePair, exchanges: List<SavedExchange>): Long {
        val row = ConversationRow(
            startedAt = startedAt, mine = pair.mine.name, guest = pair.guest.name,
            title = exchanges.firstOrNull()?.source.orEmpty(), count = exchanges.size,
        )
        val rows = exchanges.mapIndexed { i, e ->
            ExchangeRow(
                conversationId = 0, position = i, who = e.who.name, source = e.source, target = e.target,
                sourceKey = searchKey(e.source), targetKey = searchKey(e.target),
            )
        }
        return dao.save(id, row, rows)
    }

    override suspend fun delete(id: Long) = dao.delete(id)

    override suspend fun deleteAll() = dao.deleteAll()

    internal companion object {
        /** A `LIKE` pattern (escape character `\`) that matches any text containing [key] as it is. */
        fun containsPattern(key: String): String =
            "%" + key.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"

        fun saved(row: ConversationRow) = SavedConversation(
            id = row.id, startedAt = row.startedAt, mine = Lang.valueOf(row.mine), guest = Lang.valueOf(row.guest),
            title = row.title, count = row.count,
        )
    }
}
