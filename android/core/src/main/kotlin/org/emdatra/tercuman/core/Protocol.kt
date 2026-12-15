package org.emdatra.tercuman.core

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

/** Server to client text frames (spec §3). */
@Serializable
sealed interface ServerMsg {
    @Serializable @SerialName("ready")
    data class Ready(val session: String, val maxSeconds: Int, val v: Int = 1) : ServerMsg

    @Serializable @SerialName("state")
    data class State(val phase: Phase, val who: Who? = null) : ServerMsg

    @Serializable @SerialName("partial")
    data class Partial(val id: String, val who: Who, val lang: Lang, val text: String) : ServerMsg

    @Serializable @SerialName("final")
    data class Final(val id: String, val who: Who, val lang: Lang, val text: String, val flags: List<Flag>) : ServerMsg

    @Serializable @SerialName("delta")
    data class Delta(val id: String, val text: String) : ServerMsg

    @Serializable @SerialName("translated")
    data class Translated(val id: String, val lang: Lang, val text: String, val flags: List<Flag>) : ServerMsg

    @Serializable @SerialName("options")
    data class Options(val id: String, val flag: Int, val options: List<String>) : ServerMsg

    @Serializable @SerialName("revised")
    data class Revised(val id: String, val text: String, val flags: List<Flag>) : ServerMsg

    @Serializable @SerialName("unflagged")
    data class Unflagged(val id: String) : ServerMsg

    @Serializable @SerialName("audio.start")
    data class AudioStart(val id: String, val sampleRate: Int) : ServerMsg

    @Serializable @SerialName("audio.end")
    data class AudioEnd(val id: String) : ServerMsg

    @Serializable @SerialName("dropped")
    data class Dropped(val id: String, val reason: DropReason) : ServerMsg

    /** `code` stays a string so a code added by a newer engine does not make the frame undecodable. */
    @Serializable @SerialName("error")
    data class Error(val code: String, val message: String, val id: String? = null, val fatal: Boolean) : ServerMsg

    @Serializable @SerialName("timing")
    data class Timing(
        val id: String,
        val endpointMs: Double,
        val finalMs: Double,
        val firstTextMs: Double,
        val firstAudioMs: Double? = null,
    ) : ServerMsg
}

/** Client to server text frames (spec §3). Absent optional fields are omitted, never written as null. */
@Serializable
sealed interface ClientMsg {
    @Serializable @SerialName("hello")
    data class Hello(
        val mine: Lang,
        val guest: Lang,
        val mode: ListenMode,
        val speak: Boolean,
        val voice: Voice,
        val rate: Double,
        val v: Int = 1,
    ) : ClientMsg

    @Serializable @SerialName("config")
    data class Config(
        val guest: Lang? = null,
        val mode: ListenMode? = null,
        val speak: Boolean? = null,
        val voice: Voice? = null,
        val rate: Double? = null,
    ) : ClientMsg

    @Serializable @SerialName("ptt")
    data class Ptt(val who: Who, val down: Boolean) : ClientMsg

    @Serializable @SerialName("pause")
    data object Pause : ClientMsg

    @Serializable @SerialName("resume")
    data object Resume : ClientMsg

    @Serializable @SerialName("playback")
    data class Playback(val id: String, val state: PlaybackState) : ClientMsg

    @Serializable @SerialName("fix")
    data class Fix(val id: String, val flag: Int, val replacement: String) : ClientMsg

    @Serializable @SerialName("keep")
    data class Keep(val id: String, val flag: Int) : ClientMsg

    @Serializable @SerialName("speak")
    data class Speak(val id: String, val text: String, val lang: Lang) : ClientMsg

    @Serializable @SerialName("bye")
    data object Bye : ClientMsg
}

@OptIn(ExperimentalSerializationApi::class)
object Wire {
    private val json = Json {
        ignoreUnknownKeys = true
        classDiscriminator = "type"
        encodeDefaults = true
        explicitNulls = false
    }

    /** Null for an unknown type, a malformed frame or a value outside the schema; unknown fields are ignored. */
    fun decodeServer(json: String): ServerMsg? =
        try {
            this.json.decodeFromString(ServerMsg.serializer(), json)
        } catch (_: SerializationException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }

    fun encodeClient(msg: ClientMsg): String = json.encodeToString(ClientMsg.serializer(), msg)
}
