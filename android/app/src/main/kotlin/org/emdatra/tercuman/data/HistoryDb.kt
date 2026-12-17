package org.emdatra.tercuman.data

import android.content.Context
import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.ForeignKey
import androidx.room.Index
import androidx.room.Insert
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.Transaction
import androidx.room.Update
import kotlinx.coroutines.flow.Flow

/**
 * One saved conversation. `autoGenerate` makes the key `INTEGER PRIMARY KEY AUTOINCREMENT`: SQLite never gives an
 * id again, not even after every row was deleted, so a deleted conversation's id is never reused.
 */
@Entity(tableName = "conversation")
data class ConversationRow(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    /** Milliseconds since the epoch. */
    val startedAt: Long,
    /** `Lang` names. */
    val mine: String,
    val guest: String,
    val title: String,
    val count: Int,
)

/** One exchange of a conversation, at [position] (0, 1, …), with the search keys of its two texts. */
@Entity(
    tableName = "exchange",
    foreignKeys = [
        ForeignKey(entity = ConversationRow::class, parentColumns = ["id"], childColumns = ["conversationId"], onDelete = ForeignKey.CASCADE),
    ],
    indices = [Index("conversationId")],
)
data class ExchangeRow(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val conversationId: Long,
    val position: Int,
    /** A `Who` name. */
    val who: String,
    val source: String,
    val target: String,
    /** `searchKey(source)` and `searchKey(target)`. */
    val sourceKey: String,
    val targetKey: String,
)

@Dao
abstract class HistoryDao {
    @Query("SELECT * FROM conversation ORDER BY startedAt DESC, id DESC")
    abstract fun all(): Flow<List<ConversationRow>>

    /** Conversations with an exchange whose source or target key is `LIKE` [pattern], with `\` as its escape character. */
    @Query(
        """
        SELECT * FROM conversation WHERE EXISTS (
            SELECT 1 FROM exchange WHERE exchange.conversationId = conversation.id
            AND (exchange.sourceKey LIKE :pattern ESCAPE '\' OR exchange.targetKey LIKE :pattern ESCAPE '\')
        )
        ORDER BY startedAt DESC, id DESC
        """,
    )
    abstract fun search(pattern: String): Flow<List<ConversationRow>>

    @Query("SELECT * FROM conversation WHERE id = :id")
    abstract suspend fun conversation(id: Long): ConversationRow?

    @Query("SELECT * FROM exchange WHERE conversationId = :id ORDER BY position")
    abstract suspend fun exchanges(id: Long): List<ExchangeRow>

    @Insert
    protected abstract suspend fun insert(row: ConversationRow): Long

    @Update
    protected abstract suspend fun update(row: ConversationRow)

    @Insert
    protected abstract suspend fun insertExchanges(rows: List<ExchangeRow>)

    @Query("DELETE FROM exchange WHERE conversationId = :id")
    protected abstract suspend fun deleteExchanges(id: Long)

    @Query("DELETE FROM conversation WHERE id = :id")
    protected abstract suspend fun deleteConversation(id: Long)

    @Query("DELETE FROM exchange")
    protected abstract suspend fun deleteAllExchanges()

    @Query("DELETE FROM conversation")
    protected abstract suspend fun deleteAllConversations()

    /**
     * Inserts [row] as a new conversation (when [id] is null) or replaces conversation [id], with [exchanges] in
     * place of the ones it had; returns its id. When there is no conversation [id], writes nothing and returns [id].
     */
    @Transaction
    open suspend fun save(id: Long?, row: ConversationRow, exchanges: List<ExchangeRow>): Long {
        val key = if (id == null) {
            insert(row.copy(id = 0))
        } else {
            if (conversation(id) == null) return id
            update(row.copy(id = id))
            deleteExchanges(id)
            id
        }
        insertExchanges(exchanges.map { it.copy(id = 0, conversationId = key) })
        return key
    }

    /** The exchanges are deleted by name, not left to the foreign key's cascade. */
    @Transaction
    open suspend fun delete(id: Long) {
        deleteExchanges(id)
        deleteConversation(id)
    }

    @Transaction
    open suspend fun deleteAll() {
        deleteAllExchanges()
        deleteAllConversations()
    }
}

/** The saved conversations on the phone (spec §5 "History"); version 1, its schema in `android/app/schemas/`. */
@Database(entities = [ConversationRow::class, ExchangeRow::class], version = 1, exportSchema = true)
abstract class HistoryDb : RoomDatabase() {
    abstract fun dao(): HistoryDao

    companion object {
        /** The app's database file, `history.db`. */
        fun open(context: Context): HistoryDb =
            Room.databaseBuilder(context.applicationContext, HistoryDb::class.java, "history.db").build()
    }
}
