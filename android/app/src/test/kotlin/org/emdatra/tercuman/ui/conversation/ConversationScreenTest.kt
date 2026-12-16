package org.emdatra.tercuman.ui.conversation

import android.view.View
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.hasClickAction
import org.emdatra.tercuman.core.Caption
import org.emdatra.tercuman.core.CaptionKind
import org.emdatra.tercuman.core.ListenMode
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.click
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.testing.TestLifecycleOwner
import kotlin.math.abs
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import org.emdatra.tercuman.SessionSlot
import org.emdatra.tercuman.core.Connection
import org.emdatra.tercuman.core.ConversationState
import org.emdatra.tercuman.core.EndReason
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.Phase
import org.emdatra.tercuman.core.SessionClient
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.data.MemoryHistoryStore
import org.emdatra.tercuman.data.MemorySettingsStore
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.SeamState
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ConversationScreenTest {
    @get:Rule val rule = createComposeRule()

    private val s = SAMPLE_STRINGS
    private val actions = RecordingActions()
    private var ui by mutableStateOf(uiOf(ConversationState(connection = Connection.online), SeamState.Idle))

    private fun show(first: ConversationUi) {
        ui = first
        rule.setContent {
            CompositionLocalProvider(LocalStrings provides s) { ConversationScreen(ui, actions) }
        }
        rule.waitForIdle()
    }

    private val screen: DpRect get() = rule.onRoot().getBoundsInRoot()

    /** The line between the halves: the centre of the seam band (there are no system bars here). */
    private val seamY: Dp get() = screen.top + (screen.bottom - screen.top) / 2

    /** A tap at a point of the screen, in dp from its top left, hit-tested as a finger's would be. */
    private fun tapAt(x: Dp, y: Dp) {
        val (px, py) = with(rule.density) { x.toPx() to y.toPx() }
        rule.onRoot().performTouchInput { click(Offset(px, py)) }
        rule.waitForIdle()
    }

    private fun lineBounds(text: String): DpRect = rule.onNodeWithContentDescription(text, substring = true).getBoundsInRoot()

    private fun assertNear(expected: Dp, actual: Dp, what: String) =
        assertTrue(abs((expected - actual).value) < 1f, "$what: expected $expected, was $actual")

    @Test fun `the guest half is rotated 180 degrees and its controls still receive taps`() {
        show(uiOf(ConversationState(connection = Connection.online), SeamState.Idle, canReplayForGuest = true))
        val chip = rule.onNodeWithText(s.languageName(Lang.tr, Lang.tr)).getBoundsInRoot()
        // Turned over, the guest's leading edge (left) is the screen's right, and its controls row, 24 dp from the
        // seam on the guest's side, is just above the seam.
        assertTrue(chip.left > screen.right / 2, "guest chip is on the right: $chip")
        assertNear(seamY - 24.dp, chip.bottom, "guest chip bottom")
        assertNear(seamY - 64.dp, chip.top, "guest chip top")

        // The chip opens the guest's language sheet, in the guest half (above the seam); the screen keeps it.
        tapAt((chip.left + chip.right) / 2, (chip.top + chip.bottom) / 2)
        val title = rule.onNodeWithText(s.get("languages.guest.title", Lang.tr)).getBoundsInRoot()
        assertTrue(title.bottom < seamY, "guest sheet in the guest half: $title")
        assertEquals(emptyList(), actions.calls)

        // The same place mirrored, where the chip would be if the half were not turned, is not the chip: the tap
        // falls through to the seam band.
        tapAt(screen.right - (chip.left + chip.right) / 2, (chip.top + chip.bottom) / 2)
        assertEquals(listOf("toggleListening"), actions.calls)

        // The guest's speaker, at the guest's trailing edge: the screen's left.
        val speaker = rule.onNodeWithContentDescription(s.get("a11y.replay", Lang.tr)).getBoundsInRoot()
        assertTrue(speaker.right < screen.right / 2, "guest speaker is on the left: $speaker")
        tapAt((speaker.left + speaker.right) / 2, (speaker.top + speaker.bottom) / 2)
        assertEquals(listOf("toggleListening", "replayForGuest"), actions.calls)
    }

    @Test fun `tapping the seam toggles listening, history, layout and settings on the owner half call their actions`() {
        show(uiOf(ConversationState(connection = Connection.online), SeamState.Idle))
        // The seam band, at the centre of the screen, under no control.
        tapAt(screen.right / 2, seamY)
        assertEquals(listOf("toggleListening"), actions.calls)
        rule.onNodeWithContentDescription(s.get("a11y.pause", Lang.ar)).assertExists()

        rule.onNodeWithContentDescription(s.get("history.title", Lang.ar)).performClick()
        rule.onNodeWithContentDescription(s.get("a11y.layout.toHandheld", Lang.ar)).performClick()
        rule.onNodeWithContentDescription(s.get("settings.title", Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("toggleListening", "openHistory", "toggleLayout", "openSettings"), actions.calls)

        // The owner's controls row lies just below the seam: language at the leading edge (right), history,
        // layout, settings towards the left in that order.
        val history = rule.onNodeWithContentDescription(s.get("history.title", Lang.ar)).getBoundsInRoot()
        val layout = rule.onNodeWithContentDescription(s.get("a11y.layout.toHandheld", Lang.ar)).getBoundsInRoot()
        val settings = rule.onNodeWithContentDescription(s.get("settings.title", Lang.ar)).getBoundsInRoot()
        val chip = rule.onNodeWithText(s.languageName(Lang.ar, Lang.ar)).getBoundsInRoot()
        assertNear(seamY + 24.dp, history.top, "owner controls top")
        assertTrue(chip.left > history.right && history.left > layout.right && layout.left > settings.right)

        // The chip opens the owner's language sheet, in the owner half (below the seam).
        rule.onNodeWithText(s.languageName(Lang.ar, Lang.ar)).performClick()
        rule.waitForIdle()
        val title = rule.onNodeWithText(s.get("languages.mine.title", Lang.ar)).getBoundsInRoot()
        assertTrue(title.top > seamY, "owner sheet in the owner half: $title")
        assertEquals(listOf("toggleListening", "openHistory", "toggleLayout", "openSettings"), actions.calls)
    }

    @Test fun `the seam's description says pause while listening and resume while paused`() {
        show(uiOf(ConversationState(connection = Connection.online, phase = Phase.paused), SeamState.Paused))
        rule.onNodeWithContentDescription(s.get("a11y.resume", Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("toggleListening"), actions.calls)
    }

    @Test fun `the guest's speaker button calls replayForGuest and is disabled when canReplayForGuest is false`() {
        val state = replayed("rent-dialogue")
        show(uiOf(state, SeamState.Idle, canReplayForGuest = true))
        val speaker = rule.onNodeWithContentDescription(s.get("a11y.replay", Lang.tr))
        speaker.assertIsEnabled().performClick()
        rule.waitForIdle()
        assertEquals(listOf("replayForGuest"), actions.calls)

        ui = uiOf(state, SeamState.Idle, canReplayForGuest = false)
        rule.waitForIdle()
        speaker.assertIsNotEnabled().performClick()
        rule.waitForIdle()
        assertEquals(listOf("replayForGuest"), actions.calls)
    }

    @Test fun `the newest line is at each reader's edge, the far side from the seam, and the list sticks to it when a line is added`() {
        show(uiOf(replayed("rent-dialogue"), SeamState.Idle))
        // Owner half (not turned): the newest line at the bottom of the screen, 16 dp from it; older lines above it.
        val ownerNewest = lineBounds("طبعاً، هل الساعة الخامسة مناسبة لك؟")
        val ownerOlder = lineBounds("ممكن أشوفه اليوم بعد العصر؟")
        assertNear(screen.bottom - 16.dp, ownerNewest.bottom, "owner newest line bottom")
        assertTrue(ownerOlder.bottom <= ownerNewest.top && ownerOlder.top > seamY, "owner: $ownerOlder above $ownerNewest")
        // Guest half (turned over): the newest line at the top of the screen, older lines below it, towards the seam.
        val guestNewest = lineBounds("Tabii, beşte olur mu?")
        val guestOlder = lineBounds("Bugün ikindiden sonra görebilir miyim?")
        assertNear(screen.top + 16.dp, guestNewest.top, "guest newest line top")
        assertTrue(guestNewest.bottom <= guestOlder.top && guestOlder.bottom < seamY, "guest: $guestNewest above $guestOlder")

        // A long conversation scrolls; a new line comes into view at the reader's edge.
        ui = uiOf(TWELVE_STATE, SeamState.Guest)
        rule.waitForIdle()
        val added = said("u13", Who.me, "شكراً، أراك الساعة الخامسة.", "Teşekkürler, saat beşte görüşürüz.")
        ui = uiOf(TWELVE_STATE.copy(phase = Phase.idle, who = null, utterances = TWELVE + added), SeamState.Idle)
        rule.waitForIdle()
        rule.onNodeWithContentDescription(added.source, substring = true).assertIsDisplayed()
        rule.onNodeWithContentDescription(added.target, substring = true).assertIsDisplayed()
        assertNear(screen.bottom - 16.dp, lineBounds(added.source).bottom, "owner newest after a new line")
        assertNear(screen.top + 16.dp, lineBounds(added.target).top, "guest newest after a new line")
    }

    // "العصر" (0..5) is flagged on both halves; the owner's line is right-to-left, so the word is at its right,
    // after the 12 dp marker and its 12 dp gap. The guest's line, turned over, also has its first word on the right.
    private val flagged = said(
        "u1", Who.me, "العصر؟ تمام", "İkindi mi? Tamam",
        sourceFlags = listOf(Flag(1, 0, 5)), targetFlags = listOf(Flag(1, 0, 6)),
    )

    @Test fun `tapping the flagged word on the owner half opens the fix sheet, on the guest half it does nothing`() {
        show(uiOf(ConversationState(connection = Connection.online, utterances = listOf(flagged)), SeamState.Idle))
        val owner = lineBounds(flagged.source)
        tapAt(owner.right - 24.dp - 14.dp, owner.top + 22.dp)
        assertEquals(listOf("openFix u1 1"), actions.calls)
        // Beside the text, away from the flag: nothing.
        tapAt(owner.left + 8.dp, owner.top + 22.dp)
        assertEquals(listOf("openFix u1 1"), actions.calls)

        val guest = lineBounds(flagged.target)
        tapAt(guest.right - 24.dp - 14.dp, guest.bottom - 22.dp)
        assertEquals(listOf("openFix u1 1"), actions.calls)
    }

    @Test fun `talkback - each half is a pane titled with its language, each line reads speaker then text`() {
        val state = ConversationState(
            connection = Connection.online,
            utterances = listOf(flagged, said("u2", Who.guest, "Evet, hâlâ kiralık.", "نعم، ما زال للإيجار.")),
        )
        show(uiOf(state, SeamState.Idle))
        rule.onNode(SemanticsMatcher.expectValue(SemanticsProperties.PaneTitle, s.languageName(Lang.ar, Lang.ar))).assertExists()
        rule.onNode(SemanticsMatcher.expectValue(SemanticsProperties.PaneTitle, s.languageName(Lang.tr, Lang.tr))).assertExists()

        val me = s.get("a11y.speaker.me", Lang.ar)
        val guest = s.get("a11y.speaker.guest", Lang.ar)
        fun description(text: String) =
            rule.onNodeWithContentDescription(text, substring = true).fetchSemanticsNode().config[SemanticsProperties.ContentDescription].single()
        assertTrue(description(flagged.source).startsWith(me), description(flagged.source))
        assertTrue(description("نعم، ما زال للإيجار.").startsWith(guest), description("نعم، ما زال للإيجار."))
        // The guest half too, in Arabic: the screen reader belongs to the owner.
        assertTrue(description(flagged.target).startsWith(me), description(flagged.target))
        assertTrue(description("Evet, hâlâ kiralık.").startsWith(guest), description("Evet, hâlâ kiralık."))

        // A flag on the owner half is an action named for the flagged word; it opens the fix sheet with the flag's n.
        val ownerLine = rule.onNodeWithContentDescription(flagged.source, substring = true).fetchSemanticsNode()
        val action = ownerLine.config[SemanticsActions.CustomActions].single()
        assertEquals(s.get("a11y.fix", Lang.ar) + " " + "العصر", action.label)
        rule.runOnIdle { action.action() }
        assertEquals(listOf("openFix u1 1"), actions.calls)
        // The guest half offers no fix.
        val guestLine = rule.onNodeWithContentDescription(flagged.target, substring = true).fetchSemanticsNode()
        assertFalse(SemanticsActions.CustomActions in guestLine.config)
    }

    @Test fun `with an ended connection a tap on either caption or on the seam calls toggleListening once each`() {
        val ended = ConversationState(connection = Connection.offline)
        show(uiOf(ended, SeamState.Off, ended = EndReason.other))
        rule.onNodeWithText(s.get("status.ended", Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("toggleListening"), actions.calls)

        // The guest's caption, turned over: tapped where it is on the screen.
        val caption = rule.onNodeWithText(s.get("status.ended", Lang.tr)).getBoundsInRoot()
        assertTrue(caption.bottom < seamY, "guest caption above the seam: $caption")
        tapAt((caption.left + caption.right) / 2, (caption.top + caption.bottom) / 2)
        assertEquals(listOf("toggleListening", "toggleListening"), actions.calls)

        tapAt(screen.right / 2, seamY)
        assertEquals(listOf("toggleListening", "toggleListening", "toggleListening"), actions.calls)
    }

    @Test fun `the seam is hidden from a screen reader while a tap does nothing, and announced when it starts a new session`() {
        val unnamedClickable = hasClickAction() and
            SemanticsMatcher.keyNotDefined(SemanticsProperties.HideFromAccessibility) and
            SemanticsMatcher.keyNotDefined(SemanticsProperties.ContentDescription) and
            SemanticsMatcher.keyNotDefined(SemanticsProperties.Text)
        val hiddenClickable = hasClickAction() and SemanticsMatcher.keyIsDefined(SemanticsProperties.HideFromAccessibility)

        // Push-to-talk: the seam is Off for the whole mode.
        show(uiOf(ConversationState(connection = Connection.online), SeamState.Off).copy(mode = ListenMode.ptt))
        rule.onAllNodes(unnamedClickable).assertCountEquals(0)
        rule.onAllNodes(hiddenClickable).assertCountEquals(1)
        // Still a pointer target: the view-model gets the tap (A10).
        tapAt(screen.right / 2, seamY)
        assertEquals(listOf("toggleListening"), actions.calls)

        // Reconnecting: the same.
        ui = uiOf(ConversationState(connection = Connection.reconnecting), SeamState.Off)
        rule.waitForIdle()
        rule.onAllNodes(unnamedClickable).assertCountEquals(0)
        rule.onAllNodes(hiddenClickable).assertCountEquals(1)

        // Ended: a tap starts a new session, so the seam is an announced button.
        ui = uiOf(ConversationState(connection = Connection.offline), SeamState.Off, ended = EndReason.other)
        rule.waitForIdle()
        rule.onAllNodes(hiddenClickable).assertCountEquals(0)
        rule.onNodeWithContentDescription(s.get("a11y.resume", Lang.ar))
            .assert(SemanticsMatcher.keyNotDefined(SemanticsProperties.HideFromAccessibility))
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
    }

    @Test fun `a caption's icon follows what it is and its colour who is speaking, also with the seam Off in push-to-talk`() {
        val listening = uiOf(
            ConversationState(connection = Connection.online, phase = Phase.hearing, who = Who.me), SeamState.Off,
        ).copy(mode = ListenMode.ptt)
        assertEquals(CaptionLook(Who.me, "mic"), captionLook(listening.ownerCaption!!, listening.speaker))
        assertEquals(CaptionLook(Who.me, null), captionLook(listening.guestCaption!!, listening.speaker))
        val reading = uiOf(ConversationState(connection = Connection.online, phase = Phase.speaking, who = Who.guest), SeamState.Off)
        assertEquals(CaptionLook(Who.guest, "speaker"), captionLook(reading.guestCaption!!, reading.speaker))

        // Two captions with the same text keep their own icon and colour.
        assertEquals(CaptionLook(Who.me, "mic"), captionLook(Caption("same", kind = CaptionKind.listening), Who.me))
        assertEquals(CaptionLook(null, "pause"), captionLook(Caption("same", kind = CaptionKind.paused), Who.me))
        assertEquals(CaptionLook(null, "wifi-off"), captionLook(Caption("same", kind = CaptionKind.offline), Who.me))
        assertEquals(CaptionLook(null, null), captionLook(Caption("same", kind = CaptionKind.idle), Who.me))
    }

    @Test fun `while idle each half shows the idle title alone over lines, and title and body when it has none`() {
        val idle = ConversationState(connection = Connection.online)
        show(uiOf(idle, SeamState.Idle))
        val empty = ui
        for (caption in listOf(empty.ownerCaption!!, empty.guestCaption!!)) {
            rule.onNodeWithText(caption.title).assertExists()
            rule.onNodeWithText(caption.body!!).assertExists()
        }
        ui = uiOf(replayed("rent-dialogue"), SeamState.Idle)
        rule.waitForIdle()
        assertTrue(ui.owner.isNotEmpty() && ui.guest.isNotEmpty())
        for (caption in listOf(ui.ownerCaption!!, ui.guestCaption!!)) {
            rule.onNodeWithText(caption.title).assertExists()
            rule.onNodeWithText(caption.body!!).assertDoesNotExist()
        }
    }

    @Test fun `the route tells the view-model when it is visible and keeps the screen awake while shown`() {
        val log = mutableListOf<String>()
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        val vm = ConversationViewModel(
            sessions = { sessionScope, hello, pair, initial ->
                SessionClient({ FakeTransport(log) }, sessionScope, hello, pair, initial, jitter = { 1.0 })
            },
            slot = SessionSlot(),
            mic = FakeMic(log),
            player = FakePlayer(log),
            route = FakeRoute(log),
            settingsStore = MemorySettingsStore(),
            history = MemoryHistoryStore(),
            strings = s,
            now = { 0L },
            scope = scope,
            saveScope = scope,
        )
        val owner = TestLifecycleOwner(Lifecycle.State.CREATED)
        var view: View? = null
        var shown by mutableStateOf(true)
        rule.setContent {
            view = LocalView.current
            CompositionLocalProvider(LocalLifecycleOwner provides owner, LocalStrings provides s) {
                if (shown) ConversationRoute(vm, onOpenHistory = {}, onOpenSettings = {})
            }
        }
        rule.waitForIdle()
        assertEquals(0, log.count { it == "mic.start" })
        assertTrue(assertNotNull(view).keepScreenOn)

        rule.runOnIdle { owner.currentState = Lifecycle.State.STARTED }
        rule.waitForIdle()
        assertEquals(1, log.count { it == "mic.start" }, log.toString())
        assertEquals(0, log.count { it == "mic.stop" }, log.toString())

        rule.runOnIdle { owner.currentState = Lifecycle.State.CREATED }
        rule.waitForIdle()
        assertEquals(1, log.count { it == "mic.start" }, log.toString())
        assertEquals(1, log.count { it == "mic.stop" }, log.toString())

        shown = false
        rule.waitForIdle()
        assertFalse(view!!.keepScreenOn)
        rule.runOnIdle { vm.shutDown() }
    }
}
