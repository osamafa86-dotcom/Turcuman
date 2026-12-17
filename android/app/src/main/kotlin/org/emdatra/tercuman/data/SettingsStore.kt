package org.emdatra.tercuman.data

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.doublePreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import java.util.UUID
import kotlinx.coroutines.flow.Flow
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

/** Where [Settings] live; [DataStoreSettingsStore] in the app, a memory store in tests. */
interface SettingsStore {
    val settings: Flow<Settings>

    suspend fun update(f: (Settings) -> Settings)
}

/**
 * [Settings] and the install id in one preferences [DataStore].
 *
 * The install id (`X-Install-Id`) is a random version 4 UUID, created once and kept. It exists before [settings]
 * gives its first value, so whoever waits for that value (the conversation view-model starts no session before it)
 * can read [installId].
 */
class DataStoreSettingsStore(private val store: DataStore<Preferences>) : SettingsStore {
    @Volatile private var id: String? = null

    /** The install id; read only after [settings] has given a value. */
    val installId: String
        get() = checkNotNull(id) { "the install id is read before the first settings" }

    override val settings: Flow<Settings> = flow {
        id = ensureInstallId()
        emitAll(store.data.map(::read))
    }

    override suspend fun update(f: (Settings) -> Settings) {
        store.edit { prefs ->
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

    /** The stored install id, created the first time. */
    suspend fun ensureInstallId(): String {
        store.data.first()[INSTALL_ID]?.let { return it }
        var result = ""
        store.edit { prefs -> result = prefs[INSTALL_ID] ?: UUID.randomUUID().toString().also { prefs[INSTALL_ID] = it } }
        return result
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
