package org.emdatra.tercuman.data

import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import java.io.File
import java.util.UUID
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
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

/** Under Robolectric because DataStore's Android build is the one on this module's class path. */
@RunWith(RobolectricTestRunner::class)
class DataStoreSettingsStoreTest {
    @get:Rule val folder = TemporaryFolder()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val store by lazy {
        DataStoreSettingsStore(
            PreferenceDataStoreFactory.create(scope = scope, produceFile = { File(folder.root, "settings.preferences_pb") }),
        )
    }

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
}
