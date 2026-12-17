package org.emdatra.tercuman.ui.history

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.audio.AudioInterruption
import org.emdatra.tercuman.audio.AudioRoute
import org.emdatra.tercuman.audio.PlaybackEvent
import org.emdatra.tercuman.audio.Player
import org.emdatra.tercuman.core.AudioEvent
import org.emdatra.tercuman.core.CaptionKind
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Connection
import org.emdatra.tercuman.core.EndReason
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.PlaybackState
import org.emdatra.tercuman.core.SavedExchange
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.data.SettingsStore
import org.emdatra.tercuman.ui.conversation.SessionFactory

/** Whether a line of a saved conversation offers its replay button. */
enum class ReplayOffer {
    /** The line has no translation: no button is drawn. */
    hidden,
    enabled,

    /** The translation is longer than the 2000 characters `speak` takes: the button is drawn disabled. */
    disabled,
}

/** One saved line as the screen draws it: the stored texts, never the drawn ones. */
data class SavedLineUi(val who: Who, val source: String, val target: String, val replay: ReplayOffer) {
    /** The Arabic text, drawn upper and larger whoever spoke: the source of `me`, the translation of the guest. */
    val arabic: String get() = if (who == Who.me) source else target

    /** The other language's text, drawn under it. */
    val other: String get() = if (who == Who.me) target else source
}

/** What the saved-conversation screen draws of its lines and their replay. */
data class ReplayUi(
    /** The saved pair: `other` of a line is in `pair.guest`. */
    val pair: LanguagePair,
    val lines: List<SavedLineUi>,
    /** The index in [lines] of the line whose replay the speaker is playing. */
    val playing: Int?,
    /**
     * The index in [lines] of the line that was asked for and is not playing yet: set at the tap, cleared when its
     * playback starts, when another line replaces it, when the waiting replay is dropped and when the session closes.
     */
    val waiting: Int?,
    /** The status caption at the bottom of the screen, in Arabic through `Strings` with `kind.key`; null for none. */
    val caption: CaptionKind?,
)

/**
 * The saved-conversation screen's logic for playing a saved line (spec §5 "History"; A4, A32, A35; the iPhone's
 * `ReplayController`, whose rulings I37–I39, I50 and I60 it follows). There is one live session per install and no
 * microphone on this screen.
 *
 * - A tap on a line's replay, when the screen has no open session, takes the session slot (the conversation's
 *   session says `bye`), empties the player, listens to the player and the route, acquires the audio route and
 *   starts a client whose `hello` has the saved pair, push-to-talk, `speak` on and the voice and rate of the
 *   settings. With a session open, it acquires the route afresh. If the system refuses the route, the tap does
 *   nothing more (a session it was opening is given up before it connects). A tap made before the settings have
 *   given their first value (which also makes the install id exist) waits for it.
 * - The replay is sent as `speak` (`r1`, `r2`, …, the stored translation and its language: the guest language for
 *   a line of `me`, Arabic for a line of the guest) once the session is online. One replay waits at a time; a newer
 *   tap replaces it. A tap while a replay plays or is on its way stops it in the player first, and audio for it that
 *   arrives later is dropped.
 * - The session's audio goes to the player; the player's events for the replays it sent are reported as `playback`.
 * - With nothing playing, the client is stopped (`bye`) 60 s after the last playback ended, after it came online or
 *   after the last replay was sent; the next tap opens a new session.
 * - A replay is sent only on a session whose `hello` was sent at most 30 s before (ruling I60). When the open session
 *   is older, it is ended (`bye`, the player emptied, its route acquisition released once) and a fresh one is opened
 *   for the replay (if the system then refuses the route, no session is open and the replay is dropped). The age
 *   counts from the latest `hello`: a session that reconnected by itself sent a fresh one. Known limit: a single
 *   replay longer than about 90 s of speech can still be cut by the engine's idle rule.
 * - When the connection drops, a replay sent and not yet playing waits again and is sent under a new id once online.
 * - A connection that ends for good closes the session; a replay that was waiting is dropped and the screen shows
 *   `status.ended` or `status.limit` until the next tap. While a replay waits and the connection is down, it shows
 *   `status.offline`.
 * - When another client takes the slot (the conversation is shown again, or another saved conversation plays), the
 *   session closes at that moment, inside that `take`: the waiting replay is dropped, the player is emptied and the
 *   route acquisition released, so the taker finds the audio free (ruling I37).
 *
 * A session is open only once the route was acquired for it; nothing touches the player or the route when no session
 * is open. Each session runs in a child of [scope], cancelled when the session closes, so no session coroutine
 * outlives it. Call it, and run [scope], on the main thread. [clock] counts milliseconds, only forward (the test
 * scheduler's time in tests). Call [shutDown] when the screen is left; a replay tapped afterwards opens a session
 * again (ruling I50).
 */
class ReplayController(
    private val pair: LanguagePair,
    private val exchanges: List<SavedExchange>,
    private val sessions: SessionFactory,
    private val slot: SessionSlot,
    private val player: Player,
    private val route: AudioRoute,
    settingsStore: SettingsStore,
    private val scope: CoroutineScope,
    private val clock: () -> Long,
) {
    private val _ui = MutableStateFlow(
        ReplayUi(pair, exchanges.map { SavedLineUi(it.who, it.source, it.target, offer(it)) }, null, null, null),
    )

    /** What the screen draws; current once a call or event has been handled in full. */
    val ui: StateFlow<ReplayUi> = _ui.asStateFlow()

    private var settings: Settings? = null

    /** A tap made before the first settings value; made once that value has come. */
    private var deferred: Int? = null

    /** The open session's client and the scope it runs in, if a session is open. */
    private var client: SessionClient? = null
    private var sessionScope: CoroutineScope? = null
    private var wasOnline = false

    /** The line whose replay waits for the session to be online. */
    private var waiting: Int? = null

    /** The id of the replay sent last: the only one whose audio reaches the player. */
    private var current: String? = null

    /** The line of each replay id sent on the open session. */
    private val lineOf = mutableMapOf<String, Int>()
    private var playing: Int? = null

    /** Set when the connection ended for good while a replay waited; cleared by the next tap. */
    private var ended: EndReason? = null
    private var idle: Job? = null
    private var replays = 0

    /** The line asked for and not playing yet ([ReplayUi.waiting]). */
    private var asked: Int? = null

    /** When the open session's latest `hello` was sent, by [clock]; null before its first. */
    private var helloAt: Long? = null
    private var depth = 0

    init {
        scope.launch {
            settingsStore.settings.collect { next ->
                val first = settings == null
                settings = next
                val line = deferred
                if (first && line != null) {
                    deferred = null
                    asked = null // set again by the tap, unless the route is refused
                    replay(line)
                }
            }
        }
    }

    /** Plays the translation of line [line] (an index into the saved exchanges) again, when its button is enabled. */
    fun replay(line: Int) = handling {
        if (line !in exchanges.indices || offer(exchanges[line]) != ReplayOffer.enabled) return@handling
        if (settings == null) {
            deferred = line
            asked = line
            return@handling
        }
        if (client == null) {
            if (!open()) return@handling
        } else if (!route.acquire()) {
            return@handling
        }
        ended = null
        current?.let { old ->
            current = null
            player.handle(AudioEvent.Stop(old))
        }
        waiting = line
        asked = line
        sendWaiting()
    }

    /**
     * The screen is left: the session closes (`bye`, slot released, player silenced, route released); calling it
     * again does nothing. Nothing of the closed session reaches the controller afterwards.
     */
    fun shutDown() = handling {
        ended = null
        deferred = null
        asked = null // a tap kept for the first settings value has no session to clear it
        close()
    }

    // --- session ---

    /**
     * Opens a session: takes the slot, empties the player, listens to the player and the route, acquires the route
     * and starts the client. False, with nothing open, when the route cannot be had.
     */
    private fun open(): Boolean {
        val own = CoroutineScope(scope.coroutineContext + SupervisorJob(scope.coroutineContext[Job]))
        val c = sessions.create(own, { helloSent(); hello() }, { pair }, emptyList())
        client = c
        sessionScope = own
        wasOnline = false
        own.launch { c.state.collect { handling { onState(c) } } }
        own.launch { c.ended.collect { if (it != null) handling { onEnded(c) } } }
        own.launch { c.audio.collect { event -> handling { onAudio(c, event) } } }
        slot.take(c) { handling { onLost(c) } }
        player.stopAll() // what is still queued is the conversation's
        own.launch { player.events.collect { event -> handling { onPlayback(event) } } }
        own.launch { route.interruptions.collect { event -> handling { onInterruption(event) } } }
        if (!route.acquire()) {
            client = null
            sessionScope = null
            slot.release(c)
            own.cancel()
            return false
        }
        c.start()
        return true
    }

    /**
     * Stops the client, releases the slot, empties the player and releases the route it acquired; the screen has no
     * session after it. Nothing when no session is open.
     */
    private fun close() {
        val c = client ?: return
        client = null // what it reports from here on is ignored
        cancelIdle()
        c.stop()
        slot.release(c)
        player.stopAll()
        current = null
        playing = null
        waiting = null
        asked = null
        wasOnline = false
        helloAt = null
        lineOf.clear() // the player's late reports of this session's replays are not this screen's any more
        route.release() // an open session has acquired the route
        sessionScope?.cancel()
        sessionScope = null
    }

    private fun sendWaiting() {
        val line = waiting ?: return
        val c = client ?: return
        if (c.state.value.connection != Connection.online) return
        val at = helloAt
        if (at != null && clock() - at > REPLAY_SESSION_AGE_MS) {
            // Too old to carry a replay (ruling I60): end it and send the line on a fresh session once it is online.
            close()
            if (!open()) return
            waiting = line
            asked = line
            return
        }
        val id = "r${replays + 1}"
        val e = exchanges[line]
        if (!c.send(ClientMsg.Speak(id, e.target, if (e.who == Who.me) pair.guest else pair.mine))) return
        replays++
        waiting = null
        current = id
        lineOf[id] = line
        armIdle()
    }

    /** The open session's client is sending its `hello` (at every connection it makes). */
    private fun helloSent() {
        helloAt = clock()
    }

    private fun hello(): ClientMsg.Hello {
        val s = checkNotNull(settings) { "no replay session starts before the first settings" }
        return ClientMsg.Hello(mine = pair.mine, guest = pair.guest, mode = ListenMode.ptt, speak = true, voice = s.voice, rate = s.rate)
    }

    // --- events ---

    private fun onState(c: SessionClient) {
        if (client !== c) return
        val online = c.state.value.connection == Connection.online
        val was = wasOnline
        wasOnline = online // before `sendWaiting`, which may replace the session
        if (online && !was) {
            armIdle()
            sendWaiting()
        } else if (!online && was) {
            connectionLost()
        }
    }

    /** Another client took the slot and stopped [c]: close now, before the taker acquires the route. */
    private fun onLost(c: SessionClient) {
        if (client !== c) return
        ended = null
        close()
    }

    /**
     * The connection dropped: a replay that was sent and has not started playing waits again, to be sent under a
     * new id once online (ruling I39). Its old id is forgotten, so audio and `playback` events that still come for
     * it are ignored. A replay that had started is not sent again.
     */
    private fun connectionLost() {
        cancelIdle()
        val id = current ?: return
        val line = asked ?: return
        if (waiting != null) return
        current = null
        lineOf.remove(id)
        waiting = line
    }

    /**
     * The connection ended for good. The client reports its state before its end, as the iPhone's does: whichever of
     * the two this controller hears first, a drop from online is handled before the end.
     */
    private fun onEnded(c: SessionClient) {
        if (client !== c) return
        val reason = c.ended.value ?: return
        if (wasOnline) {
            wasOnline = false
            connectionLost()
        }
        if (waiting != null) {
            waiting = null
            ended = reason
        }
        close()
    }

    /** Only the audio of the replay sent last reaches the player; a `stop` always does. */
    private fun onAudio(c: SessionClient, event: AudioEvent) {
        if (client !== c) return
        val id = when (event) {
            is AudioEvent.Start -> event.id
            is AudioEvent.Chunk -> event.id
            is AudioEvent.End -> event.id
            is AudioEvent.Stop -> null
        }
        if (id != null && id != current) return
        player.handle(event)
    }

    private fun onPlayback(event: PlaybackEvent) {
        val line = lineOf[event.id] ?: return // not a replay of this screen's open session
        when (event) {
            is PlaybackEvent.Started -> {
                if (event.id == current) {
                    playing = line
                    asked = null
                    cancelIdle()
                }
                client?.send(ClientMsg.Playback(event.id, PlaybackState.started))
            }
            is PlaybackEvent.Ended -> {
                // `current` is null while a tap stops the replay it replaces.
                if (event.id == current || current == null) playing = null
                client?.send(ClientMsg.Playback(event.id, PlaybackState.ended))
                if (playing == null) armIdle()
            }
        }
    }

    private fun onInterruption(event: AudioInterruption) {
        if (client == null || event != AudioInterruption.Began) return
        player.stopAll()
    }

    // --- idle ---

    /** (Re)starts the wait after which an online session with nothing playing is stopped. */
    private fun armIdle() {
        cancelIdle()
        val c = client ?: return
        if (c.state.value.connection != Connection.online) return
        idle = sessionScope?.launch {
            delay(IDLE_MS)
            idle = null
            handling { close() }
        }
    }

    private fun cancelIdle() {
        idle?.cancel()
        idle = null
    }

    // --- what the screen shows ---

    /** Runs [body], then, unless this is a call made from inside another, publishes [ui] (only when it changed). */
    private fun handling(body: () -> Unit) {
        depth++
        try {
            body()
        } finally {
            depth--
        }
        if (depth != 0) return
        _ui.value = _ui.value.copy(playing = playing, waiting = asked, caption = caption())
    }

    private fun caption(): CaptionKind? {
        ended?.let { return if (it == EndReason.limit) CaptionKind.limit else CaptionKind.ended }
        if (waiting == null) return null
        return when (client?.state?.value?.connection) {
            Connection.reconnecting, Connection.offline -> CaptionKind.offline
            else -> null
        }
    }

    companion object {
        /** The longest translation `speak` takes, in UTF-16 units (as the conversation's replay). */
        const val MAX_REPLAY_CHARS = 2000

        /** With nothing playing, the session is stopped this long after the last playback ended. */
        private const val IDLE_MS = 60_000L

        /**
         * The oldest a session's `hello` may be when a replay is sent on it. The engine closes a session (4408) 120 s
         * after its `hello` unless microphone audio arrives, and a replay session sends none; a replay sent within
         * 30 s of `hello` has at least 90 s to be spoken.
         */
        private const val REPLAY_SESSION_AGE_MS = 30_000L

        private fun offer(e: SavedExchange): ReplayOffer = when {
            e.target.isEmpty() -> ReplayOffer.hidden
            e.target.length <= MAX_REPLAY_CHARS -> ReplayOffer.enabled
            else -> ReplayOffer.disabled
        }
    }
}
