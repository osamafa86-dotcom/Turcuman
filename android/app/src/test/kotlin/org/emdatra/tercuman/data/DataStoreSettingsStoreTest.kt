package org.emdatra.tercuman.data

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.Voice
import org.junit.After
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** A preferences store whose every read and write fails, as a settings file the app cannot read does. */
private class UnreadableStore : DataStore<Preferences> {
    override val data: Flow<Preferences> = flow { throw IOException("Permission denied") }

    override suspend fun updateData(transform: suspend (t: Preferences) -> Preferences): Preferences =
        throw IOException("Permission denied")
}

/** [inner], whose writes fail while [failing] is set, as on a full disk. */
private class FailingWrites(private val inner: DataStore<Preferences>) : DataStore<Preferences> by inner {
    @Volatile var failing = false

    override suspend fun updateData(transform: suspend (t: Preferences) -> Preferences): Preferences =
        if (failing) throw IOException("No space left on device") else inner.updateData(transform)
}

/** Under Robolectric because DataStore's Android build is the one on this module's class path. */
@RunWith(RobolectricTestRunner::class)
class DataStoreSettingsStoreTest {
    @get:Rule val folder = TemporaryFolder()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val file get() = File(folder.root, "settings.preferences_pb")

    /** The preferences as the app makes them ([settingsDataStore]). */
    private val preferences by lazy { settingsDataStore(scope) { file } }

    private val store by lazy { DataStoreSettingsStore(preferences) }

    @After fun tearDown() = scope.cancel()

    @Test
    fun `settings start at the defaults and keep what is written`() = runBlocking {
        assertEquals(Settings(), store.settings.first())
        val changed = Settings(
            speak = false, voice = Voice.clear, rate = 1.15, mode = ListenMode.ptt, guest = Lang.en,
            layoutHandheld = true, saveHistory = false, onboarded = true,
        )
        store.update { changed }
        assertEquals(changed, store.settings.first())
    }

    @Test
    fun `the install id is a version 4 UUID, made once and kept, and there before the first settings`() = runBlocking {
        assertFailsWith<IllegalStateException> { store.installId }
        store.settings.first()
        val id = store.installId
        val uuid = UUID.fromString(id)
        assertEquals(4, uuid.version())
        assertEquals(2, uuid.variant())
        assertEquals(id, store.ensureInstallId())
        store.update { it.copy(guest = Lang.en) }
        store.settings.first()
        assertEquals(id, store.installId)
    }

    @Test
    fun `a stored rate reads as the nearest one the engine takes, and one that is not a positive number as the default`() = runBlocking {
        for ((stored, read) in listOf(1.1 to 1.15, 0.9 to 0.85, 1.0 to 1.0, 1.075 to 1.0, Double.NaN to 1.0, -2.0 to 1.0, 0.0 to 1.0)) {
            store.update { it.copy(rate = stored) }
            assertEquals(read, store.settings.first().rate, "$stored")
        }
    }

    // --- a settings file that cannot be read or written (review I2) ---

    @Test
    fun `a corrupt settings file at start reads as the defaults and is replaced by the next write`() = runBlocking {
        file.writeBytes("not a preferences file".toByteArray())
        assertEquals(Settings(), store.settings.first())
        UUID.fromString(store.installId)
        store.update { it.copy(guest = Lang.en) }
        assertEquals(Settings(guest = Lang.en), store.settings.first())
    }

    @Test
    fun `a settings file that cannot be read gives the defaults and one install id, and a write changes nothing`() = runBlocking {
        val unreadable = DataStoreSettingsStore(UnreadableStore())
        assertEquals(Settings(), unreadable.settings.first())
        val id = unreadable.installId
        assertEquals(4, UUID.fromString(id).version())
        unreadable.update { it.copy(guest = Lang.en) }
        assertEquals(Settings(), unreadable.settings.first())
        assertEquals(id, unreadable.installId, "the same id for as long as the process runs")
    }

    @Test
    fun `a write that fails leaves the settings as they were and throws nothing`() = runBlocking {
        val failing = FailingWrites(preferences)
        val onFullDisk = DataStoreSettingsStore(failing)
        onFullDisk.settings.first()
        onFullDisk.update { it.copy(guest = Lang.en) }
        failing.failing = true
        onFullDisk.update { it.copy(guest = Lang.tr, speak = false) }
        assertEquals(Settings(guest = Lang.en), onFullDisk.settings.first())
    }
}
