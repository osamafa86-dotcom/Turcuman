package org.emdatra.tercuman.audio

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow

/** An audio interruption (spec §5 "Recording"): it pauses the session; when it ends, the session resumes. */
enum class AudioInterruption {
    /** Audio focus lost (another app, a call), or the output route was removed (headset unplugged). */
    Began,

    /** Focus came back after a transient loss. A permanent loss or a removed route never ends this way. */
    Ended,
}

/** The phone's audio for a conversation; [AudioRouter] on a phone, a fake in view-model tests. */
interface AudioRoute {
    val interruptions: Flow<AudioInterruption>

    /**
     * Takes transient audio focus in communication mode and routes to the loudspeaker, or to a headset when one
     * is connected. Call again to resume after an interruption: the route is chosen afresh. False if focus is
     * refused; nothing is changed then.
     */
    fun acquire(): Boolean

    /** Gives focus back and restores the mode and route found at the first [acquire]. */
    fun release()
}

/** The communication device to use among [types] (`AudioDeviceInfo.TYPE_*`): a headset, else the loudspeaker. */
internal fun communicationTarget(types: List<Int>): Int? = PREFERRED.firstOrNull { it in types }

/** Wired first, then Bluetooth, then the loudspeaker; never the earpiece (the phone lies between two people). */
private val PREFERRED = listOf(
    AudioDeviceInfo.TYPE_WIRED_HEADSET,
    AudioDeviceInfo.TYPE_USB_HEADSET,
    AudioDeviceInfo.TYPE_BLE_HEADSET,
    AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
    AudioDeviceInfo.TYPE_BUILTIN_SPEAKER,
)

/**
 * Call [acquire] and [release] from the main thread. [interruptions] are emitted on the main thread, and only
 * between [acquire] and [release]: keep the route acquired while paused by an interruption, or its end is not seen.
 * A phone call is observed as a loss of audio focus; there is no telephony API here.
 */
class AudioRouter(context: Context) : AudioRoute {
    private val context = context.applicationContext
    private val audioManager = context.getSystemService(AudioManager::class.java)
    private val main = Handler(Looper.getMainLooper())

    private val _interruptions = MutableSharedFlow<AudioInterruption>(extraBufferCapacity = Channel.UNLIMITED)
    override val interruptions: Flow<AudioInterruption> = _interruptions.asSharedFlow()

    private enum class Loss { None, Transient, Permanent }

    private var loss = Loss.None

    /** What [release] restores; null while not acquired. */
    private var saved: Saved? = null

    private class Saved(val mode: Int, val speakerphone: Boolean)

    private var scoStarted = false

    private val focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        .setOnAudioFocusChangeListener(::onFocusChange, main)
        .build()

    private val noisy = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) lose(Loss.Permanent)
        }
    }

    override fun acquire(): Boolean {
        if (audioManager.requestAudioFocus(focusRequest) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        loss = Loss.None
        if (saved == null) {
            @Suppress("DEPRECATION")
            saved = Saved(audioManager.mode, audioManager.isSpeakerphoneOn)
            val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED) // the system still reaches it
            } else {
                context.registerReceiver(noisy, filter)
            }
        }
        audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
        route()
        return true
    }

    override fun release() {
        val restore = saved ?: return
        saved = null
        loss = Loss.None
        context.unregisterReceiver(noisy)
        audioManager.abandonAudioFocusRequest(focusRequest)
        unroute(restore)
        audioManager.mode = restore.mode
    }

    private fun onFocusChange(change: Int) {
        if (saved == null) return
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS -> lose(Loss.Permanent)
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> lose(Loss.Transient)
            AudioManager.AUDIOFOCUS_GAIN -> {
                if (loss == Loss.Transient) _interruptions.tryEmit(AudioInterruption.Ended)
                loss = Loss.None
            }
            // LOSS_TRANSIENT_CAN_DUCK: the platform lowers our volume for a moment (a notification); not an interruption.
        }
    }

    /** One [AudioInterruption.Began] per interruption; a permanent cause cancels the end of a transient one. */
    private fun lose(cause: Loss) {
        if (saved == null) return
        if (loss == Loss.None) _interruptions.tryEmit(AudioInterruption.Began)
        if (cause == Loss.Permanent || loss == Loss.None) loss = cause
    }

    private fun route() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = audioManager.availableCommunicationDevices
            val type = communicationTarget(devices.map { it.type })
            val device = devices.firstOrNull { it.type == type }
            if (device == null) audioManager.clearCommunicationDevice() else audioManager.setCommunicationDevice(device)
        } else {
            routeBeforeS()
        }
    }

    @Suppress("DEPRECATION")
    private fun routeBeforeS() {
        val outputs = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }
        val type = communicationTarget(outputs)
        val bluetooth = type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO
        audioManager.isSpeakerphoneOn = type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
        if (bluetooth && !scoStarted) {
            audioManager.startBluetoothSco()
            audioManager.isBluetoothScoOn = true
            scoStarted = true
        } else if (!bluetooth && scoStarted) {
            stopSco()
        }
    }

    @Suppress("DEPRECATION")
    private fun unroute(restore: Saved) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            audioManager.clearCommunicationDevice()
        } else {
            if (scoStarted) stopSco()
            audioManager.isSpeakerphoneOn = restore.speakerphone
        }
    }

    @Suppress("DEPRECATION")
    private fun stopSco() {
        audioManager.isBluetoothScoOn = false
        audioManager.stopBluetoothSco()
        scoStarted = false
    }
}
