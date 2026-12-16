package org.emdatra.tercuman.audio

import android.Manifest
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
    private val mic = MicCapture()

    init {
        shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(Manifest.permission.RECORD_AUDIO)
        // Reads of 1000 bytes of a rising count: frames must cut them into 1280-byte frames, in order.
        var next = 0
        val source = object : ShadowAudioRecord.AudioRecordSource {
            override fun readInByteArray(audioData: ByteArray, offsetInBytes: Int, sizeInBytes: Int, isBlocking: Boolean): Int {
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

    /** Runs what the capture thread posted to the main thread until [count] frames have come, or 5 s pass. */
    private fun awaitFrames(count: Int) {
        val deadline = System.currentTimeMillis() + 5_000
        while (frames.size < count && System.currentTimeMillis() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
    }

    @Test fun `frames of 1280 bytes come in order on the thread that started the microphone`() {
        assertTrue(mic.start { frames += it; threads += Thread.currentThread() })
        awaitFrames(3)
        assertTrue(frames.size >= 3, "frames: ${frames.size}")
        frames.forEach { assertEquals(1280, it.size) }
        val bytes = frames.take(3).flatMap { it.toList() }
        assertEquals((0 until 3840).map { it.toByte() }, bytes)
        assertEquals(setOf(Thread.currentThread()), threads)
    }

    @Test fun `no frame arrives after stop`() {
        assertTrue(mic.start { frames += it })
        awaitFrames(2)
        mic.stop()
        val count = frames.size
        Thread.sleep(50)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(count, frames.size)
    }

    @Test fun `start while running keeps the one microphone, and it can start again after stop`() {
        assertTrue(mic.start { frames += it })
        assertTrue(mic.start { frames += it })
        mic.stop()
        frames.clear()
        assertTrue(mic.start { frames += it })
        awaitFrames(1)
        assertEquals(1280, frames.first().size)
    }
}
