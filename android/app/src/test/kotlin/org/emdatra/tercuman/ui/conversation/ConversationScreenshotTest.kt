package org.emdatra.tercuman.ui.conversation

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import org.emdatra.tercuman.core.Connection
import org.emdatra.tercuman.core.ConversationState
import org.emdatra.tercuman.core.Phase
import org.emdatra.tercuman.shot
import org.emdatra.tercuman.ui.LocalStrings
import org.emdatra.tercuman.ui.components.SeamState
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.GraphicsMode

// Goldens under app/src/test/snapshots/conversation/, compared by eye with design/reference/ (named per test) and
// Figma (spec §8). The device is the shared one (412×915 dp, 2x); Robolectric gives no system bars.
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class ConversationScreenshotTest {
    @Composable
    private fun Screen(ui: ConversationUi) {
        CompositionLocalProvider(LocalStrings provides SAMPLE_STRINGS) { ConversationScreen(ui, RecordingActions()) }
    }

    // Figma iOS 03 (10:2): nothing said yet, the idle hint on both halves.
    @Test fun ready() = shot("conversation/ready") {
        Screen(uiOf(ConversationState(connection = Connection.online), SeamState.Idle))
    }

    // Figma Android A1 (15:2): the owner is speaking his third sentence, the guest's half shows "translating".
    @Test fun i_speak() = shot("conversation/i_speak") {
        val state = replayed("rent-dialogue") { "\"partial\"" in it && "\"u3\"" in it }
        Screen(uiOf(state, SeamState.Me, canReplayForGuest = true))
    }

    // Figma iOS 05 (10:292): the whole rent dialogue, the guest's reply the newest line.
    @Test fun guest_replies() = shot("conversation/guest_replies") {
        Screen(uiOf(replayed("rent-dialogue"), SeamState.Idle, canReplayForGuest = true))
    }

    // The connection is retried: the lines stay (archived), the seam is Off, both halves say so.
    @Test fun offline() = shot("conversation/offline") {
        val online = replayed("rent-dialogue")
        val archived = online.copy(
            connection = Connection.reconnecting, phase = Phase.idle, who = null,
            utterances = online.utterances.map { it.copy(id = "1/${it.id}", sourceFlags = emptyList(), targetFlags = emptyList()) },
        )
        Screen(uiOf(archived, SeamState.Off))
    }

    // Plan Review Focus 5: twelve utterances at font scale 1.3; nothing clipped or overlapping, the flag on its word.
    // The long Turkish word is the newest line (Live), the Arabic line with a name and a phone number Recent.
    @Test fun long_conversation_font_scale_1_3() = shot("conversation/long_1_3") {
        AtScale(1.3f) { Screen(uiOf(TWELVE_STATE, SeamState.Guest, canReplayForGuest = true)) }
    }

    // The same at 1.3 with the two hard lines the other way round: the mixed Arabic line Live, the long word Recent.
    @Test fun long_conversation_mixed_line_live_font_scale_1_3() = shot("conversation/long_1_3_mixed") {
        AtScale(1.3f) { Screen(uiOf(TWELVE_MIXED_LAST_STATE, SeamState.Me, canReplayForGuest = true)) }
    }

    @Composable
    private fun AtScale(fontScale: Float, content: @Composable () -> Unit) {
        val d = LocalDensity.current
        CompositionLocalProvider(LocalDensity provides Density(d.density, fontScale), content = content)
    }
}
