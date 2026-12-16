package org.emdatra.tercuman.audio

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Looper
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.emdatra.tercuman.audio.AudioInterruption.Began
import org.emdatra.tercuman.audio.AudioInterruption.Ended
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.shadows.AudioDeviceInfoBuilder

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
class AudioRouterTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val audioManager = context.getSystemService(AudioManager::class.java)
    private val shadow = shadowOf(audioManager)
    private val router = AudioRouter(context)
    private val seen = mutableListOf<AudioInterruption>()

    private fun TestScope.listen() {
        backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) { router.interruptions.toList(seen) }
    }

    private fun focus(change: Int) {
        shadow.lastAudioFocusRequest.listener.onAudioFocusChange(change)
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun becomingNoisy() {
        context.sendBroadcast(Intent(AudioManager.ACTION_AUDIO_BECOMING_NOISY))
        shadowOf(Looper.getMainLooper()).idle()
    }

    private fun device(type: Int): AudioDeviceInfo = AudioDeviceInfoBuilder.newBuilder().setType(type).build()

    @Test fun `router - focus loss emits one Began`() = runTest {
        listen()
        assertTrue(router.acquire())
        focus(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(listOf(Began), seen)
        focus(AudioManager.AUDIOFOCUS_GAIN) // a permanent loss never ends by itself
        assertEquals(listOf(Began), seen)
    }

    @Test fun `router - a becoming-noisy broadcast emits one Began, and nothing once released`() = runTest {
        listen()
        assertTrue(router.acquire())
        becomingNoisy()
        assertEquals(listOf(Began), seen)
        focus(AudioManager.AUDIOFOCUS_GAIN) // a removed route never ends by itself
        assertEquals(listOf(Began), seen)

        router.release()
        becomingNoisy()
        assertEquals(listOf(Began), seen)
    }

    @Test fun `router - focus regained after a transient loss emits one Ended`() = runTest {
        listen()
        assertTrue(router.acquire())
        focus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        assertEquals(listOf(Began), seen)
        focus(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(listOf(Began, Ended), seen)
        focus(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(listOf(Began, Ended), seen)
    }

    @Test fun `router - a gain with no loss before it emits nothing, nor does ducking`() = runTest {
        listen()
        assertTrue(router.acquire())
        focus(AudioManager.AUDIOFOCUS_GAIN)
        focus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK)
        focus(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(emptyList(), seen)
    }

    @Test fun `router - acquire takes transient focus in communication mode on the loudspeaker, release restores`() {
        shadow.addAvailableCommunicationDevice(device(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE), false)
        shadow.addAvailableCommunicationDevice(device(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER), false)
        audioManager.mode = AudioManager.MODE_NORMAL

        assertTrue(router.acquire())
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audioManager.mode)
        val request = shadow.lastAudioFocusRequest
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, request.durationHint)
        assertEquals(AudioAttributes.USAGE_VOICE_COMMUNICATION, request.audioFocusRequest.audioAttributes.usage)
        assertEquals(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, audioManager.communicationDevice?.type)

        router.release()
        assertEquals(AudioManager.MODE_NORMAL, audioManager.mode)
        assertNotNull(shadow.lastAbandonedAudioFocusRequest)
        assertNull(audioManager.communicationDevice)
    }

    @Test fun `router - a wired or Bluetooth headset is used instead of the loudspeaker`() {
        shadow.addAvailableCommunicationDevice(device(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER), false)
        shadow.addAvailableCommunicationDevice(device(AudioDeviceInfo.TYPE_BLUETOOTH_SCO), false)
        assertTrue(router.acquire())
        assertEquals(AudioDeviceInfo.TYPE_BLUETOOTH_SCO, audioManager.communicationDevice?.type)
    }

    @Test fun `router - focus refused means not acquired, and the mode is left as it was`() {
        audioManager.mode = AudioManager.MODE_NORMAL
        shadow.setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
        assertFalse(router.acquire())
        assertEquals(AudioManager.MODE_NORMAL, audioManager.mode)
    }

    @Test fun `route choice - a headset wins over the loudspeaker, wired before Bluetooth`() {
        val speaker = AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
        val earpiece = AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
        val wired = AudioDeviceInfo.TYPE_WIRED_HEADSET
        val sco = AudioDeviceInfo.TYPE_BLUETOOTH_SCO
        assertEquals(speaker, communicationTarget(listOf(earpiece, speaker)))
        assertEquals(sco, communicationTarget(listOf(earpiece, speaker, sco)))
        assertEquals(wired, communicationTarget(listOf(sco, speaker, wired)))
        assertEquals(AudioDeviceInfo.TYPE_USB_HEADSET, communicationTarget(listOf(speaker, AudioDeviceInfo.TYPE_USB_HEADSET)))
        assertEquals(AudioDeviceInfo.TYPE_BLE_HEADSET, communicationTarget(listOf(speaker, AudioDeviceInfo.TYPE_BLE_HEADSET)))
        assertNull(communicationTarget(listOf(earpiece)))
    }
}
