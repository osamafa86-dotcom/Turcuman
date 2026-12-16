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
     */
    fun start(onFrame: (ByteArray) -> Unit): Boolean

    /** Stops and releases the microphone; once this returns no frame reaches `onFrame`. */
    fun stop()
}

/**
 * [AudioRecord] from the voice-communication source, with the platform echo canceller and noise suppressor when
 * the phone has them. Reads run on their own thread; frames are posted to the thread that called [start].
 * Call [start] and [stop] from that one thread.
 */
class MicCapture(private val chunker: FrameChunker = FrameChunker()) : Mic {
    private var running: Running? = null

    private class Running(val record: AudioRecord, val effects: List<AudioEffect>, val thread: Thread) {
        @Volatile var active = true
    }

    @SuppressLint("MissingPermission") // the conversation screen opens only with RECORD_AUDIO granted
    override fun start(onFrame: (ByteArray) -> Unit): Boolean {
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
        val thread = Thread({ capture(run, handler, onFrame) }, "tercuman-mic")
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

    /** Capture thread: reads, cuts into frames, posts each frame unless [run] has been stopped by then. */
    private fun capture(run: Running, handler: Handler, onFrame: (ByteArray) -> Unit) {
        val buffer = ByteArray(FRAME_BYTES)
        while (run.active) {
            val n = run.record.read(buffer, 0, buffer.size)
            if (n <= 0) {
                if (n < 0) return // an error (the device went away): the thread ends; stop() still releases
                continue
            }
            if (!run.active) return
            for (frame in chunker.push(buffer, n)) {
                handler.post { if (run.active) onFrame(frame) }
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
    }
}
