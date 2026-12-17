package org.emdatra.tercuman

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import androidx.datastore.preferences.preferencesDataStoreFile
import java.util.concurrent.Executor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.emdatra.tercuman.audio.AudioRoute
import org.emdatra.tercuman.audio.AudioRouter
import org.emdatra.tercuman.audio.AudioTrackSink
import org.emdatra.tercuman.audio.Mic
import org.emdatra.tercuman.audio.MicCapture
import org.emdatra.tercuman.audio.PcmPlayer
import org.emdatra.tercuman.audio.Player
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.ServerMsg
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Utterance
import org.emdatra.tercuman.data.DataStoreSettingsStore
import org.emdatra.tercuman.data.HistoryDb
import org.emdatra.tercuman.data.HistoryRepository
import org.emdatra.tercuman.data.HistoryStore
import org.emdatra.tercuman.data.settingsDataStore
import org.emdatra.tercuman.net.OkHttpTransport
import org.emdatra.tercuman.net.engineHttpClient
import org.emdatra.tercuman.net.engineUrl
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.history.ReplayController

/**
 * Who holds the one live session of this install (A4): the engine closes an older connection of the same install
 * with 4409, which would end it for good. The holder also owns the phone's audio (iOS ruling I37): only the holder
 * acts on the player's events and the route's interruptions, and whoever takes the slot acquires the route only
 * after `take` has returned. Call from the main thread.
 */
class SessionSlot {
    private var holder: SessionClient? = null
    private var onLost: (() -> Unit)? = null

    /**
     * Makes [client] the holder. When another client held the slot, it is stopped (it says `bye`) and then its
     * holder's [onLost] is called, both before `take` returns. Taking the slot with the client that holds it calls
     * nothing and keeps its `onLost`.
     */
    fun take(client: SessionClient, onLost: (() -> Unit)? = null) {
        if (holder === client) return
        val previous = holder
        val lost = this.onLost
        holder = client
        this.onLost = onLost
        if (previous != null) {
            previous.stop()
            lost?.invoke()
        }
    }

    /** Forgets [client] and its `onLost` if it holds the slot. */
    fun release(client: SessionClient) {
        if (holder !== client) return
        holder = null
        onLost = null
    }

    /** Whether [client] holds the slot. */
    fun holds(client: SessionClient): Boolean = holder === client
}

/** The app's object graph, made once in [TercumanApp.onCreate]. Everything here is used from the main thread. */
class AppContainer(context: Context) {
    private val app = context.applicationContext

    val strings: Strings = Strings.load()

    /** A settings file that cannot be parsed, read or written never stops the app (see [settingsDataStore]). */
    val settings = DataStoreSettingsStore(settingsDataStore { app.preferencesDataStoreFile("settings") })

    val history: HistoryStore = HistoryRepository(HistoryDb.open(app))

    val slot = SessionSlot()

    /** Where the player's position watcher and the sessions of screens without a view-model run. */
    val sessionScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val player: Player = PcmPlayer(AudioTrackSink(), sessionScope)
    val route: AudioRoute = AudioRouter(app)
    val mic: Mic = MicCapture()

    private val http = engineHttpClient()
    private val mainThread = Handler(Looper.getMainLooper())
    private val onMain = Executor { mainThread.post(it) }

    init {
        // A build without ENGINE_URL (CI) runs; every connection then ends at once (see OkHttpTransport).
        if (BuildConfig.DEBUG && engineUrl(BuildConfig.ENGINE_URL) == null) Log.w(CONFIG_TAG, "ENGINE_URL is not set")
    }

    /**
     * A session client whose connections use the engine address and token of this build and this install's id.
     * It runs in [scope], which must run on the main thread; cancel [scope] once the client is stopped.
     */
    fun newSession(
        scope: CoroutineScope,
        hello: () -> ClientMsg.Hello,
        pair: () -> LanguagePair,
        initial: List<Utterance> = emptyList(),
    ): SessionClient = SessionClient(
        newTransport = {
            OkHttpTransport(http, BuildConfig.ENGINE_URL, BuildConfig.APP_TOKEN, settings.installId, onMain)
        },
        scope = scope,
        hello = hello,
        pair = pair,
        initial = initial,
        onTiming = if (BuildConfig.DEBUG) ::logTiming else { _ -> },
    )

    fun conversationViewModel(): ConversationViewModel = ConversationViewModel(
        sessions = ::newSession,
        slot = slot,
        mic = mic,
        player = player,
        route = route,
        settingsStore = settings,
        history = history,
        strings = strings,
        now = System::currentTimeMillis,
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
        saveScope = sessionScope,
        onUndecoded = if (BuildConfig.DEBUG) { n -> Log.d(WIRE_TAG, "undecodable messages: $n") } else { _ -> },
    )

    /**
     * The replay logic of a saved conversation's screen; it runs in [scope] (the screen's, on the main thread), and
     * each session it opens runs in a child of it.
     */
    fun replayController(pair: LanguagePair, exchanges: List<SavedExchange>, scope: CoroutineScope): ReplayController =
        ReplayController(
            pair = pair,
            exchanges = exchanges,
            sessions = ::newSession,
            slot = slot,
            player = player,
            route = route,
            settingsStore = settings,
            scope = scope,
            clock = SystemClock::elapsedRealtime,
        )

    private companion object {
        const val CONFIG_TAG = "tercuman.config"
        const val TIMING_TAG = "tercuman.timing"
        const val WIRE_TAG = "tercuman.wire"

        /** Numbers only: never the id's text, never anything said. */
        fun logTiming(t: ServerMsg.Timing) {
            Log.d(TIMING_TAG, "endpoint=${t.endpointMs} final=${t.finalMs} firstText=${t.firstTextMs} firstAudio=${t.firstAudioMs}")
        }
    }
}
