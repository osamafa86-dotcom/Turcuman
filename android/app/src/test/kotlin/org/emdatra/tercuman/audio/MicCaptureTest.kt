package org.emdatra.tercuman.audio

import android.Manifest
import android.media.AudioRecord
import android.os.Looper
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.After
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.ShadowAudioRecord

@RunWith(RobolectricTestRunner::class)
class MicCaptureTest {
    private val frames = mutableListOf<ByteArray>()
    private val threads = mutableSetOf<Thread>()
    private val stopped = mutableListOf<Thread>()
    private val mic = MicCapture()

    /** What the next read gives: audio (a rising count), an error, or nothing; set by a test. */
    @Volatile private var reads: Reads = Reads.Audio

    /** Every read the capture thread has made. */
    @Volatile private var readCount = 0

    private enum class Reads { Audio, Failing, Empty, EmptyEveryOther }

    init {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.RECORD_AUDIO)
        // Reads of 1000 bytes of a rising count: frames must cut them into 1280-byte frames, in order.
        var next = 0
        val source = object : ShadowAudioRecord.AudioRecordSource {
            override fun readInByteArray(audioData: ByteArray, offsetInBytes: Int, sizeInBytes: Int, isBlocking: Boolean): Int {
                val count = ++readCount
                when (reads) {
                    Reads.Failing -> return AudioRecord.ERROR_DEAD_OBJECT
                    Reads.Empty -> return 0
                    Reads.EmptyEveryOther -> if (count % 2 == 0) return 0
                    Reads.Audio -> {}
                }
                Thread.sleep(2)
                val n = minOf(1000, sizeInBytes)
                for (i in 0 until n) audioData[offsetInBytes + i] = (next++).toByte()
                return n
            }
        }
        ShadowAudioRecord.setSourceProvider { source }
    }

    @After fun tearDown() {
        mic.stop()
        ShadowAudioRecord.clearSource()
    }

    private fun start(): Boolean =
        mic.start(onFrame = { frames += it; threads += Thread.currentThread() }, onStopped = { stopped += Thread.currentThread() })

    /** Runs what the capture thread posted to the main thread until [done], or 5 s pass. */
    private fun await(done: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 5_000
        while (!done() && System.currentTimeMillis() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
    }

    private fun awaitFrames(count: Int) = await { frames.size >= count }

    /** Lets the capture thread run for [ms] and the main thread take what it posted. */
    private fun settle(ms: Long = 50) {
        Thread.sleep(ms)
        shadowOf(Looper.getMainLooper()).idle()
    }

    @Test fun `frames of 1280 bytes come in order on the thread that started the microphone`() {
        assertTrue(start())
        awaitFrames(3)
        assertTrue(frames.size >= 3, "frames: ${frames.size}")
        frames.forEach { assertEquals(1280, it.size) }
        val bytes = frames.take(3).flatMap { it.toList() }
        assertEquals((0 until 3840).map { it.toByte() }, bytes)
        assertEquals(setOf(Thread.currentThread()), threads)
    }

    @Test fun `no frame arrives after stop`() {
        assertTrue(start())
        awaitFrames(2)
        mic.stop()
        val count = frames.size
        settle()
        assertEquals(count, frames.size)
    }

    @Test fun `start while running keeps the one microphone, and it can start again after stop`() {
        assertTrue(start())
        assertTrue(start())
        mic.stop()
        frames.clear()
        assertTrue(start())
        awaitFrames(1)
        assertEquals(1280, frames.first().size)
    }

    // --- capture that stops by itself (review I3; the iPhone's Mic.onStopped) ---

    @Test fun `a read that fails after capture started is reported once, on the thread that started the microphone, and ends capture`() {
        assertTrue(start())
        awaitFrames(2)
        reads = Reads.Failing
        await { stopped.isNotEmpty() }
        assertEquals(listOf(Thread.currentThread()), stopped)
        val count = frames.size
        settle()
        assertEquals(count, frames.size, "no frame after the report")
        assertEquals(1, stopped.size, "reported once")

        mic.stop() // what the conversation does next: nothing is left to stop, and nothing more is reported
        settle()
        assertEquals(1, stopped.size)

        reads = Reads.Audio // the microphone is off until the next start, which opens it afresh
        frames.clear()
        assertTrue(start())
        awaitFrames(1)
        assertEquals(1280, frames.first().size)
        assertEquals(1, stopped.size)
    }

    @Test fun `reads that give nothing for about a second end capture and are reported, without spinning`() {
        reads = Reads.Empty
        assertTrue(start())
        await { stopped.isNotEmpty() }
        assertEquals(1, stopped.size)
        val made = readCount
        assertTrue(made in 2..100, "the capture thread waits between empty reads: $made reads")
        settle()
        assertEquals(made, readCount, "and reads no more")
        assertEquals(emptyList(), frames)
    }

    @Test fun `empty reads among audio are waited out and not reported`() {
        reads = Reads.EmptyEveryOther
        assertTrue(start())
        awaitFrames(5)
        assertTrue(frames.size >= 5, "frames: ${frames.size}")
        assertEquals(emptyList(), stopped)
    }

    @Test fun `a stop the app asked for is never reported, even when a read fails as it stops`() {
        assertTrue(start())
        awaitFrames(2)
        mic.stop()
        settle()
        assertTrue(start())
        awaitFrames(3)
        reads = Reads.Failing
        mic.stop() // a read may fail before the stop is seen: its report must not come
        settle(200)
        assertEquals(emptyList(), stopped)
    }
}
