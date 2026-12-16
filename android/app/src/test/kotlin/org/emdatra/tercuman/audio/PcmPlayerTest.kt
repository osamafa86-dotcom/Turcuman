package org.emdatra.tercuman.audio

import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.emdatra.tercuman.audio.PlaybackEvent.Ended
import org.emdatra.tercuman.audio.PlaybackEvent.Started
import org.emdatra.tercuman.core.AudioEvent
import org.junit.Test

/** A sink whose playback position the test moves; it records every call made to it. */
private class FakeSink : PcmSink {
    val calls = mutableListOf<String>()
    var played = 0L

    /** Whether the next [open] works. */
    var canOpen = true
    override var canPlay = false

    override fun open(sampleRate: Int) {
        calls += "open $sampleRate"
        played = 0
        canPlay = canOpen
    }

    override fun write(pcm: ByteArray) {
        calls += "write ${pcm.size}"
    }

    override fun framesPlayed(): Long = played

    override fun flush() {
        calls += "flush"
        played = 0
    }

    override fun release() {
        calls += "release"
        played = 0
        canPlay = false
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class PcmPlayerTest {
    private val sink = FakeSink()
    private val events = mutableListOf<PlaybackEvent>()

    private fun TestScope.newPlayer(): PcmPlayer {
        val player = PcmPlayer(sink, backgroundScope)
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) { player.events.toList(events) }
        return player
    }

    /** The sink has presented [frames] frames; the player has had time to look. */
    private fun TestScope.playTo(frames: Long) {
        sink.played = frames
        advanceTimeBy(100)
        runCurrent()
    }

    private fun PcmPlayer.utterance(id: String, vararg chunkBytes: Int, end: Boolean = true) {
        handle(AudioEvent.Start(id, 24_000))
        for (n in chunkBytes) handle(AudioEvent.Chunk(id, ByteArray(n)))
        if (end) handle(AudioEvent.End(id))
    }

    @Test fun `Started is emitted when the first frame of an id has played, Ended when all of its frames have`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800, 4800)
        assertEquals(listOf("open 24000", "write 4800", "write 4800"), sink.calls)

        playTo(0)
        assertEquals(emptyList(), events)
        playTo(1)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)
        playTo(4799)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)
        playTo(4800)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
        playTo(4800)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
    }

    @Test fun `Ended waits for the end of the id even when every frame received so far has played`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800, end = false)
        playTo(2400)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)

        player.handle(AudioEvent.End("u1"))
        playTo(2400)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
    }

    @Test fun `two utterances queue - Ended u1 comes before Started u2`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800, 4800)
        player.utterance("r1", 4800) // a replay id is played and reported like any other
        assertEquals(listOf("open 24000", "write 4800", "write 4800", "write 4800"), sink.calls)

        playTo(1)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)
        playTo(4800)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
        playTo(4801)
        assertEquals(listOf(Started("u1"), Ended("u1"), Started("r1")), events)
        playTo(7200)
        assertEquals(listOf(Started("u1"), Ended("u1"), Started("r1"), Ended("r1")), events)
    }

    @Test fun `a jump over a whole utterance still reports it, in order`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800)
        player.utterance("u2", 4800)
        playTo(3000)
        assertEquals(listOf(Started("u1"), Ended("u1"), Started("u2")), events)
    }

    @Test fun `an utterance without audio is never reported`() = runTest {
        val player = newPlayer()
        player.utterance("u1")
        player.utterance("u2", 4800)
        playTo(1)
        assertEquals(listOf<PlaybackEvent>(Started("u2")), events)
        playTo(2400)
        assertEquals(listOf(Started("u2"), Ended("u2")), events)
    }

    @Test fun `Stop flushes the sink and emits Ended for the playing id only once`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800, end = false)
        playTo(10)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)

        player.handle(AudioEvent.Stop("u1"))
        assertEquals("flush", sink.calls.last())
        assertEquals(listOf(Started("u1"), Ended("u1")), events)

        player.handle(AudioEvent.End("u1"))
        player.handle(AudioEvent.Stop("u1"))
        playTo(2400)
        player.stopAll()
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
    }

    @Test fun `Stop of the playing id keeps the utterance queued behind it`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800)
        player.utterance("u2", 4800)
        playTo(10)
        sink.calls.clear()

        player.handle(AudioEvent.Stop("u1"))
        assertEquals(listOf("flush", "write 4800"), sink.calls)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)

        playTo(1)
        assertEquals(listOf(Started("u1"), Ended("u1"), Started("u2")), events)
        playTo(2400)
        assertEquals(listOf(Started("u1"), Ended("u1"), Started("u2"), Ended("u2")), events)
    }

    @Test fun `Stop of an id queued behind the playing one leaves the playing one where it was`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800)
        player.utterance("u2", 4800)
        playTo(1000)
        sink.calls.clear()

        player.handle(AudioEvent.Stop("u2"))
        // u2's frames were already in the sink: flushed, and u1 written again from frame 1000 (byte 2000).
        assertEquals(listOf("flush", "write 2800"), sink.calls)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)

        playTo(1400)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
        playTo(5000)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
    }

    @Test fun `chunks for an id that was stopped are discarded`() = runTest {
        val player = newPlayer()
        player.handle(AudioEvent.Start("u1", 24_000))
        player.handle(AudioEvent.Chunk("u1", ByteArray(4800)))
        player.handle(AudioEvent.Stop("u1"))
        sink.calls.clear()

        player.handle(AudioEvent.Chunk("u1", ByteArray(4800)))
        player.handle(AudioEvent.End("u1"))
        playTo(2400)
        assertEquals(emptyList(), sink.calls)
        assertEquals(emptyList(), events) // u1 had not started: nothing to report
    }

    @Test fun `Stop without an id silences everything, reports the playing id once and releases the sink`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800)
        player.utterance("u2", 4800)
        playTo(10)

        player.handle(AudioEvent.Stop(null))
        assertEquals("release", sink.calls.last())
        assertEquals(listOf(Started("u1"), Ended("u1")), events)

        player.handle(AudioEvent.Chunk("u2", ByteArray(4800)))
        player.stopAll()
        playTo(5000)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)

        sink.calls.clear()
        player.utterance("u3", 4800)
        assertEquals(listOf("open 24000", "write 4800"), sink.calls)
        playTo(1)
        assertEquals(listOf(Started("u1"), Ended("u1"), Started("u3")), events)
    }

    @Test fun `a new sample rate reopens the sink`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800, end = false)
        playTo(1)
        sink.calls.clear()

        player.handle(AudioEvent.Start("u2", 16_000))
        assertEquals(listOf("release", "open 16000"), sink.calls)
        assertEquals(listOf(Started("u1"), Ended("u1")), events)
    }

    @Test fun `a sink that cannot open keeps nothing and reports nothing, and the next Start opens it again`() = runTest {
        sink.canOpen = false
        val player = newPlayer()
        player.utterance("u1", 4800, 4800)
        assertEquals(listOf("open 24000"), sink.calls)
        assertEquals(0, player.heldBytes)
        assertFalse(player.watching)
        playTo(5000)
        assertEquals(emptyList(), events)

        sink.canOpen = true
        sink.calls.clear()
        player.utterance("u2", 4800)
        assertEquals(listOf("open 24000", "write 4800"), sink.calls)
        assertTrue(player.watching)
        playTo(1)
        assertEquals(listOf<PlaybackEvent>(Started("u2")), events)
        playTo(2400)
        assertEquals(listOf(Started("u2"), Ended("u2")), events)
    }

    @Test fun `a sink that fails mid-utterance - nothing is held or reported any more, and the next Start plays again`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800, end = false)
        playTo(10)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)
        assertEquals(4800, player.heldBytes)

        sink.canPlay = false // a write failed for good
        sink.calls.clear()
        player.handle(AudioEvent.Chunk("u1", ByteArray(4800)))
        player.handle(AudioEvent.End("u1"))
        assertEquals(emptyList(), sink.calls)
        assertEquals(0, player.heldBytes)
        playTo(2400)
        assertFalse(player.watching)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events) // cut off: no Ended (the engine closes it)

        player.utterance("u2", 4800)
        assertEquals(listOf("open 24000", "write 4800"), sink.calls)
        playTo(1)
        playTo(2400)
        assertEquals(listOf(Started("u1"), Started("u2"), Ended("u2")), events)
    }

    @Test fun `a failure seen while only watching drops everything queued and stops the watcher`() = runTest {
        val player = newPlayer()
        player.utterance("u1", 4800)
        player.utterance("u2", 4800)
        playTo(1)
        assertEquals(9600, player.heldBytes)

        sink.canPlay = false
        playTo(3000)
        assertEquals(0, player.heldBytes)
        assertFalse(player.watching)
        assertEquals(listOf<PlaybackEvent>(Started("u1")), events)
    }
}
