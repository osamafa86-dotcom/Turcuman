package org.emdatra.tercuman.ui.conversation

import androidx.activity.ComponentActivity
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.click
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasProgressBarRangeInfo
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextClearance
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.DpRect
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.emdatra.tercuman.core.Connection
import org.emdatra.tercuman.core.ConversationState
import org.emdatra.tercuman.core.EndReason
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.Phase
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.SeamState
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SheetsTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private val s = SAMPLE_STRINGS
    private val actions = RecordingActions()
    private var ui by mutableStateOf(uiOf(ConversationState(connection = Connection.online), SeamState.Idle))

    private fun show(first: ConversationUi) {
        ui = first
        rule.setContent { CompositionLocalProvider(LocalStrings provides s) { ConversationScreen(ui, actions) } }
        rule.waitForIdle()
    }

    private val seamY get() = rule.onRoot().getBoundsInRoot().let { it.top + (it.bottom - it.top) / 2 }

    private fun centre(r: DpRect): Offset = with(rule.density) {
        Offset(((r.left + r.right) / 2).toPx(), ((r.top + r.bottom) / 2).toPx())
    }

    private fun back() {
        rule.runOnIdle { rule.activity.onBackPressedDispatcher.onBackPressed() }
        rule.waitForIdle()
    }

    private val ownSentence = s.get("fix.own", Lang.ar)

    // --- fix sheet ---

    @Test fun `choosing an alternative calls chooseFix with it`() {
        show(fixUi())
        // The sheet is in the owner half and shows the sentence as heard.
        val heard = rule.onNodeWithText(s.get("fix.heard", Lang.ar)).getBoundsInRoot()
        assertTrue(heard.top > seamY, "fix sheet in the owner half: $heard")
        rule.onNodeWithText("ممكن أشوفه اليوم بعد القصر؟").assertExists()

        rule.onNodeWithText("العصر").performClick()
        rule.waitForIdle()
        assertEquals(listOf("chooseFix العصر"), actions.calls)

        rule.onNodeWithText(s.get("fix.correct", Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("chooseFix العصر", "keepWord"), actions.calls)
    }

    @Test fun `type it myself shows a field, confirming sends the typed word, an empty field cannot be confirmed`() {
        show(fixUi())
        // The check button has its own name (A55).
        val confirm = s.get("a11y.fix.confirm", Lang.ar)
        rule.onNodeWithContentDescription(confirm).assertDoesNotExist()
        rule.onNodeWithText(ownSentence).performClick()
        rule.waitForIdle()

        val field = rule.onNodeWithContentDescription(ownSentence)
        rule.onNodeWithContentDescription(confirm).assertIsNotEnabled().performClick()
        field.performTextInput("   ")
        rule.waitForIdle()
        rule.onNodeWithContentDescription(confirm).assertIsNotEnabled().performClick()
        rule.waitForIdle()
        assertEquals(emptyList(), actions.calls)

        // At most 200 characters are taken.
        field.performTextClearance()
        field.performTextInput("ب".repeat(250))
        rule.waitForIdle()
        rule.onNodeWithContentDescription(confirm).assertIsEnabled().performClick()
        rule.waitForIdle()
        assertEquals(listOf("chooseFix " + "ب".repeat(200)), actions.calls)

        field.performTextClearance()
        field.performTextInput("العصر")
        rule.waitForIdle()
        rule.onNodeWithContentDescription(confirm).performClick()
        rule.waitForIdle()
        assertEquals(listOf("chooseFix " + "ب".repeat(200), "chooseFix العصر"), actions.calls)
    }

    @Test fun `the sheet lists two options only after they arrive and shows a progress row before`() {
        show(fixUi(options = false))
        val progress = hasProgressBarRangeInfo(ProgressBarRangeInfo.Indeterminate)
        rule.onNode(progress).assertExists()
        rule.onNodeWithText("القصر", substring = true).assertExists() // the heard word, in its sentence
        rule.onNodeWithText("العصر").assertDoesNotExist()
        rule.onNodeWithText("الظهر").assertDoesNotExist()
        rule.onNodeWithText(ownSentence).assertExists()

        ui = fixUi()
        rule.waitForIdle()
        rule.onAllNodes(progress).assertCountEquals(0)
        rule.onNodeWithText("العصر").assertExists()
        rule.onNodeWithText("الظهر").assertExists()
    }

    // --- language sheets ---

    @Test fun `choosing a guest language calls setGuestLanguage and closes the sheet, the selected one only closes it`() {
        show(uiOf(replayed("rent-dialogue"), SeamState.Idle))
        val title = s.get("languages.mine.title", Lang.ar)
        rule.onNodeWithText(s.languageName(Lang.ar, Lang.ar)).performClick()
        rule.waitForIdle()
        // Arabic is selected and only closes the sheet.
        val selected = SemanticsMatcher.expectValue(SemanticsProperties.Selected, true)
        rule.onNode(hasText(s.languageName(Lang.ar, Lang.ar)) and selected).performClick()
        rule.waitForIdle()
        rule.onNodeWithText(title).assertDoesNotExist()

        rule.onNodeWithText(s.languageName(Lang.ar, Lang.ar)).performClick()
        rule.waitForIdle()
        rule.onNode(hasText(s.languageName(Lang.tr, Lang.ar)) and selected).assertExists()
        rule.onNodeWithText(s.get("languages.more", Lang.ar)).assertExists()
        rule.onNodeWithText(s.languageName(Lang.en, Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("setGuestLanguage en"), actions.calls)
        rule.onNodeWithText(title).assertDoesNotExist()

        // The guest's sheet, in Turkish, inside the guest half: Türkçe is selected and only closes it.
        rule.onNodeWithText(s.languageName(Lang.tr, Lang.tr)).performClick()
        rule.waitForIdle()
        val guestTitle = rule.onNodeWithText(s.get("languages.guest.title", Lang.tr)).getBoundsInRoot()
        assertTrue(guestTitle.bottom < seamY, "guest sheet in the guest half: $guestTitle")
        rule.onNodeWithText(s.get("languages.more", Lang.tr)).assertExists()
        rule.onNode(hasText(s.languageName(Lang.tr, Lang.tr)) and selected).performClick()
        rule.waitForIdle()
        rule.onNodeWithText(s.get("languages.guest.title", Lang.tr)).assertDoesNotExist()
        assertEquals(listOf("setGuestLanguage en"), actions.calls)

        rule.onNodeWithText(s.languageName(Lang.tr, Lang.tr)).performClick()
        rule.waitForIdle()
        rule.onNodeWithText(s.languageName(Lang.en, Lang.en)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("setGuestLanguage en", "setGuestLanguage en"), actions.calls)
        rule.onNodeWithText(s.get("languages.guest.title", Lang.tr)).assertDoesNotExist()
    }

    @Test fun `with English as the guest language the guest's sheet is in English`() {
        val pair = SAMPLE_PAIR.copy(guest = Lang.en)
        show(uiOf(ConversationState(connection = Connection.online), SeamState.Idle, pair = pair))
        rule.onNodeWithText(s.languageName(Lang.en, Lang.en)).performClick()
        rule.waitForIdle()
        rule.onNodeWithText("The language you speak").assertExists()
        rule.onNodeWithText("More languages are coming soon.").assertExists()
    }

    // --- push-to-talk ---

    private fun pttUi() = uiOf(ConversationState(connection = Connection.online), SeamState.Off).copy(mode = ListenMode.ptt)

    @Test fun `holding the guest talk button calls talk(guest,true), releasing or a cancelled gesture calls talk(guest,false) once, sliding off does not`() {
        show(pttUi())
        val hold = s.get("ptt.hold", Lang.tr)
        val release = s.get("ptt.release", Lang.tr)
        val button = rule.onNodeWithContentDescription(hold).getBoundsInRoot()
        assertTrue(button.bottom < seamY, "guest talk button in the guest half: $button")
        val at = centre(button)
        val away = with(rule.density) { at + Offset(0f, 200.dp.toPx()) }

        rule.onRoot().performTouchInput { down(at) }
        rule.waitForIdle()
        assertEquals(listOf("talk guest true"), actions.calls)
        // While held the button says "release", in the guest's language.
        rule.onNodeWithContentDescription(release).assertExists()
        // The finger slides off the button and stays down: still held.
        rule.onRoot().performTouchInput { moveTo(away) }
        rule.waitForIdle()
        assertEquals(listOf("talk guest true"), actions.calls)
        rule.onRoot().performTouchInput { up() }
        rule.waitForIdle()
        assertEquals(listOf("talk guest true", "talk guest false"), actions.calls)
        rule.onNodeWithContentDescription(hold).assertExists()

        // A cancelled gesture ends the hold once.
        rule.onRoot().performTouchInput { down(at) }
        rule.onRoot().performTouchInput { cancel() }
        rule.waitForIdle()
        assertEquals(listOf("talk guest true", "talk guest false", "talk guest true", "talk guest false"), actions.calls)
    }

    @Test fun `only one talk button is down at a time and the owner's sends me`() {
        show(pttUi())
        val guest = centre(rule.onNodeWithContentDescription(s.get("ptt.hold", Lang.tr)).getBoundsInRoot())
        val owner = centre(rule.onNodeWithContentDescription(s.get("ptt.hold", Lang.ar)).getBoundsInRoot())
        rule.onRoot().performTouchInput {
            down(0, guest)
            down(1, owner)
            up(1)
            up(0)
        }
        rule.waitForIdle()
        assertEquals(listOf("talk guest true", "talk guest false"), actions.calls)

        rule.onRoot().performTouchInput {
            down(owner)
            up()
        }
        rule.waitForIdle()
        assertEquals(listOf("talk guest true", "talk guest false", "talk me true", "talk me false"), actions.calls)
    }

    @Test fun `the talk buttons stay usable while the session is paused`() {
        show(uiOf(ConversationState(connection = Connection.online, phase = Phase.paused), SeamState.Off).copy(mode = ListenMode.ptt))
        rule.onNodeWithContentDescription(s.get("ptt.hold", Lang.ar)).performTouchInput { down(center); up() }
        rule.waitForIdle()
        assertEquals(listOf("talk me true", "talk me false"), actions.calls)
    }

    // --- back ---

    @Test fun `system back closes an open sheet before leaving the screen`() {
        show(fixUi())
        back()
        assertEquals(listOf("dismissFix"), actions.calls)

        ui = uiOf(replayed("rent-dialogue"), SeamState.Idle)
        rule.waitForIdle()
        rule.runOnIdle { assertFalse(rule.activity.onBackPressedDispatcher.hasEnabledCallbacks()) }
        rule.onNodeWithText(s.languageName(Lang.tr, Lang.tr)).performClick()
        rule.waitForIdle()
        rule.runOnIdle { assertTrue(rule.activity.onBackPressedDispatcher.hasEnabledCallbacks()) }
        back()
        rule.onNodeWithText(s.get("languages.guest.title", Lang.tr)).assertDoesNotExist()
        rule.runOnIdle { assertFalse(rule.activity.onBackPressedDispatcher.hasEnabledCallbacks()) }
        assertEquals(listOf("dismissFix"), actions.calls)
    }

    @Test fun `a fix opened while the guest's sheet is open closes it for good`() {
        show(fixUi().copy(fix = null))
        val guestTitle = s.get("languages.guest.title", Lang.tr)
        rule.onNodeWithText(s.languageName(Lang.tr, Lang.tr)).performClick()
        rule.waitForIdle()
        rule.onNodeWithText(guestTitle).assertExists()
        // The owner opens the fix sheet from the owner half, which the guest's sheet leaves reachable.
        val flagged = rule.onNode(hasContentDescription("القصر", substring = true) and SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions))
            .fetchSemanticsNode()
        rule.runOnIdle { flagged.config[SemanticsActions.CustomActions].single().action() }
        assertTrue(actions.calls.last().startsWith("openFix "), actions.calls.toString())
        ui = fixUi()
        rule.waitForIdle()
        rule.onNodeWithText(s.get("fix.heard", Lang.ar)).assertExists()
        rule.onNodeWithText(guestTitle).assertDoesNotExist()
        // The fix sheet closes: no language sheet comes back.
        ui = fixUi().copy(fix = null)
        rule.waitForIdle()
        rule.onNodeWithText(guestTitle).assertDoesNotExist()
        rule.onNodeWithText(s.get("languages.mine.title", Lang.ar)).assertDoesNotExist()
        rule.runOnIdle { assertFalse(rule.activity.onBackPressedDispatcher.hasEnabledCallbacks()) }
    }

    // --- sheets that do not fit (A57) ---

    private fun typedWordReachable() {
        rule.onNodeWithText(ownSentence).performScrollTo().performClick()
        rule.waitForIdle()
        for (node in listOf(
            rule.onNodeWithContentDescription(ownSentence),
            rule.onNodeWithContentDescription(s.get("a11y.fix.confirm", Lang.ar)),
            rule.onNodeWithText(s.get("fix.correct", Lang.ar)),
        )) {
            node.performScrollTo()
            rule.waitForIdle()
            node.assertIsDisplayed()
        }
    }

    @Test fun `at font scale 1_3 the fix sheet scrolls to the typed-word field, its confirm button and the correct button`() {
        ui = fixUi()
        rule.setContent {
            CompositionLocalProvider(LocalStrings provides s, LocalDensity provides Density(LocalDensity.current.density, 1.3f)) {
                ConversationScreen(ui, actions)
            }
        }
        rule.waitForIdle()
        typedWordReachable()
    }

    // 412×560 dp: each half gets 280 dp, about what a half keeps on a 412×915 phone once the status bar (24 dp) and a
    // keyboard with its navigation row (about 336 dp) take their share and adjustResize gives the rest to the halves.
    @Config(qualifiers = "w412dp-h560dp-xhdpi")
    @Test fun `on a short screen the fix sheet scrolls to the typed-word field, its confirm button and the correct button`() {
        show(fixUi())
        typedWordReachable()
    }

    // --- handheld ---

    @Test fun `handheld - the listen button, the layout button, replay and a flagged word call their actions`() {
        val flagged = said("u5", Who.me, "العصر؟ تمام", "İkindi mi? Tamam", sourceFlags = listOf(Flag(1, 0, 5)))
        val state = replayed("rent-dialogue").let { it.copy(utterances = it.utterances + flagged) }
        show(uiOf(state, SeamState.Idle, canReplayForGuest = true).copy(handheld = true))
        rule.onNodeWithContentDescription(s.get("a11y.pause", Lang.ar)).performClick()
        rule.onNodeWithContentDescription(s.get("a11y.layout.toFacing", Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("toggleListening", "toggleLayout"), actions.calls)

        // The newest exchange: its replay speaks the Turkish translation of the owner's sentence.
        val replays = rule.onAllNodes(SemanticsMatcher.expectValue(SemanticsProperties.ContentDescription, listOf(s.get("a11y.replay", Lang.ar))))
        replays.assertCountEquals(5)
        val newest = rule.onNodeWithContentDescription(flagged.source, substring = true).getBoundsInRoot()
        (0 until 5).map { replays[it] }.minBy { abs((it.getBoundsInRoot().top - newest.top).value) }.performClick()
        rule.waitForIdle()
        assertEquals(flagged.target to Lang.tr, actions.replays.single())

        // A tap on the flagged word opens the fix sheet; a screen reader gets the same as an action.
        val line = rule.onNodeWithContentDescription(flagged.source, substring = true).getBoundsInRoot()
        val tap = with(rule.density) { Offset((line.right - 14.dp).toPx(), (line.top + 22.dp).toPx()) }
        rule.onRoot().performTouchInput { click(tap) }
        rule.waitForIdle()
        assertEquals("openFix u5 1", actions.calls.last())
        // The action sits on the node that a screen reader reads as the exchange: the speaker, the text as stored
        // and its translation as stored.
        val exchange = rule.onNode(hasContentDescription(flagged.source, substring = true) and SemanticsMatcher.keyIsDefined(SemanticsActions.CustomActions))
            .fetchSemanticsNode()
        assertEquals(
            listOf(s.get("a11y.speaker.me", Lang.ar) + "\n" + flagged.source + "\n" + flagged.target),
            exchange.config[SemanticsProperties.ContentDescription],
        )
        val action = exchange.config[SemanticsActions.CustomActions].single()
        assertEquals(s.get("a11y.fix", Lang.ar) + " العصر", action.label)
        val before = actions.calls.size
        rule.runOnIdle { action.action() }
        assertEquals(listOf("openFix u5 1"), actions.calls.drop(before))

        // Replay is disabled while replay is not possible.
        ui = ui.copy(canReplay = false)
        rule.waitForIdle()
        rule.onAllNodes(SemanticsMatcher.expectValue(SemanticsProperties.ContentDescription, listOf(s.get("a11y.replay", Lang.ar))))[0]
            .assertIsNotEnabled()
    }

    @Test fun `handheld - replay is disabled for a translation over 2000 characters and enabled at 2000`() {
        val replay = s.get("a11y.replay", Lang.ar)
        fun withTarget(n: Int) = uiOf(
            ConversationState(connection = Connection.online, utterances = listOf(said("u1", Who.me, "مرحبا", "a".repeat(n)))),
            SeamState.Idle, canReplayForGuest = true,
        ).copy(handheld = true)
        // A translation this long is taller than the screen and its replay button lies above it, so the button is
        // pressed through its click action rather than by a touch.
        show(withTarget(2001))
        rule.onNodeWithContentDescription(replay).assertIsNotEnabled()
        ui = withTarget(2000)
        rule.waitForIdle()
        rule.onNodeWithContentDescription(replay).assertIsEnabled().performSemanticsAction(SemanticsActions.OnClick)
        rule.waitForIdle()
        assertEquals(listOf("a".repeat(2000) to Lang.tr), actions.replays)
    }

    // A56: in handheld mode both chips open the owner's sheet; the guest's own sheet is never drawn there.
    @Test fun `handheld - the guest chip opens the owner's language sheet, English there sets the guest language`() {
        show(uiOf(replayed("rent-dialogue"), SeamState.Idle).copy(handheld = true))
        val mineTitle = s.get("languages.mine.title", Lang.ar)
        rule.onNodeWithText(s.languageName(Lang.tr, Lang.tr)).performClick()
        rule.waitForIdle()
        rule.onNodeWithText(mineTitle).assertExists()
        for (lang in GUEST_LANGUAGES) rule.onAllNodesWithText(s.get("languages.guest.title", lang)).assertCountEquals(0)
        rule.onNodeWithText(s.languageName(Lang.en, Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals(listOf("setGuestLanguage en"), actions.calls)
        rule.onNodeWithText(mineTitle).assertDoesNotExist()
        // The Arabic chip opens the same sheet.
        rule.onNodeWithText(s.languageName(Lang.ar, Lang.ar)).performClick()
        rule.waitForIdle()
        rule.onNodeWithText(mineTitle).assertExists()
        for (lang in GUEST_LANGUAGES) rule.onAllNodesWithText(s.get("languages.guest.title", lang)).assertCountEquals(0)
    }

    @Test fun `handheld push-to-talk - each button sends its own who, and an ended connection is restarted from the caption`() {
        show(pttUi().copy(handheld = true))
        rule.onNodeWithContentDescription(s.get("a11y.speaker.me", Lang.ar)).performTouchInput { down(center); up() }
        rule.onNodeWithContentDescription(s.get("a11y.speaker.guest", Lang.ar)).performTouchInput { down(center); up() }
        rule.waitForIdle()
        assertEquals(listOf("talk me true", "talk me false", "talk guest true", "talk guest false"), actions.calls)
        // The owner's button at the leading edge (the right).
        val me = rule.onNodeWithContentDescription(s.get("a11y.speaker.me", Lang.ar)).getBoundsInRoot()
        val guest = rule.onNodeWithContentDescription(s.get("a11y.speaker.guest", Lang.ar)).getBoundsInRoot()
        assertTrue(me.left > guest.right, "owner $me right of guest $guest")
        rule.onAllNodesWithText(s.get("ptt.hold", Lang.ar)).assertCountEquals(2)

        ui = uiOf(ConversationState(connection = Connection.offline), SeamState.Off, ended = EndReason.other)
            .copy(mode = ListenMode.ptt, handheld = true)
        rule.waitForIdle()
        rule.onNodeWithText(s.get("status.ended", Lang.ar)).performClick()
        rule.waitForIdle()
        assertEquals("toggleListening", actions.calls.last())
    }

    // A38: what leaves the screen is the text as stored. Copying is Task 13's (saved conversations); here it is replay.
    @Test fun `replay of a line holding a grouped number carries the text as stored, without isolates`() {
        val numbered = said("u1", Who.guest, "Numaram 0532 555 12 34.", "رقمي 0532 555 12 34.")
        show(uiOf(ConversationState(connection = Connection.online, utterances = listOf(numbered)), SeamState.Idle, canReplayForGuest = true).copy(handheld = true))
        rule.onNodeWithContentDescription(s.get("a11y.replay", Lang.ar)).performClick()
        rule.waitForIdle()
        val (text, lang) = actions.replays.single()
        assertEquals(numbered.target, text)
        assertEquals(Lang.ar, lang)
        assertFalse('\u2066' in text || '\u2069' in text, text)
        // Nor does a screen reader read, or a copy take, the drawn text: no node holds an isolate.
        for (c in listOf("\u2066", "\u2069")) {
            rule.onAllNodes(hasText(c, substring = true)).assertCountEquals(0)
            rule.onAllNodes(hasContentDescription(c, substring = true)).assertCountEquals(0)
        }
    }
}
