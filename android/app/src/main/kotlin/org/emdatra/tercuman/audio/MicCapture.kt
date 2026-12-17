package org.emdatra.tercuman.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AudioEffect
import android.media.audiofx.NoiseSuppressor
import android.os.Handler
import android.os.Looper
import org.emdatra.tercuman.core.FrameChunker

/** The microphone; [MicCapture] on a phone, a fake in view-model tests. */
interface Mic {
    /**
     * Starts capture; [onFrame] gets each 40 ms frame (PCM s16le mono 16 000 Hz, 1280 bytes) on the calling
     * thread, which must have a looper (the main thread). False if the microphone cannot be opened. True, with
     * nothing changed, if it is already running.
     *
     * [onStopped] is called once, on that thread, when capture then stops by itself (the device failed or went
     * away; the iPhone's `Mic.onStopped`): the microphone is off and released from then on, as after [stop], until
     * the next start, and no frame reaches [onFrame] after it. A [stop] is never reported, nor anything after it.
     */
    fun start(onFrame: (ByteArray) -> Unit, onStopped: () -> Unit): Boolean

    /** Stops and releases the microphone; once this returns no frame reaches `onFrame` and nothing reaches `onStopped`. */
    fun stop()
}

/**
 * [AudioRecord] from the voice-communication source, with the platform echo canceller and noise suppressor when
 * the phone has them. Reads run on their own thread; frames, and the report that capture stopped by itself, are
 * posted to the thread that called [start]. Call [start] and [stop] from that one thread.
 *
 * A read that fails (a negative count) ends capture. A read of 0 bytes is a blocking read that came back with
 * nothing: the platform documents that a blocking read waits for all it asked for, so it comes back short only when
 * recording stops or stalls. It is waited out ([EMPTY_READ_WAIT_MS] before the next read, so the thread never spins)
 * in case it was brief; [MAX_EMPTY_READS] of them in a row, about a second without audio, end capture too.
 */
class MicCapture(private val chunker: FrameChunker = FrameChunker()) : Mic {
    private var running: Running? = null

    private class Running(val record: AudioRecord, val effects: List<AudioEffect>, val thread: Thread) {
        @Volatile var active = true
    }

    @SuppressLint("MissingPermission") // the conversation screen opens only with RECORD_AUDIO granted
    override fun start(onFrame: (ByteArray) -> Unit, onStopped: () -> Unit): Boolean {
        if (running != null) return true
        val minBytes = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL, ENCODING)
        if (minBytes <= 0) return false
        val record = try {
            AudioRecord(MediaRecorder.AudioSource.VOICE_COMMUNICATION, SAMPLE_RATE, CHANNEL, ENCODING, maxOf(minBytes, FRAME_BYTES * 4))
        } catch (e: RuntimeException) { // SecurityException without the permission, IllegalArgumentException
            return false
        }
        if (record.state != AudioRecord.STATE_INITIALIZED) {
            record.release()
            return false
        }
        val effects = listOfNotNull(
            effect({ AcousticEchoCanceler.isAvailable() }) { AcousticEchoCanceler.create(record.audioSessionId) },
            effect({ NoiseSuppressor.isAvailable() }) { NoiseSuppressor.create(record.audioSessionId) },
        )
        try {
            record.startRecording()
        } catch (e: IllegalStateException) {
            effects.forEach { it.release() }
            record.release()
            return false
        }
        if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
            effects.forEach { it.release() }
            record.release()
            return false
        }
        chunker.reset()
        val handler = Handler(Looper.myLooper() ?: Looper.getMainLooper())
        lateinit var run: Running
        val thread = Thread({ capture(run, handler, onFrame, onStopped) }, "tercuman-mic")
        run = Running(record, effects, thread)
        running = run
        thread.start()
        return true
    }

    override fun stop() {
        val run = running ?: return
        running = null
        run.active = false
        try {
            run.record.stop() // returns a blocked read at once
        } catch (e: IllegalStateException) {
            // already stopped
        }
        run.thread.join(JOIN_MS)
        run.effects.forEach { it.release() }
        run.record.release()
        chunker.reset()
    }

    /**
     * Capture thread: reads, cuts into frames, posts each frame unless [run] has been stopped by then. When capture
     * stops by itself it posts [onStopped], which runs only if [run] is still the running capture: a [stop] asked for
     * meanwhile wins, and is not reported.
     */
    private fun capture(run: Running, handler: Handler, onFrame: (ByteArray) -> Unit, onStopped: () -> Unit) {
        val buffer = ByteArray(FRAME_BYTES)
        var empty = 0
        while (run.active) {
            val n = run.record.read(buffer, 0, buffer.size)
            if (!run.active) return // stopped as asked
            if (n > 0) {
                empty = 0
                for (frame in chunker.push(buffer, n)) {
                    handler.post { if (run.active) onFrame(frame) }
                }
            } else if (n < 0 || ++empty >= MAX_EMPTY_READS) {
                handler.post {
                    if (running === run) {
                        stop()
                        onStopped()
                    }
                }
                return
            } else {
                Thread.sleep(EMPTY_READ_WAIT_MS)
            }
        }
    }

    private inline fun effect(available: () -> Boolean, create: () -> AudioEffect?): AudioEffect? {
        return try {
            if (available()) create()?.apply { enabled = true } else null
        } catch (e: RuntimeException) {
            null // the phone lists the effect but cannot attach it: capture without it
        }
    }

    private companion object {
        const val SAMPLE_RATE = 16_000
        const val CHANNEL = AudioFormat.CHANNEL_IN_MONO
        const val ENCODING = AudioFormat.ENCODING_PCM_16BIT
        const val FRAME_BYTES = 1280 // 40 ms
        const val JOIN_MS = 500L

        /** Half a frame between reads that gave nothing. */
        const val EMPTY_READ_WAIT_MS = 20L

        /** Reads in a row that gave nothing, about a second, after which capture has stopped. */
        const val MAX_EMPTY_READS = 50
    }
}
