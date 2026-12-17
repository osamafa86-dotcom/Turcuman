package org.emdatra.tercuman.data

import androidx.datastore.core.DataStore
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.MutablePreferences
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.doublePreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.stringPreferencesKey
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.SpeechRate
import org.emdatra.tercuman.core.Voice

/** The user's choices; `mine` is always Arabic, so only the guest language is kept. */
data class Settings(
    val speak: Boolean = true,
    val voice: Voice = Voice.calm,
    val rate: Double = SpeechRate.DEFAULT,
    val mode: ListenMode = ListenMode.auto,
    val guest: Lang = Lang.tr,
    val layoutHandheld: Boolean = false,
    val saveHistory: Boolean = true,
    val onboarded: Boolean = false,
)

/**
 * Where [Settings] live; [DataStoreSettingsStore] in the app, a memory store in tests. Neither call fails because
 * the stored file cannot be read or written, so no caller needs a handler of its own.
 */
interface SettingsStore {
    /** The settings, then each change; the defaults when the stored ones cannot be read. */
    val settings: Flow<Settings>

    /** Stores `f` of the current settings; when that cannot be written, the settings stay as they were. */
    suspend fun update(f: (Settings) -> Settings)
}

/**
 * The preferences file of [DataStoreSettingsStore], at [file]. A file that cannot be parsed is replaced by empty
 * preferences, so every setting reads as its default and a new install id is made, instead of every read failing at
 * every launch until the user clears the app's data (which would take the history with it).
 */
fun settingsDataStore(scope: CoroutineScope = CoroutineScope(Dispatchers.IO + SupervisorJob()), file: () -> File): DataStore<Preferences> =
    PreferenceDataStoreFactory.create(
        corruptionHandler = ReplaceFileCorruptionHandler { emptyPreferences() },
        scope = scope,
        produceFile = file,
    )

/**
 * [Settings] and the install id in one preferences [DataStore].
 *
 * The install id (`X-Install-Id`) is a random version 4 UUID, created once and kept. It exists before [settings]
 * gives its first value, so whoever waits for that value (the conversation view-model starts no session before it)
 * can read [installId].
 *
 * A file that cannot be read gives the defaults, as the iPhone's settings do; a write that cannot be made is dropped
 * and the settings stay as they were (nothing is shown: review I2). When no install id can be kept, one made for
 * this process is used for as long as it runs.
 */
class DataStoreSettingsStore(private val store: DataStore<Preferences>) : SettingsStore {
    @Volatile private var id: String? = null

    /** The install id; read only after [settings] has given a value. */
    val installId: String
        get() = checkNotNull(id) { "the install id is read before the first settings" }

    /** The stored preferences; none (so the defaults) when the file cannot be read. */
    private val data: Flow<Preferences> = store.data.catch { if (it is IOException) emit(emptyPreferences()) else throw it }

    override val settings: Flow<Settings> = flow {
        id = ensureInstallId()
        emitAll(data.map(::read))
    }

    override suspend fun update(f: (Settings) -> Settings) {
        write { prefs ->
            val next = f(read(prefs))
            prefs[SPEAK] = next.speak
            prefs[VOICE] = next.voice.name
            prefs[RATE] = next.rate
            prefs[MODE] = next.mode.name
            prefs[GUEST] = next.guest.name
            prefs[HANDHELD] = next.layoutHandheld
            prefs[SAVE] = next.saveHistory
            prefs[ONBOARDED] = next.onboarded
        }
    }

    /** The stored install id, created the first time; when none can be stored, this process's own. */
    suspend fun ensureInstallId(): String {
        data.first()[INSTALL_ID]?.let { return it }
        var result = ""
        val written = write { prefs -> result = prefs[INSTALL_ID] ?: UUID.randomUUID().toString().also { prefs[INSTALL_ID] = it } }
        return if (written) result else id ?: UUID.randomUUID().toString()
    }

    /** Edits the stored preferences; false, with nothing changed, when the file cannot be read or written. */
    private suspend fun write(change: suspend (MutablePreferences) -> Unit): Boolean =
        try {
            store.edit(change)
            true
        } catch (e: IOException) {
            false
        }

    private companion object {
        val SPEAK = booleanPreferencesKey("speak")
        val VOICE = stringPreferencesKey("voice")
        val RATE = doublePreferencesKey("rate")
        val MODE = stringPreferencesKey("mode")
        val GUEST = stringPreferencesKey("guest")
        val HANDHELD = booleanPreferencesKey("layoutHandheld")
        val SAVE = booleanPreferencesKey("saveHistory")
        val ONBOARDED = booleanPreferencesKey("onboarded")
        val INSTALL_ID = stringPreferencesKey("installId")

        /** Missing or unknown values read as the defaults; a rate reads as the nearest one the engine takes. */
        fun read(prefs: Preferences): Settings {
            val d = Settings()
            return Settings(
                speak = prefs[SPEAK] ?: d.speak,
                voice = prefs[VOICE]?.let { v -> Voice.entries.firstOrNull { it.name == v } } ?: d.voice,
                rate = prefs[RATE]?.let(SpeechRate::snapped) ?: d.rate,
                mode = prefs[MODE]?.let { v -> ListenMode.entries.firstOrNull { it.name == v } } ?: d.mode,
                guest = prefs[GUEST]?.let { v -> Lang.entries.firstOrNull { it.name == v && it != Lang.ar } } ?: d.guest,
                layoutHandheld = prefs[HANDHELD] ?: d.layoutHandheld,
                saveHistory = prefs[SAVE] ?: d.saveHistory,
                onboarded = prefs[ONBOARDED] ?: d.onboarded,
            )
        }
    }
}
