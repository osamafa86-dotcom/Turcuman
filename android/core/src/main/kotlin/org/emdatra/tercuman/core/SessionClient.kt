package org.emdatra.tercuman.core

import kotlin.math.roundToLong
import kotlin.random.Random
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** One WebSocket to the engine. Listener calls may come from any thread. */
interface Transport {
    fun open(listener: Listener)
    fun sendText(text: String): Boolean
    fun sendBinary(bytes: ByteArray): Boolean
    fun close()

    interface Listener {
        fun onOpen()
        fun onText(text: String)
        fun onBinary(bytes: ByteArray)
        fun onClosed(code: Int)

        /**
         * The connection could not be opened or broke without a close frame: [httpStatus] is the status of a
         * refused upgrade, or null for a network failure.
         */
        fun onFailure(httpStatus: Int?)
    }
}

/** What the player does; every [Chunk] belongs to the utterance of the [Start] before it. */
sealed interface AudioEvent {
    data class Start(val id: String, val sampleRate: Int) : AudioEvent
    data class Chunk(val id: String, val pcm: ByteArray) : AudioEvent
    data class End(val id: String) : AudioEvent

    /** Go quiet at once: `revised` for the playing [id], or (`id` null) `pause` sent or the connection ended. */
    data class Stop(val id: String?) : AudioEvent
}

/**
 * The conversation over a reconnecting connection (spec §5 "Connection" and "Recording").
 *
 * Call it from one thread (the main thread in the app). Transport callbacks may come from any thread: they are
 * queued and handled one at a time by a coroutine in [scope], which must run on that same thread.
 */
class SessionClient(
    private val newTransport: () -> Transport,
    private val scope: CoroutineScope,
    private val hello: () -> ClientMsg.Hello,
    private val pair: () -> LanguagePair,
    initial: List<Utterance> = emptyList(),
    private val onTiming: (ServerMsg.Timing) -> Unit = {},
    private val jitter: () -> Double = { Random.nextDouble(0.8, 1.2) },
) {
    private val _state = MutableStateFlow(ConversationState(utterances = initial))
    val state: StateFlow<ConversationState> = _state.asStateFlow()

    private val _ended = MutableStateFlow<EndReason?>(null)

    /** Not null while the connection has ended and is not retried; [start] begins a new session. */
    val ended: StateFlow<EndReason?> = _ended.asStateFlow()

    // Unbounded so that a slow player never loses a Stop.
    private val _audio = MutableSharedFlow<AudioEvent>(extraBufferCapacity = Channel.UNLIMITED)
    val audio: SharedFlow<AudioEvent> = _audio.asSharedFlow()

    /** Server texts that could not be decoded and were ignored. */
    var undecoded: Int = 0
        private set

    private sealed interface Event {
        val from: Transport

        class Opened(override val from: Transport) : Event
        class Text(override val from: Transport, val text: String) : Event
        class Binary(override val from: Transport, val bytes: ByteArray) : Event
        class Closed(override val from: Transport, val code: Int) : Event
        class Failed(override val from: Transport, val httpStatus: Int?) : Event
    }

    private enum class Ending { drop, atOnce, ended, limit }

    private val events = Channel<Event>(Channel.UNLIMITED)

    private var started = false
    private var visible = true

    /** The connection in use; events from any other transport are from one the client abandoned. */
    private var transport: Transport? = null

    /** Connections that reached `onOpen`; the `n` of archived ids. */
    private var opened = 0

    /** Index into [DELAYS] of the next back-off delay. */
    private var nextDelay = 0
    private var retry: Job? = null

    /** Restarts the back-off once a connection has stayed online long enough. */
    private var steady: Job? = null

    /** The utterance that binary frames belong to, between `audio.start` and `audio.end`. */
    private var audioId: String? = null

    init {
        scope.launch { for (event in events) handle(event) }
    }

    /** Opens a connection, unless the client is already started and its connection has not ended. */
    fun start() {
        if (started && _ended.value == null) return
        started = true
        _ended.value = null
        nextDelay = 0
        _state.update { it.copy(connection = Connection.connecting) }
        if (visible) connect()
    }

    /** Says `bye` if online, archives the screen and closes; nothing reconnects until [start]. */
    fun stop() {
        if (!started) return
        started = false
        cancelRetry()
        val t = transport
        if (t == null) {
            _state.update { it.copy(connection = Connection.offline) }
            return
        }
        if (isOnline()) t.sendText(Wire.encodeClient(ClientMsg.Bye))
        endConnection(Connection.offline)
        t.close()
    }

    /**
     * Whether the conversation screen is visible. While hidden an open connection stays open, but a connection
     * that ends is not replaced; when visible again a started client without a connection connects at once.
     */
    fun setVisible(visible: Boolean) {
        if (this.visible == visible) return
        this.visible = visible
        if (!visible) {
            cancelRetry()
        } else if (started && _ended.value == null && transport == null) {
            connect()
        }
    }

    /** Sends [msg] if online (after `ready`); false otherwise. Nothing is queued. */
    fun send(msg: ClientMsg): Boolean {
        val t = transport
        if (t == null || !isOnline()) return false
        if (msg == ClientMsg.Pause) _audio.tryEmit(AudioEvent.Stop(null))
        return t.sendText(Wire.encodeClient(msg))
    }

    /** Sends one microphone frame if online; dropped silently otherwise. */
    fun sendAudio(frame: ByteArray) {
        val t = transport
        if (t != null && isOnline()) t.sendBinary(frame)
    }

    private fun isOnline() = _state.value.connection == Connection.online

    private fun connect() {
        cancelRetry()
        val t = newTransport()
        transport = t
        t.open(object : Transport.Listener {
            override fun onOpen() { events.trySend(Event.Opened(t)) }
            override fun onText(text: String) { events.trySend(Event.Text(t, text)) }
            override fun onBinary(bytes: ByteArray) { events.trySend(Event.Binary(t, bytes)) }
            override fun onClosed(code: Int) { events.trySend(Event.Closed(t, code)) }
            override fun onFailure(httpStatus: Int?) { events.trySend(Event.Failed(t, httpStatus)) }
        })
    }

    private fun handle(event: Event) {
        if (event.from !== transport) return
        when (event) {
            is Event.Opened -> {
                opened++
                event.from.sendText(Wire.encodeClient(hello()))
            }
            is Event.Text -> onServerText(event.text)
            is Event.Binary -> audioId?.let { _audio.tryEmit(AudioEvent.Chunk(it, event.bytes)) }
            is Event.Closed -> onEnding(closeEnding(event.code))
            is Event.Failed -> onEnding(failureEnding(event.httpStatus))
        }
    }

    private fun onServerText(text: String) {
        val msg = Wire.decodeServer(text)
        if (msg == null) {
            undecoded++
            return
        }
        when (msg) {
            is ServerMsg.Timing -> {
                onTiming(msg)
                return
            }
            is ServerMsg.Ready -> {
                steady?.cancel()
                steady = scope.launch {
                    delay(STEADY_MS)
                    nextDelay = 0
                }
            }
            is ServerMsg.AudioStart -> {
                audioId = msg.id
                _audio.tryEmit(AudioEvent.Start(msg.id, msg.sampleRate))
            }
            is ServerMsg.AudioEnd -> {
                audioId = null
                _audio.tryEmit(AudioEvent.End(msg.id))
            }
            is ServerMsg.Error -> if (msg.fatal) {
                steady?.cancel() // offline from here on, even before the close arrives
                steady = null
            }
            is ServerMsg.Revised -> if (_state.value.playing == msg.id) _audio.tryEmit(AudioEvent.Stop(msg.id))
            else -> Unit
        }
        _state.update { reduce(it, msg, pair()) }
    }

    private fun onEnding(ending: Ending) {
        when (ending) {
            Ending.drop -> {
                endConnection(Connection.reconnecting)
                if (visible) {
                    val ms = (DELAYS[minOf(nextDelay, DELAYS.lastIndex)] * jitter()).roundToLong()
                    nextDelay++
                    retry = scope.launch {
                        delay(ms)
                        retry = null
                        connect()
                    }
                }
            }
            Ending.atOnce -> {
                endConnection(Connection.reconnecting)
                if (visible) connect()
            }
            Ending.ended, Ending.limit -> {
                _ended.value = if (ending == Ending.limit) EndReason.limit else EndReason.other
                endConnection(Connection.offline)
            }
        }
    }

    /** Abandons the connection, archives the screen and silences the player. */
    private fun endConnection(next: Connection) {
        transport = null
        steady?.cancel()
        steady = null
        audioId = null
        _state.update {
            it.copy(
                connection = next, phase = Phase.idle, who = null, playing = null,
                utterances = archive(it.utterances, opened),
            )
        }
        _audio.tryEmit(AudioEvent.Stop(null))
    }

    private fun cancelRetry() {
        retry?.cancel()
        retry = null
    }

    private companion object {
        val DELAYS = longArrayOf(500, 1000, 2000, 4000, 8000)
        const val STEADY_MS = 10_000L

        val ENDED_CLOSE = setOf(4400, 4401, 4409, 1002, 1003, 1007, 1008, 1009, 1010)
        val ENDED_STATUS = setOf(400, 401, 403, 404, 426)

        fun closeEnding(code: Int): Ending = when (code) {
            4408 -> Ending.atOnce
            4429 -> Ending.limit
            in ENDED_CLOSE -> Ending.ended
            else -> Ending.drop
        }

        fun failureEnding(httpStatus: Int?): Ending = if (httpStatus in ENDED_STATUS) Ending.ended else Ending.drop

        /**
         * A new session numbers its utterances from `u1` again: lines of the live session that are final get the
         * id `<n>/<id>` and lose what the new session cannot fix; lines that are not final are removed. Ids that
         * already hold a `/` (archived or saved lines) are kept as they are.
         */
        fun archive(utterances: List<Utterance>, n: Int): List<Utterance> = utterances.mapNotNull {
            when {
                '/' in it.id -> it
                !it.final -> null
                else -> it.copy(
                    id = "$n/${it.id}", sourceFlags = emptyList(), targetFlags = emptyList(), options = emptyMap(),
                )
            }
        }
    }
}
