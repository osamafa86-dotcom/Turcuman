package org.emdatra.tercuman.audio

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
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
    /**
     * Pause now. Either transient — audio focus lost for a while (a call, an assistant): the route stays
     * acquired and [Ended] follows when focus comes back — or permanent — focus lost for good, the output route
     * removed (headset unplugged), or a headset connected: the route has already been released and no [Ended]
     * follows; the user resumes.
     */
    Began,

    /** The transient interruption is over: resume (unless the user had paused). Only after a transient [Began]. */
    Ended,
}

/**
 * The phone's audio for a conversation; [AudioRouter] on a phone, a fake in view-model tests.
 *
 * Contract: [acquire] when the session starts or resumes, [release] when the session stops for its own reasons
 * (screen hidden, user pause, conversation closed). Never [release] because of an interruption: after a transient
 * [AudioInterruption.Began] the route must stay acquired to see [AudioInterruption.Ended], and after a permanent
 * one it has already released itself. Resuming is always [acquire]. [release] when not acquired does nothing.
 */
interface AudioRoute {
    /** Sent only while acquired. */
    val interruptions: Flow<AudioInterruption>

    /**
     * Takes transient audio focus in communication mode and routes to the loudspeaker, or to a headset when one
     * is connected. Calling it while acquired asks for focus again and chooses the route afresh. False if focus
     * is refused; nothing more is changed then.
     */
    fun acquire(): Boolean

    /** Gives focus back and restores the mode and route found when it was acquired. */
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
 * Kinds of device that [communicationTarget] prefers over the loudspeaker: connecting one as an output is an
 * interruption. A headset's input (its SCO or LE-audio microphone, which may appear only in call mode) is not.
 */
private val HEADSETS = PREFERRED - AudioDeviceInfo.TYPE_BUILTIN_SPEAKER

/**
 * Call [acquire] and [release] from the main thread; [interruptions] are emitted on the main thread. A phone call
 * is observed as a loss of audio focus; there is no telephony API here. After a permanent interruption the
 * router does to itself everything [release] does.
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

    /** Devices connected when [acquire] ran (or since, of other kinds): connecting them is no interruption. */
    private val known = mutableSetOf<String>()

    private fun key(device: AudioDeviceInfo) = "${device.id}/${device.type}/${device.address}"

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
        known.clear()
        audioManager.getDevices(AudioManager.GET_DEVICES_ALL).mapTo(known, ::key)
        if (saved == null) {
            @Suppress("DEPRECATION")
            saved = Saved(audioManager.mode, audioManager.isSpeakerphoneOn)
            val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(noisy, filter, Context.RECEIVER_NOT_EXPORTED) // the system still reaches it
            } else {
                context.registerReceiver(noisy, filter)
            }
            // The platform first reports every device already connected: those are in [known].
            audioManager.registerAudioDeviceCallback(devices, main)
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
        audioManager.unregisterAudioDeviceCallback(devices)
        known.clear()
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

    /**
     * One [AudioInterruption.Began] per interruption. A permanent cause, even during a transient loss, lets go
     * of everything at once: no [AudioInterruption.Ended] can follow.
     */
    private fun lose(cause: Loss) {
        if (saved == null) return
        if (loss == Loss.None) _interruptions.tryEmit(AudioInterruption.Began)
        if (cause == Loss.Permanent) release() else loss = cause
    }

    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
            for (device in added) {
                if (known.add(key(device)) && device.isSink && device.type in HEADSETS) lose(Loss.Permanent)
            }
        }

        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
            for (device in removed) known.remove(key(device))
        }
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
        audioManager.isSpeakerphoneOn = type == null || type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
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
