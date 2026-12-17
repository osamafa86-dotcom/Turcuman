package org.emdatra.tercuman.data

import android.content.Context
import androidx.room.Room
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** The [HistoryStore] contract on Room, with an in-memory database (Robolectric). */
@RunWith(RobolectricTestRunner::class)
class HistoryRepositoryTest : HistoryStoreContract() {
    private val dbs = mutableListOf<HistoryDb>()

    override fun store(): HistoryStore {
        val db = Room.inMemoryDatabaseBuilder(ApplicationProvider.getApplicationContext<Context>(), HistoryDb::class.java).build()
        dbs += db
        return HistoryRepository(db)
    }

    @After fun closeDatabases() = dbs.forEach { it.close() }
}
