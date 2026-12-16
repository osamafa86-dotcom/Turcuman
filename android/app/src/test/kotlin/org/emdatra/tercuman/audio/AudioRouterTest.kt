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
import org.robolectric.annotation.Config
import org.robolectric.shadows.AudioDeviceInfoBuilder
import org.robolectric.util.ReflectionHelpers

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

    /**
     * A device of [type] that is an output ([sink]) or an input. The builder leaves the port's role unset, so it
     * is set here (`AudioPort.ROLE_SINK` = 2, `ROLE_SOURCE` = 1, hidden constants).
     */
    private fun device(type: Int, sink: Boolean = true): AudioDeviceInfo {
        val info = AudioDeviceInfoBuilder.newBuilder().setType(type).build()
        ReflectionHelpers.setField(ReflectionHelpers.getField<Any>(info, "mPort"), "mRole", if (sink) 2 else 1)
        return info
    }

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

    private fun connect(type: Int): AudioDeviceInfo {
        val info = device(type)
        shadow.addOutputDevice(info, true)
        shadowOf(Looper.getMainLooper()).idle()
        return info
    }

    @Test fun `router - a headset connecting while acquired emits one Began, lets go, and no Ended follows`() = runTest {
        audioManager.mode = AudioManager.MODE_NORMAL
        listen()
        assertTrue(router.acquire())
        connect(AudioDeviceInfo.TYPE_WIRED_HEADSET)
        assertEquals(listOf(Began), seen)
        assertEquals(AudioManager.MODE_NORMAL, audioManager.mode)
        focus(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(listOf(Began), seen)
    }

    @Test fun `router - a headset input that connects emits nothing`() = runTest {
        listen()
        assertTrue(router.acquire())
        val input = device(AudioDeviceInfo.TYPE_BLUETOOTH_SCO, sink = false)
        assertFalse(input.isSink)
        shadow.addInputDevice(input, true)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(emptyList(), seen)
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audioManager.mode)
    }

    @Test fun `router - devices already connected at acquire emit nothing`() = runTest {
        shadow.addOutputDevice(device(AudioDeviceInfo.TYPE_BLUETOOTH_SCO), false)
        listen()
        assertTrue(router.acquire())
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(emptyList(), seen)
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audioManager.mode)
    }

    @Test fun `router - a device that is not a headset connecting emits nothing`() = runTest {
        listen()
        assertTrue(router.acquire())
        val hdmi = connect(AudioDeviceInfo.TYPE_HDMI)
        shadow.removeOutputDevice(hdmi, false)
        connect(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)
        assertEquals(emptyList(), seen)
    }

    @Test fun `router - a headset connecting when not acquired emits nothing`() = runTest {
        listen()
        val first = connect(AudioDeviceInfo.TYPE_USB_HEADSET)
        assertTrue(router.acquire())
        router.release()
        shadow.removeOutputDevice(first, false)
        connect(AudioDeviceInfo.TYPE_WIRED_HEADSET)
        assertEquals(emptyList(), seen)
    }

    @Test fun `router - after a headset connects, acquire routes to it`() = runTest {
        shadow.addAvailableCommunicationDevice(device(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER), false)
        listen()
        assertTrue(router.acquire())
        assertEquals(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, audioManager.communicationDevice?.type)

        val headset = device(AudioDeviceInfo.TYPE_BLUETOOTH_SCO)
        shadow.addAvailableCommunicationDevice(headset, false)
        shadow.addOutputDevice(headset, true)
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(listOf(Began), seen)

        assertTrue(router.acquire())
        assertEquals(AudioDeviceInfo.TYPE_BLUETOOTH_SCO, audioManager.communicationDevice?.type)
    }

    @Test fun `router - after a permanent focus loss it lets go, and acquire starts afresh`() = runTest {
        audioManager.mode = AudioManager.MODE_NORMAL
        listen()
        assertTrue(router.acquire())
        focus(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(listOf(Began), seen)
        assertEquals(AudioManager.MODE_NORMAL, audioManager.mode)
        assertNotNull(shadow.lastAbandonedAudioFocusRequest)

        audioManager.mode = AudioManager.MODE_RINGTONE // release() after letting go must touch nothing
        router.release()
        assertEquals(AudioManager.MODE_RINGTONE, audioManager.mode)
        audioManager.mode = AudioManager.MODE_NORMAL

        assertTrue(router.acquire())
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audioManager.mode)
        focus(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(listOf(Began, Began), seen)
        assertEquals(AudioManager.MODE_NORMAL, audioManager.mode)
    }

    @Test fun `router - after becoming noisy it lets go`() = runTest {
        audioManager.mode = AudioManager.MODE_NORMAL
        listen()
        assertTrue(router.acquire())
        becomingNoisy()
        assertEquals(listOf(Began), seen)
        assertEquals(AudioManager.MODE_NORMAL, audioManager.mode)
        assertNotNull(shadow.lastAbandonedAudioFocusRequest)
    }

    @Test fun `router - after a transient loss it stays acquired until focus comes back`() = runTest {
        audioManager.mode = AudioManager.MODE_NORMAL
        listen()
        assertTrue(router.acquire())
        focus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        assertEquals(listOf(Began), seen)
        assertEquals(AudioManager.MODE_IN_COMMUNICATION, audioManager.mode)
        assertNull(shadow.lastAbandonedAudioFocusRequest)
        focus(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(listOf(Began, Ended), seen)

        // Resuming by hand during a transient loss: focus is asked for again, and the next loss is a new one.
        focus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        assertTrue(router.acquire())
        focus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        assertEquals(listOf(Began, Ended, Began, Began), seen)
    }

    @Test fun `router - a permanent loss during a transient one lets go, and no Ended follows`() = runTest {
        audioManager.mode = AudioManager.MODE_NORMAL
        listen()
        assertTrue(router.acquire())
        focus(AudioManager.AUDIOFOCUS_LOSS_TRANSIENT)
        focus(AudioManager.AUDIOFOCUS_LOSS)
        assertEquals(listOf(Began), seen)
        assertEquals(AudioManager.MODE_NORMAL, audioManager.mode)
        focus(AudioManager.AUDIOFOCUS_GAIN)
        assertEquals(listOf(Began), seen)
    }

    @Suppress("DEPRECATION")
    @Config(sdk = [30])
    @Test fun `router below API 31 - no headset turns the speakerphone on, release restores it`() {
        audioManager.isSpeakerphoneOn = false
        assertTrue(router.acquire())
        assertTrue(audioManager.isSpeakerphoneOn)
        router.release()
        assertFalse(audioManager.isSpeakerphoneOn)
    }

    @Suppress("DEPRECATION")
    @Config(sdk = [30])
    @Test fun `router below API 31 - a Bluetooth headset starts SCO, release stops it`() {
        audioManager.isSpeakerphoneOn = false
        shadow.addOutputDevice(device(AudioDeviceInfo.TYPE_BLUETOOTH_SCO), false)
        assertTrue(router.acquire())
        assertTrue(audioManager.isBluetoothScoOn)
        assertFalse(audioManager.isSpeakerphoneOn)
        router.release()
        assertFalse(audioManager.isBluetoothScoOn)
        assertFalse(audioManager.isSpeakerphoneOn)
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
