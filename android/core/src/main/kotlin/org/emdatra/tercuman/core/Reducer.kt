package org.emdatra.tercuman.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

data class Utterance(
    val id: String,
    val who: Who,
    val sourceLang: Lang,
    val source: String,
    val sourceFlags: List<Flag>,
    val final: Boolean,
    val targetLang: Lang,
    val target: String,
    val targetFlags: List<Flag>,
    val translated: Boolean,
    val options: Map<Int, List<String>>,
    val failed: String?,
)

data class ConversationState(
    val connection: Connection = Connection.connecting,
    val phase: Phase = Phase.idle,
    val who: Who? = null,
    val playing: String? = null,
    val utterances: List<Utterance> = emptyList(),
)

/** Pure state transition for one server message (spec §5, "Reducer rules"); no side effects. */
fun reduce(state: ConversationState, msg: ServerMsg, pair: LanguagePair): ConversationState = when (msg) {
    is ServerMsg.Ready -> state.copy(connection = Connection.online)
    is ServerMsg.State -> state.copy(phase = msg.phase, who = msg.who)
    is ServerMsg.Partial -> state.upsertSource(msg.id, msg.who, msg.lang, pair) {
        it.copy(who = msg.who, sourceLang = msg.lang, targetLang = pair.otherThan(msg.who), source = msg.text, final = false)
    }
    is ServerMsg.Final -> state.upsertSource(msg.id, msg.who, msg.lang, pair) {
        it.copy(
            who = msg.who, sourceLang = msg.lang, targetLang = pair.otherThan(msg.who),
            source = msg.text, sourceFlags = msg.flags, final = true,
        )
    }
    is ServerMsg.Delta -> state.update(msg.id) { it.copy(target = it.target + msg.text) }
    is ServerMsg.Translated -> state.update(msg.id) {
        it.copy(target = msg.text, targetFlags = msg.flags, translated = true)
    }
    is ServerMsg.Options -> state.update(msg.id) { it.copy(options = it.options + (msg.flag to msg.options)) }
    is ServerMsg.Revised -> state.update(msg.id) {
        it.copy(
            source = msg.text, sourceFlags = msg.flags,
            target = "", targetFlags = emptyList(), options = emptyMap(), translated = false, failed = null,
        )
    }
    is ServerMsg.Unflagged -> state.update(msg.id) {
        it.copy(sourceFlags = emptyList(), targetFlags = emptyList(), options = emptyMap())
    }
    is ServerMsg.Dropped -> state.copy(utterances = state.utterances.filterNot { it.id == msg.id })
    is ServerMsg.AudioStart -> state.copy(playing = msg.id)
    is ServerMsg.AudioEnd -> state.copy(playing = null)
    is ServerMsg.Error -> {
        val marked = if (msg.id == null) state else state.update(msg.id) { it.copy(failed = msg.code) }
        if (msg.fatal) marked.copy(connection = Connection.offline) else marked
    }
    is ServerMsg.Timing -> state
}

/** The language an utterance spoken by [who] is translated into. */
private fun LanguagePair.otherThan(who: Who): Lang = if (who == Who.me) guest else mine

private fun ConversationState.update(id: String, change: (Utterance) -> Utterance): ConversationState =
    if (utterances.none { it.id == id }) this
    else copy(utterances = utterances.map { if (it.id == id) change(it) else it })

private fun ConversationState.upsertSource(
    id: String, who: Who, lang: Lang, pair: LanguagePair, change: (Utterance) -> Utterance,
): ConversationState {
    if (utterances.any { it.id == id }) return update(id, change)
    val fresh = Utterance(
        id = id, who = who, sourceLang = lang, source = "", sourceFlags = emptyList(), final = false,
        targetLang = pair.otherThan(who), target = "", targetFlags = emptyList(),
        translated = false, options = emptyMap(), failed = null,
    )
    return copy(utterances = utterances + change(fresh))
}

private fun List<Flag>.toJson(): JsonElement = JsonArray(map {
    buildJsonObject { put("end", it.end); put("n", it.n); put("start", it.start) }
})

private fun String?.toJson(): JsonElement = if (this == null) JsonNull else JsonPrimitive(this)

/** Same shape as the `.expected.json` fixtures in `protocol/fixtures`; object keys are in sorted order. */
fun ConversationState.toSnapshotJson(): String = Json.encodeToString(JsonObject.serializer(), buildJsonObject {
    put("connection", connection.name)
    put("phase", phase.name)
    put("playing", playing.toJson())
    put("utterances", JsonArray(utterances.map { u ->
        buildJsonObject {
            put("failed", u.failed.toJson())
            put("final", u.final)
            put("id", u.id)
            put("options", JsonObject(u.options.toSortedMap().entries.associate { (k, v) ->
                k.toString() to JsonArray(v.map { JsonPrimitive(it) })
            }.toSortedMap()))
            put("source", u.source)
            put("sourceFlags", u.sourceFlags.toJson())
            put("sourceLang", u.sourceLang.name)
            put("target", u.target)
            put("targetFlags", u.targetFlags.toJson())
            put("targetLang", u.targetLang.name)
            put("translated", u.translated)
            put("who", u.who.name)
        }
    }))
    put("who", who?.name.toJson())
})
