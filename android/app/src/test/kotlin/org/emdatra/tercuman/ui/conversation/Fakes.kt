package org.emdatra.tercuman.ui.conversation

import java.io.File
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.emdatra.tercuman.audio.AudioInterruption
import org.emdatra.tercuman.audio.AudioRoute
import org.emdatra.tercuman.audio.Mic
import org.emdatra.tercuman.audio.PlaybackEvent
import org.emdatra.tercuman.audio.Player
import org.emdatra.tercuman.core.AudioEvent
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Transport
import org.emdatra.tercuman.core.Wire

/** The `type` of a client message as sent on the wire. */
internal fun typeOf(text: String): String = Json.parseToJsonElement(text).jsonObject["type"]!!.jsonPrimitive.content

internal fun wire(msg: ClientMsg): String = Wire.encodeClient(msg)

/** A connection that opens at once and records what is sent; the test plays the server through [listener]. */
internal class FakeTransport(private val log: MutableList<String>) : Transport {
    lateinit var listener: Transport.Listener
    val texts = mutableListOf<String>()
    val binaries = mutableListOf<ByteArray>()
    var closed = false

    val types: List<String> get() = texts.map(::typeOf)

    override fun open(listener: Transport.Listener) {
        this.listener = listener
        listener.onOpen()
    }

    override fun sendText(text: String): Boolean {
        texts += text
        log += "send ${typeOf(text)}"
        return true
    }

    override fun sendBinary(bytes: ByteArray): Boolean {
        binaries += bytes
        return true
    }

    override fun close() {
        closed = true
    }
}

internal class FakeMic(private val log: MutableList<String>) : Mic {
    /** Whether the next [start] works. */
    var works = true
    var running = false
        private set

    /** The callback of the latest [start] that worked; it stays here after [stop], to play a late frame. */
    var onFrame: ((ByteArray) -> Unit)? = null
        private set

    private var onStopped: (() -> Unit)? = null

    override fun start(onFrame: (ByteArray) -> Unit, onStopped: () -> Unit): Boolean {
        log += "mic.start"
        if (!works) return false
        running = true
        this.onFrame = onFrame
        this.onStopped = onStopped
        return true
    }

    override fun stop() {
        log += "mic.stop"
        running = false
    }

    fun frame() = onFrame!!(ByteArray(1280))

    /**
     * The running microphone stops by itself, as [MicCapture][org.emdatra.tercuman.audio.MicCapture] does when the
     * device fails: it is off, and the `onStopped` of its latest start is called once. Nothing when it is not running.
     */
    fun stopByItself() {
        if (!running) return
        running = false
        onStopped?.invoke()
    }
}

/**
 * A player the test drives. [report] plays the speaker: an id reported started and not yet ended is ended by
 * [stopAll] and by a `Stop` for it (or for everything), as the real player does. [emitter] sends events as they are.
 */
internal class FakePlayer(private val log: MutableList<String>) : Player {
    val emitter = MutableSharedFlow<PlaybackEvent>(extraBufferCapacity = Channel.UNLIMITED)
    override val events = emitter
    val handled = mutableListOf<AudioEvent>()
    var stopAlls = 0
        private set

    /** The id reported started and not yet reported ended. */
    private var playing: String? = null

    override fun handle(event: AudioEvent) {
        handled += event
        val id = playing
        if (event is AudioEvent.Stop && id != null && (event.id == null || event.id == id)) report(PlaybackEvent.Ended(id))
    }

    override fun stopAll() {
        log += "player.stopAll"
        stopAlls++
        playing?.let { report(PlaybackEvent.Ended(it)) }
    }

    /** The speaker started or ended [event]'s id. */
    fun report(event: PlaybackEvent) {
        when (event) {
            is PlaybackEvent.Started -> playing = event.id
            is PlaybackEvent.Ended -> if (playing == event.id) playing = null
        }
        emitter.tryEmit(event)
    }
}

/**
 * An audio route the test drives. [emitter] sends interruptions as they are; [interrupt] keeps the `AudioRoute`
 * contract: interruptions only while acquired.
 */
internal class FakeRoute(private val log: MutableList<String>) : AudioRoute {
    val emitter = MutableSharedFlow<AudioInterruption>(extraBufferCapacity = Channel.UNLIMITED)
    override val interruptions = emitter

    /** Whether the next [acquire] gets audio focus. */
    var grants = true
    var acquired = false
        private set

    /** Every call of [acquire]. */
    var acquires = 0
        private set

    /** Releases that let go of an acquired route. */
    var releases = 0
        private set

    override fun acquire(): Boolean {
        log += "route.acquire"
        acquires++
        if (grants) acquired = true
        return grants
    }

    override fun release() {
        log += "route.release"
        if (!acquired) return
        acquired = false
        releases++
    }

    /** Reports [interruption] if acquired; false otherwise. */
    fun interrupt(interruption: AudioInterruption): Boolean {
        if (!acquired) return false
        emitter.tryEmit(interruption)
        return true
    }
}

/** The server's side of a fixture in `protocol/fixtures`: a JSON text, or the size of a binary frame. */
internal fun serverLines(name: String): List<Any> =
    File(System.getProperty("repo.root"), "protocol/fixtures/$name.jsonl").readLines()
        .map { Json.parseToJsonElement(it).jsonObject }
        .filter { it["dir"]!!.jsonPrimitive.content == "s2c" }
        .map { line -> line["msg"]?.toString() ?: line["binary"]!!.jsonPrimitive.int }

// Server messages; `me` speaks Arabic, the guest Turkish.
internal const val READY = """{"type":"ready","v":1,"session":"s","maxSeconds":1800}"""

internal fun state(phase: String, who: String? = null) =
    if (who == null) """{"type":"state","phase":"$phase"}""" else """{"type":"state","phase":"$phase","who":"$who"}"""

internal fun final(id: String, text: String, who: String = "me", flags: String = "[]") =
    """{"type":"final","id":"$id","who":"$who","lang":"${if (who == "me") "ar" else "tr"}","text":"$text","flags":$flags}"""

internal fun delta(id: String, text: String) = """{"type":"delta","id":"$id","text":"$text"}"""

internal fun translated(id: String, text: String, lang: String = "tr") =
    """{"type":"translated","id":"$id","lang":"$lang","text":"$text","flags":[]}"""

internal fun options(id: String, flag: Int, a: String, b: String) =
    """{"type":"options","id":"$id","flag":$flag,"options":["$a","$b"]}"""

internal fun audioStart(id: String) = """{"type":"audio.start","id":"$id","sampleRate":24000}"""

internal fun audioEnd(id: String) = """{"type":"audio.end","id":"$id"}"""

internal fun fatalError(code: String) = """{"type":"error","code":"$code","message":"m","fatal":true}"""
