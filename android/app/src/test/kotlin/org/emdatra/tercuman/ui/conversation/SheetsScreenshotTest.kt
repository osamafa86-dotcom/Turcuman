package org.emdatra.tercuman.ui.conversation

import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.Density
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.shot
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.SeamState
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

// Goldens under app/src/test/snapshots/conversation/, compared by eye with design/reference/ (named per test) and
// Figma (spec §8). The device is the shared one (412×915 dp, 2x); Robolectric gives no system bars. The sheets
// and the held button are screen state, so each test drives the screen as a finger would and then records it.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SheetsScreenshotTest {
    @get:Rule val rule = createComposeRule()

    private val s = SAMPLE_STRINGS

    private fun show(ui: ConversationUi) {
        rule.setContent { CompositionLocalProvider(LocalStrings provides s) { ConversationScreen(ui, RecordingActions()) } }
        rule.waitForIdle()
    }

    private fun record(name: String) {
        rule.waitForIdle()
        shot("conversation/$name", rule.onRoot())
    }

    // Figma Android A2 (15:171) / iOS 06 (12:335): heard القصر, the chips العصر الظهر أكتبها بنفسي, the button الكلمة صحيحة.
    @Test fun fix_a_word() {
        show(fixUi())
        record("fix_a_word")
    }

    // A57 / Plan Review Focus 5: the same at font scale 1.3. With the options shown the sheet still fits its half and
    // is drawn as without scrolling: nothing clipped or overlapping. Once the typed-word field opens it no longer
    // fits and scrolls under the handle (SheetsTest).
    @Test fun fix_a_word_font_scale_1_3() {
        rule.setContent {
            val d = LocalDensity.current
            CompositionLocalProvider(LocalStrings provides s, LocalDensity provides Density(d.density, 1.3f)) {
                ConversationScreen(fixUi(), RecordingActions())
            }
        }
        record("fix_a_word_1_3")
    }

    // Figma iOS 07 (12:474): Arabic selected; the guest languages Turkish (selected) and English; the "more" line.
    @Test fun languages_mine() {
        show(uiOf(replayed("rent-dialogue"), SeamState.Idle, canReplayForGuest = true))
        rule.onNodeWithText(s.languageName(Lang.ar, Lang.ar)).performClick()
        record("languages_mine")
    }

    // Figma iOS 08 (12:623): inside the turned guest half, in Turkish: Türkçe (selected), English, the "more" line.
    @Test fun languages_guest() {
        show(uiOf(replayed("rent-dialogue"), SeamState.Idle, canReplayForGuest = true))
        rule.onNodeWithText(s.languageName(Lang.tr, Lang.tr)).performClick()
        record("languages_guest")
    }

    // Figma iOS 09 (13:634): the seam Off, a talk button on each half, the owner's held ("release" in coral), the
    // guest's at rest ("hold" in Turkish).
    @Test fun push_to_talk() {
        show(pttUi())
        rule.onNodeWithContentDescription(s.get("ptt.hold", Lang.ar)).performTouchInput { down(center) }
        record("push_to_talk")
    }

    // Figma iOS 10 (13:784), in Ink (spec §5, A7): the exchanges, the newest Live, the guest's translation being
    // read; the listen button over the waveform in the guest's colour.
    @Test fun handheld() {
        show(handheldUi())
        record("handheld")
    }

    // Not drawn in Figma (A26): handheld with push-to-talk, the owner's button held.
    @Test fun handheld_ptt() {
        show(pttUi().copy(handheld = true))
        rule.onNodeWithContentDescription(s.get("a11y.speaker.me", Lang.ar)).performTouchInput { down(center) }
        record("handheld_ptt")
    }

    private fun pttUi(): ConversationUi {
        val state = replayed("rent-dialogue") { "\"partial\"" in it && "\"u3\"" in it }
        return uiOf(state, SeamState.Off, canReplayForGuest = true).copy(mode = ListenMode.ptt)
    }
}
