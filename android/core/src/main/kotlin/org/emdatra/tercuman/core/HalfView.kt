package org.emdatra.tercuman.core

enum class Side { owner, guest }
enum class Level { live, recent, old }

/** Why the client will not reconnect (spec §5, Connection): the daily limit (close 4429) or any other end. */
enum class EndReason { limit, other }

/** One line of a half; [lang] is the language of [text], [flags] index into [text]. */
data class Line(
    val id: String,
    val role: Who,
    val lang: Lang,
    val text: String,
    val flags: List<Flag>,
    val level: Level,
    val failed: Boolean,
)

data class Caption(val title: String, val body: String? = null)

/** What [side] shows, oldest first. Owner half: own speech as heard, the guest's as translated; guest half: the reverse. */
fun halfLines(state: ConversationState, side: Side): List<Line> {
    val shown = state.utterances.mapNotNull { u ->
        val showsSource = (side == Side.owner) == (u.who == Who.me)
        val text = if (showsSource) u.source else u.target
        if (text.isEmpty()) null else Triple(u, text, showsSource)
    }
    return shown.mapIndexed { i, (u, text, showsSource) ->
        Line(
            id = u.id,
            role = u.who,
            lang = if (showsSource) u.sourceLang else u.targetLang,
            text = text,
            flags = if (showsSource) u.sourceFlags else u.targetFlags,
            level = when (shown.size - 1 - i) { 0 -> Level.live; 1, 2 -> Level.recent; else -> Level.old },
            failed = u.failed != null,
        )
    }
}

/**
 * The status caption of [side] in that half's language (spec §5, "Status caption per half"), or null when the half shows none.
 * [ended] is set by the session client when it will not reconnect; it wins over the connection and the phase.
 */
fun statusCaption(
    state: ConversationState,
    side: Side,
    pair: LanguagePair,
    strings: Strings,
    ended: EndReason? = null,
): Caption? {
    val lang = if (side == Side.owner) pair.mine else pair.guest
    fun status(key: String) = Caption(strings.get(key, lang))
    if (ended != null) return status(if (ended == EndReason.limit) "status.limit" else "status.ended")
    if (state.connection == Connection.reconnecting || state.connection == Connection.offline) return status("status.offline")
    val mine = side == Side.owner
    return when (state.phase) {
        Phase.idle -> Caption(
            strings.get("idle.title", lang),
            strings.get("idle.body", lang, mapOf("guestLanguage" to strings.languageName(pair.guest, lang))),
        )
        Phase.hearing -> when (state.who) {
            null -> null
            Who.me -> status(if (mine) "status.listening" else "status.translating")
            Who.guest -> status(if (mine) "status.translating" else "status.listening")
        }
        Phase.translating -> status("status.translating")
        Phase.speaking -> when (state.who) {
            null -> null
            Who.me -> if (mine) status("status.reading") else null
            Who.guest -> if (mine) null else status("status.reading")
        }
        Phase.paused -> status("status.paused")
    }
}
