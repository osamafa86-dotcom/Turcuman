package org.emdatra.tercuman.audio

import java.io.ByteArrayOutputStream
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import org.junit.After
import org.junit.Test

/** A track that takes at most [maxPerWrite] bytes a call, none while [full], and fails every write once [dead]. */
private class FakeTrack : Track {
    val calls: MutableList<String> = java.util.Collections.synchronizedList(mutableListOf())
    private val received = ByteArrayOutputStream()
    private val sizes = mutableListOf<Int>()

    @Volatile var maxPerWrite = Int.MAX_VALUE

    @Volatile var full = false

    @Volatile var dead = false

    @Volatile var writesAfterRelease = 0

    fun received(): List<Byte> = synchronized(this) { received.toByteArray().toList() }

    fun sizes(): List<Int> = synchronized(this) { sizes.toList() }

    override fun play() {
        calls += "play"
    }

    override fun write(bytes: ByteArray, offset: Int, size: Int): Int {
        if ("release" in calls) writesAfterRelease++
        if (dead) return -32 // AudioTrack.ERROR_DEAD_OBJECT
        if (full) return 0
        val n = minOf(size, maxPerWrite)
        synchronized(this) {
            received.write(bytes, offset, n)
            sizes += n
        }
        return n
    }

    override fun pause() {
        calls += "pause"
    }

    override fun flush() {
        calls += "flush"
    }

    override fun release() {
        calls += "release"
    }

    override fun position(): Long = 0
}

class AudioTrackSinkTest {
    private val tracks = ArrayDeque<FakeTrack?>()
    private val sink = AudioTrackSink { tracks.removeFirst() }

    @After fun tearDown() = sink.release()

    private fun eventually(what: String, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + 3_000
        while (!condition()) {
            check(System.currentTimeMillis() < deadline) { "never: $what" }
            Thread.sleep(2)
        }
    }

    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    private fun openWith(track: FakeTrack?): FakeTrack? {
        tracks.addLast(track)
        sink.open(24_000)
        return track
    }

    @Test fun `partial writes - every byte reaches the track once, in order`() {
        val track = openWith(FakeTrack().apply { maxPerWrite = 300 })!!
        val first = ByteArray(1280) { it.toByte() }
        val second = ByteArray(1280) { (it * 7).toByte() }
        sink.write(first)
        sink.write(second)
        eventually("2560 bytes written") { track.received().size == 2560 }
        assertEquals((first + second).toList(), track.received())
        assertTrue(track.sizes().all { it <= 300 })
        assertEquals(0, sink.pendingBytes)
    }

    @Test fun `an odd byte waits for the next write - the track only ever gets whole frames`() {
        val track = openWith(FakeTrack())!!
        sink.write(bytes(1, 2, 3))
        eventually("first frame") { track.received().size == 2 }
        assertEquals(1, sink.pendingBytes) // the carried byte
        sink.write(bytes(4, 5, 6))
        eventually("all six bytes") { track.received().size == 6 }
        assertEquals(bytes(1, 2, 3, 4, 5, 6).toList(), track.received())
        assertTrue(track.sizes().all { it % 2 == 0 }, "sizes ${track.sizes()}")
    }

    @Test fun `flush drops pending audio and the carried byte, and restarts the track`() {
        val track = openWith(FakeTrack().apply { full = true })!!
        sink.write(bytes(1, 2, 3, 4))
        sink.write(bytes(9))
        assertEquals(5, sink.pendingBytes)

        sink.flush()
        assertEquals(0, sink.pendingBytes)
        assertEquals(listOf("play", "pause", "flush", "play"), track.calls.toList())

        track.full = false
        sink.write(bytes(7, 8))
        eventually("two bytes") { track.received().size >= 2 }
        Thread.sleep(30)
        assertEquals(bytes(7, 8).toList(), track.received())
    }

    @Test fun `release ends the writer thread and drops later writes`() {
        val track = openWith(FakeTrack())!!
        sink.write(bytes(1, 2))
        eventually("written") { track.received().size == 2 }
        val writer = assertNotNull(sink.writerThread)

        sink.release()
        writer.join(1_000)
        assertFalse(writer.isAlive)
        assertTrue("release" in track.calls)
        assertFalse(sink.canPlay)
        sink.write(bytes(3, 4))
        assertEquals(0, sink.pendingBytes)
        assertEquals(0, track.writesAfterRelease)
    }

    @Test fun `a write the track refuses for good - the writer ends, the track is released, and the sink holds nothing`() {
        val track = openWith(FakeTrack().apply { dead = true })!!
        assertTrue(sink.canPlay)
        sink.write(bytes(1, 2, 3, 4))
        eventually("failure seen") { !sink.canPlay }
        val writer = assertNotNull(sink.writerThread)
        writer.join(1_000)
        assertFalse(writer.isAlive)
        assertTrue("release" in track.calls)
        assertEquals(0, sink.pendingBytes)

        sink.write(bytes(5, 6))
        assertEquals(0, sink.pendingBytes)
        assertEquals(0, sink.framesPlayed())

        // A later open tries again and plays.
        val next = openWith(FakeTrack())!!
        assertTrue(sink.canPlay)
        sink.write(bytes(7, 8))
        eventually("played again") { next.received().size == 2 }
    }

    @Test fun `a track that cannot be built - nothing plays, nothing is held, nothing throws`() {
        openWith(null)
        assertFalse(sink.canPlay)
        assertNull(sink.writerThread)
        sink.write(bytes(1, 2, 3, 4))
        assertEquals(0, sink.pendingBytes)
        assertEquals(0, sink.framesPlayed())
        sink.flush()
        sink.release()

        val next = openWith(FakeTrack())!!
        assertTrue(sink.canPlay)
        sink.write(bytes(1, 2))
        eventually("played") { next.received().size == 2 }
    }
}
