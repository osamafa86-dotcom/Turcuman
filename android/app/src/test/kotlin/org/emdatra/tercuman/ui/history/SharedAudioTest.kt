package org.emdatra.tercuman.ui.history

import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotSame
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.job
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.audio.AudioInterruption
import org.emdatra.tercuman.audio.PlaybackEvent
import org.emdatra.tercuman.core.ClientMsg
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.PlaybackState
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.data.MemoryHistoryStore
import org.emdatra.tercuman.data.MemorySettingsStore
import org.emdatra.tercuman.ui.conversation.ConversationViewModel
import org.emdatra.tercuman.ui.conversation.FakeMic
import org.emdatra.tercuman.ui.conversation.FakePlayer
import org.emdatra.tercuman.ui.conversation.FakeRoute
import org.emdatra.tercuman.ui.conversation.READY
import org.emdatra.tercuman.ui.conversation.audioStart
import org.emdatra.tercuman.ui.conversation.typeOf
import org.emdatra.tercuman.ui.conversation.wire
import org.junit.Test

/**
 * The conversation logic and the saved-conversation replay share one session slot, one player and one route
 * (iOS ruling I37). Ported from the iPhone core's `SharedAudioTests`.
 */
@OptIn(ExperimentalCoroutinesApi::class)
private class World(val test: TestScope) {
    val log = mutableListOf<String>()
    val slot = SessionSlot()
    val mic = FakeMic(log)
    val player = FakePlayer(log)
    val route = FakeRoute(log)
    val settings = MemorySettingsStore()
    val conversationConnections = mutableListOf<ScriptedTransport>()
    val replayConnections = mutableListOf<ScriptedTransport>()
    private val clock: () -> Long = { test.testScheduler.currentTime }
    private fun scope() = CoroutineScope(SupervisorJob(test.backgroundScope.coroutineContext.job) + UnconfinedTestDispatcher(test.testScheduler))
    private val screens = scope()

    val conversation = ConversationViewModel(
        sessions = { s, hello, pair, initial ->
            SessionClient({ ScriptedTransport(clock).also { conversationConnections += it } }, s, hello, pair, initial, jitter = { 1.0 })
        },
        slot = slot,
        mic = mic,
        player = player,
        route = route,
        settingsStore = settings,
        history = MemoryHistoryStore(),
        strings = Strings.load(),
        now = { 1_000_000L },
        scope = scope(),
        saveScope = scope(),
    )

    init {
        test.runCurrent()
    }

    fun replayController() = ReplayController(
        pair = LanguagePair(Lang.ar, Lang.tr),
        exchanges = RENT,
        sessions = { s, hello, pair, initial ->
            SessionClient({ ScriptedTransport(clock).also { replayConnections += it } }, s, hello, pair, initial, jitter = { 1.0 })
        },
        slot = slot,
        player = player,
        route = route,
        settingsStore = settings,
        scope = screens,
        clock = clock,
    ).also { test.runCurrent() }

    val conversationLast get() = conversationConnections.last()
    val replayLast get() = replayConnections.last()

    private fun text(t: ScriptedTransport, json: String) {
        t.listener.onText(json)
        test.runCurrent()
    }

    fun report(event: PlaybackEvent) {
        player.report(event)
        test.runCurrent()
    }

    /** The conversation was on screen and online, then the history was opened over it. */
    fun conversationThenHistory() {
        conversation.onVisible()
        test.runCurrent()
        text(conversationLast, READY)
        conversation.onHidden()
        test.runCurrent()
    }

    /** [replay] opens its session and line 0 plays. */
    fun replaying(replay: ReplayController) {
        replay.replay(0)
        test.runCurrent()
        text(replayLast, READY)
        text(replayLast, audioStart("r1"))
        report(PlaybackEvent.Started("r1"))
    }

    /** The conversation is shown again and online. */
    fun conversationBack() {
        conversation.onVisible()
        test.runCurrent()
        text(conversationLast, READY)
    }

    /** The conversation, back on screen, has the player, the route and the microphone. */
    fun expectConversationOwnsTheAudio(replayTexts: Int) {
        assertTrue(route.acquired)
        assertTrue(mic.running)
        val c = conversationLast
        text(c, audioStart("u1"))
        report(PlaybackEvent.Started("u1"))
        assertEquals(wire(ClientMsg.Playback("u1", PlaybackState.started)), c.texts.last())
        report(PlaybackEvent.Ended("u1"))
        assertEquals(wire(ClientMsg.Playback("u1", PlaybackState.ended)), c.texts.last())
        assertTrue(route.interrupt(AudioInterruption.Began))
        test.runCurrent()
        assertEquals(wire(ClientMsg.Pause), c.texts.last())
        assertFalse(mic.running)
        assertEquals(replayTexts, replayLast.texts.size)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class SharedAudioTest {
    @Test
    fun `the conversation shown before the replay is shut down keeps the audio`() = runTest {
        val world = World(this)
        world.conversationThenHistory()
        val replay = world.replayController()
        world.replaying(replay)
        assertEquals(0, replay.ui.value.playing)
        val stops = world.player.stopAlls

        world.conversationBack()

        // The replay lost the slot: its session is closed and its audio stopped.
        assertEquals(BYE, world.replayLast.texts.last())
        assertTrue(world.replayLast.closed)
        assertEquals(stops + 1, world.player.stopAlls)
        assertNull(replay.ui.value.playing)
        assertNull(replay.ui.value.waiting)
        assertNull(replay.ui.value.caption)
        val replayTexts = world.replayLast.texts.size
        val releases = world.route.releases

        replay.shutDown()
        runCurrent()
        assertEquals(stops + 1, world.player.stopAlls)
        assertTrue(world.route.acquired)
        assertEquals(releases, world.route.releases)
        assertEquals(replayTexts, world.replayLast.texts.size)
        world.expectConversationOwnsTheAudio(replayTexts)
    }

    @Test
    fun `the usual order ends the same way`() = runTest {
        val world = World(this)
        world.conversationThenHistory()
        val replay = world.replayController()
        world.replaying(replay)
        val stops = world.player.stopAlls

        replay.shutDown()
        runCurrent()
        assertEquals(BYE, world.replayLast.texts.last())
        assertEquals(stops + 1, world.player.stopAlls)
        assertFalse(world.route.acquired)
        world.conversationBack()

        assertNull(replay.ui.value.playing)
        assertNull(replay.ui.value.waiting)
        assertNull(replay.ui.value.caption)
        world.expectConversationOwnsTheAudio(world.replayLast.texts.size)
    }

    @Test
    fun `a second replay controller closes the first without its shut-down`() = runTest {
        val world = World(this)
        world.conversationThenHistory()
        val first = world.replayController()
        world.replaying(first)
        val firstConnection = world.replayLast
        val releases = world.route.releases

        val second = world.replayController()
        second.replay(1)
        runCurrent()
        // The first lost the slot: closed, its audio stopped and its route acquisition released, before the second
        // acquired the route.
        assertEquals(BYE, firstConnection.texts.last())
        assertTrue(firstConnection.closed)
        assertNull(first.ui.value.playing)
        assertEquals(releases + 1, world.route.releases)
        assertTrue(world.route.acquired)
        world.replayLast.listener.onText(READY)
        runCurrent()
        assertNotSame(firstConnection, world.replayLast)
        assertEquals(speakText("r1", RENT[1].target, Lang.ar), world.replayLast.texts.last())
        world.replayLast.listener.onText(audioStart("r1"))
        runCurrent()
        world.report(PlaybackEvent.Started("r1"))
        assertEquals(1, second.ui.value.playing)
        assertEquals(playbackText("r1", PlaybackState.started), world.replayLast.texts.last())
        assertEquals(1, firstConnection.playbacks.size) // its own r1 only

        // The first is dropped without `shutDown()`; the second is left as usual; the conversation gets its events.
        second.shutDown()
        runCurrent()
        world.conversationBack()
        world.expectConversationOwnsTheAudio(world.replayLast.texts.size)
        assertNull(first.ui.value.playing)
    }

    @Test
    fun `no connection of the conversation ever carries a playback for a replay's id`() = runTest {
        val world = World(this)
        world.conversationThenHistory()
        val replay = world.replayController()
        world.replaying(replay)

        // The conversation takes the slot back: the replay's close empties the player, which ends r1.
        world.conversationBack()
        // The conversation's session is online at this point; a late end of the replay's id still reaches nobody.
        world.report(PlaybackEvent.Ended("r1"))
        world.report(PlaybackEvent.Started("r1"))
        world.report(PlaybackEvent.Ended("r1"))
        replay.shutDown()
        runCurrent()
        world.report(PlaybackEvent.Ended("r1"))

        val playbacks = world.conversationConnections.flatMap { it.texts }.filter { typeOf(it) == "playback" }
        assertEquals(emptyList(), playbacks)
        // The conversation's own ids are still reported.
        world.expectConversationOwnsTheAudio(world.replayLast.texts.size)
    }

    @Test
    fun `while the replay holds the slot the conversation sends nothing for the player's events`() = runTest {
        val world = World(this)
        world.conversationThenHistory()
        val conversationConnection = world.conversationLast
        val sent = conversationConnection.texts.size
        val replay = world.replayController()
        world.replaying(replay)
        world.report(PlaybackEvent.Ended("r1"))
        assertTrue(world.route.interrupt(AudioInterruption.Began))
        runCurrent()
        // The conversation's own session said `bye` when the slot was taken, and nothing after it.
        assertEquals(listOf(BYE), conversationConnection.texts.drop(sent))
        assertEquals(1, world.conversationConnections.size)
        replay.shutDown()
    }
}
