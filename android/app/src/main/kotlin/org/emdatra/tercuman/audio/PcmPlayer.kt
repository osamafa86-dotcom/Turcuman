package org.emdatra.tercuman.audio

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import java.util.concurrent.locks.ReentrantLock
import kotlin.concurrent.withLock
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import org.emdatra.tercuman.core.AudioEvent

/** What the speaker really did with an id: the engine's `playback` report (spec §3). */
sealed interface PlaybackEvent {
    val id: String

    /** The first frame of [id] has been presented. */
    data class Started(override val id: String) : PlaybackEvent

    /** Every frame of [id] has been presented, or [id] was silenced after it had started. Once per [Started]. */
    data class Ended(override val id: String) : PlaybackEvent
}

/** Plays the engine's speech and reports it; [PcmPlayer] on a phone, a fake in view-model tests. */
interface Player {
    val events: SharedFlow<PlaybackEvent>

    fun handle(event: AudioEvent)

    /** Silences everything at once and forgets what was queued. */
    fun stopAll()
}

/** Where PCM s16le mono goes. Its calls return at once; [write] never blocks on the device. */
interface PcmSink {
    fun open(sampleRate: Int)

    fun write(pcm: ByteArray)

    /** Frames presented since [open] or the last [flush]. */
    fun framesPlayed(): Long

    /** Discards everything written and not yet presented. */
    fun flush()

    fun release()
}

/**
 * Plays [AudioEvent]s in order, one id after another, and reports [PlaybackEvent]s from what [sink] has really
 * presented. Ids are opaque: utterance and replay ids are treated alike.
 *
 * Call it from one thread (the main thread in the app); [scope] must run on that same thread: it watches the
 * sink's position while anything is queued, and [events] are emitted there.
 */
class PcmPlayer(private val sink: PcmSink, private val scope: CoroutineScope) : Player {
    private val _events = MutableSharedFlow<PlaybackEvent>(extraBufferCapacity = Channel.UNLIMITED)
    override val events: SharedFlow<PlaybackEvent> = _events.asSharedFlow()

    /** One id's audio. Its frames sit in the sink's timeline from [start]; it is kept until it has ended. */
    private class Segment(val id: String, var start: Long) {
        val chunks = mutableListOf<ByteArray>()
        var bytes = 0
        var complete = false
        var started = false
        val frames: Long get() = bytes / BYTES_PER_FRAME.toLong()
    }

    /** Ids written to the sink and not yet reported ended, in playing order. */
    private val queue = ArrayDeque<Segment>()

    /** The id whose chunks are arriving: between its `Start` and its `End` or `Stop`. */
    private var receiving: Segment? = null

    /** Frames written to the sink since it was opened or flushed. */
    private var written = 0L
    private var openRate: Int? = null
    private var watch: Job? = null

    override fun handle(event: AudioEvent) {
        when (event) {
            is AudioEvent.Start -> start(event.id, event.sampleRate)
            is AudioEvent.Chunk -> receiving?.takeIf { it.id == event.id }?.let { append(it, event.pcm) }
            is AudioEvent.End -> receiving?.takeIf { it.id == event.id }?.let { finish(it) }
            is AudioEvent.Stop -> event.id?.let { stop(it) } ?: stopAll()
        }
    }

    override fun stopAll() {
        watch?.cancel()
        watch = null
        queue.firstOrNull { it.started }?.let { _events.tryEmit(PlaybackEvent.Ended(it.id)) }
        queue.clear()
        receiving = null
        written = 0
        if (openRate != null) {
            sink.release()
            openRate = null
        }
    }

    private fun start(id: String, sampleRate: Int) {
        receiving?.let { finish(it) } // the protocol ends one id before the next starts
        if (openRate != sampleRate) {
            if (openRate != null) stopAll()
            sink.open(sampleRate)
            openRate = sampleRate
        }
        val segment = Segment(id, written)
        queue.addLast(segment)
        receiving = segment
        if (watch == null) watch = scope.launch { watchPosition() }
    }

    private fun append(segment: Segment, pcm: ByteArray) {
        sink.write(pcm)
        val before = segment.frames
        segment.chunks += pcm
        segment.bytes += pcm.size
        written += segment.frames - before
    }

    private fun finish(segment: Segment) {
        segment.complete = true
        receiving = null
    }

    /** Silences [id] at once; whatever is queued with it keeps its place. */
    private fun stop(id: String) {
        val segment = queue.firstOrNull { it.id == id } ?: return
        if (receiving === segment) receiving = null
        if (segment.started) _events.tryEmit(PlaybackEvent.Ended(id))
        val played = sink.framesPlayed()
        queue.remove(segment)
        if (segment.bytes == 0) return
        // Its frames are in the sink: flush, and write again what had not been presented of the others.
        sink.flush()
        written = 0
        for (other in queue) {
            val skipFrames = (played - other.start).coerceIn(0, other.frames)
            other.start = written - skipFrames
            var skipBytes = skipFrames * BYTES_PER_FRAME
            for (chunk in other.chunks) {
                if (skipBytes >= chunk.size) {
                    skipBytes -= chunk.size
                    continue
                }
                val rest = if (skipBytes == 0L) chunk else chunk.copyOfRange(skipBytes.toInt(), chunk.size)
                skipBytes = 0
                sink.write(rest)
            }
            written += other.frames - skipFrames
        }
    }

    private suspend fun watchPosition() {
        while (queue.isNotEmpty()) {
            delay(POLL_MS)
            report(sink.framesPlayed())
        }
        watch = null
    }

    /** Reports, in order, what [played] frames mean for each queued id. */
    private fun report(played: Long) {
        val iterator = queue.iterator()
        while (iterator.hasNext()) {
            val segment = iterator.next()
            if (!segment.started && segment.frames > 0 && played > segment.start) {
                segment.started = true
                _events.tryEmit(PlaybackEvent.Started(segment.id))
            }
            if (segment.complete && played >= segment.start + segment.frames) {
                if (segment.started) _events.tryEmit(PlaybackEvent.Ended(segment.id))
                iterator.remove()
            }
        }
    }

    private companion object {
        const val BYTES_PER_FRAME = 2 // s16le mono
        const val POLL_MS = 20L
    }
}

/**
 * The phone's speaker: an [AudioTrack] in stream mode, PCM s16le mono, usage voice communication, so that the
 * platform echo canceller hears it as its reference. Writes go to a queue that a writer thread feeds into the
 * track without blocking; [flush] takes the same lock, so nothing written before it can reach the track after it.
 */
class AudioTrackSink : PcmSink {
    private val lock = ReentrantLock()
    private val hasData = lock.newCondition()
    private val pending = ArrayDeque<ByteArray>()

    /** Bytes of the head of [pending] already in the track. */
    private var headOffset = 0
    private var track: AudioTrack? = null
    private var writer: Thread? = null

    /** A byte left over from an odd-length write, prefixed to the next one: the track takes whole frames. */
    private var carry: Byte? = null

    override fun open(sampleRate: Int) {
        release()
        val format = AudioFormat.Builder()
            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
            .setSampleRate(sampleRate)
            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
            .build()
        val attributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
        val minBytes = AudioTrack.getMinBufferSize(sampleRate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val created = try {
            AudioTrack.Builder()
                .setAudioAttributes(attributes)
                .setAudioFormat(format)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .setBufferSizeInBytes(maxOf(minBytes, sampleRate * 2 / 5)) // at least 200 ms
                .build()
        } catch (e: RuntimeException) {
            null // unsupported here: the player stays silent and reports nothing
        }
        if (created == null || created.state != AudioTrack.STATE_INITIALIZED) {
            created?.release()
            return
        }
        created.play()
        val thread = Thread({ feed(created) }, "tercuman-speaker")
        lock.withLock {
            track = created
            writer = thread
        }
        thread.start()
    }

    override fun write(pcm: ByteArray) {
        lock.withLock {
            if (track == null) return
            var bytes = carry?.let { byteArrayOf(it) + pcm } ?: pcm
            carry = null
            if (bytes.size % 2 == 1) {
                carry = bytes.last()
                bytes = bytes.copyOf(bytes.size - 1)
            }
            if (bytes.isNotEmpty()) {
                pending.addLast(bytes)
                hasData.signalAll()
            }
        }
    }

    override fun framesPlayed(): Long = lock.withLock {
        track?.playbackHeadPosition?.toLong()?.and(0xFFFF_FFFFL) ?: 0L
    }

    override fun flush() {
        lock.withLock {
            val t = track ?: return
            pending.clear()
            headOffset = 0
            carry = null
            t.pause()
            t.flush()
            t.play()
        }
    }

    override fun release() {
        val thread: Thread?
        lock.withLock {
            val t = track ?: return
            track = null
            pending.clear()
            headOffset = 0
            carry = null
            thread = writer
            writer = null
            hasData.signalAll()
            t.pause()
            t.flush()
            t.release()
        }
        thread?.join(JOIN_MS)
    }

    /** Writer thread: moves [pending] into [t] without ever blocking while holding the lock. */
    private fun feed(t: AudioTrack) {
        while (true) {
            val wrote: Int
            lock.withLock {
                while (track === t && pending.isEmpty()) hasData.await()
                if (track !== t) return
                val head = pending.first()
                wrote = t.write(head, headOffset, head.size - headOffset, AudioTrack.WRITE_NON_BLOCKING)
                if (wrote < 0) return // the track is dead; the player hears nothing more
                headOffset += wrote
                if (headOffset == head.size) {
                    pending.removeFirst()
                    headOffset = 0
                }
            }
            if (wrote == 0) Thread.sleep(FULL_WAIT_MS) // the track's buffer is full
        }
    }

    private companion object {
        const val JOIN_MS = 200L
        const val FULL_WAIT_MS = 10L
    }
}
