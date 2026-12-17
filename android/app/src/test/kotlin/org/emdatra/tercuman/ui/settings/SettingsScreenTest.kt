package org.emdatra.tercuman.ui.settings

import androidx.activity.ComponentActivity
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.SpeechRate
import org.emdatra.tercuman.core.Voice
import org.emdatra.tercuman.data.Settings
import org.emdatra.tercuman.ui.nav.AppHarness
import org.emdatra.tercuman.ui.nav.RENT_LINES
import org.emdatra.tercuman.ui.nav.Routes
import org.emdatra.tercuman.ui.nav.ar
import org.emdatra.tercuman.ui.nav.at
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Settings through the app's real navigation (spec §5 "Controls" and "History"; Task 13 notes, "Settings screen"). */
@RunWith(RobolectricTestRunner::class)
class SettingsScreenTest {
    @get:Rule val rule = createAndroidComposeRule<ComponentActivity>()

    private lateinit var app: AppHarness

    private fun open(settings: Settings = Settings(onboarded = true)) {
        app = AppHarness(rule, settings)
        app.history.seed(at(15, 14, 20), RENT_LINES)
        app.launch()
        app.tapDescription("settings.title")
        assertEquals(Routes.SETTINGS, app.route())
    }

    private val current get() = app.store.current

    @Test fun `settings rows write through - speak, voice, rate, mode, save`() {
        open()
        rule.onNodeWithText(ar("settings.speak")).assertIsOn()
        app.click("settings.speak")
        assertFalse(current.speak)
        rule.onNodeWithText(ar("settings.speak")).assertIsOff()

        app.click("settings.voiceKind")
        app.click("settings.voice.clear")
        assertEquals(Voice.clear, current.voice)
        rule.onNodeWithText(ar("settings.voice.calm")).assertDoesNotExist() // the dialog closed
        rule.onNodeWithText(ar("settings.voice.clear")).assertExists() // the row's value

        app.click("settings.rate")
        app.click("settings.rate.fast")
        assertEquals(SpeechRate.FAST, current.rate)
        app.click("settings.rate")
        app.click("settings.rate.slow")
        assertEquals(SpeechRate.SLOW, current.rate)

        app.click("settings.mode.ptt")
        assertEquals(ListenMode.ptt, current.mode)
        rule.onNodeWithText(ar("settings.mode.ptt")).assertIsSelected()
        app.click("settings.mode.auto")
        assertEquals(ListenMode.auto, current.mode)

        app.click("settings.save")
        assertFalse(current.saveHistory)
        app.click("settings.save")
        assertTrue(current.saveHistory)
    }

    @Test fun `the rate row shows the stored rate through SpeechRate snapped`() {
        open(Settings(onboarded = true, rate = 1.1))
        rule.onNodeWithText(ar("settings.rate.fast")).assertExists()
        app.click("settings.rate")
        // In the dialog the snapped rate is the one checked.
        rule.onAllNodes(hasText(ar("settings.rate.fast")) and isSelected()).assertCountEquals(1)
    }

    @Test fun `delete all asks for confirmation first`() {
        open()
        app.click("settings.deleteAll")
        rule.onNodeWithText(ar("settings.deleteAll.title")).assertExists()
        rule.onNodeWithText(ar("settings.deleteAll.body")).assertExists()
        assertEquals(1, app.history.all().size, "nothing is deleted by the question")

        app.click("settings.deleteAll.cancel")
        rule.onNodeWithText(ar("settings.deleteAll.title")).assertDoesNotExist()
        assertEquals(1, app.history.all().size, "cancel deletes nothing")

        app.click("settings.deleteAll")
        app.click("settings.deleteAll.confirm")
        rule.onNodeWithText(ar("settings.deleteAll.title")).assertDoesNotExist()
        assertTrue(app.history.all().isEmpty())
    }

    @Test fun `a delete all that fails keeps the question open and deletes nothing, and nothing crashes`() {
        open()
        app.history.failDeleteAll = true
        app.click("settings.deleteAll")
        app.click("settings.deleteAll.confirm")
        rule.onNodeWithText(ar("settings.deleteAll.title")).assertExists()
        assertEquals(1, app.history.all().size)
        assertEquals(Routes.SETTINGS, app.route())
    }

    @Test fun `turning saving off deletes nothing`() {
        open()
        app.click("settings.save")
        assertFalse(current.saveHistory)
        assertEquals(1, app.history.all().size)
    }

    @Test fun `the back button and the system back return to the conversation`() {
        open()
        app.tapDescription("a11y.back")
        assertEquals(Routes.CONVERSATION, app.route())
        app.tapDescription("settings.title")
        app.systemBack()
        assertEquals(Routes.CONVERSATION, app.route())
    }
}
