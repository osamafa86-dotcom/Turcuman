package org.emdatra.tercuman.ui.conversation

import org.emdatra.tercuman.core.Connection
import org.emdatra.tercuman.core.ConversationState
import org.emdatra.tercuman.core.EndReason
import org.emdatra.tercuman.core.Flag
import org.emdatra.tercuman.core.Lang
import org.emdatra.tercuman.core.LanguagePair
import org.emdatra.tercuman.core.ListenMode
import org.emdatra.tercuman.core.Phase
import org.emdatra.tercuman.core.Side
import org.emdatra.tercuman.core.Strings
import org.emdatra.tercuman.core.Utterance
import org.emdatra.tercuman.core.Who
import org.emdatra.tercuman.core.Wire
import org.emdatra.tercuman.core.halfLines
import org.emdatra.tercuman.core.reduce
import org.emdatra.tercuman.core.statusCaption
import org.emdatra.tercuman.ui.components.SeamState

// States of the conversation screen for its screenshot and behaviour tests, built the way the view-model builds
// them: the reducer over a fixture, then `halfLines` and `statusCaption`.

internal val SAMPLE_STRINGS: Strings = Strings.load()
internal val SAMPLE_PAIR = LanguagePair(Lang.ar, Lang.tr)

/** The state after the server messages of fixture [name], up to and including the one [last] picks (all by default). */
internal fun replayed(name: String, last: (String) -> Boolean = { false }): ConversationState {
    val texts = serverLines(name).filterIsInstance<String>()
    val end = texts.indexOfLast(last).let { if (it < 0) texts.lastIndex else it }
    return texts.take(end + 1).fold(ConversationState()) { s, json -> reduce(s, Wire.decodeServer(json)!!, SAMPLE_PAIR) }
}

/** What the view-model would show for [state]: both halves, both captions, and the given seam and flags. */
internal fun uiOf(
    state: ConversationState,
    seam: SeamState,
    ended: EndReason? = null,
    canReplayForGuest: Boolean = false,
    pair: LanguagePair = SAMPLE_PAIR,
): ConversationUi = ConversationUi(
    owner = halfLines(state, Side.owner),
    guest = halfLines(state, Side.guest),
    ownerCaption = statusCaption(state, Side.owner, pair, SAMPLE_STRINGS, ended),
    guestCaption = statusCaption(state, Side.guest, pair, SAMPLE_STRINGS, ended),
    seam = seam,
    speaker = state.who.takeIf { state.phase == Phase.hearing || state.phase == Phase.translating || state.phase == Phase.speaking },
    pair = pair,
    mode = ListenMode.auto,
    handheld = false,
    canReplayForGuest = canReplayForGuest,
    fix = null,
    ended = ended,
    canReplay = canReplayForGuest,
)

/** A final, translated utterance; `me` speaks Arabic, the guest Turkish. */
internal fun said(
    id: String,
    who: Who,
    source: String,
    target: String,
    sourceFlags: List<Flag> = emptyList(),
    targetFlags: List<Flag> = emptyList(),
): Utterance = Utterance(
    id = id, who = who,
    sourceLang = if (who == Who.me) Lang.ar else Lang.tr, source = source, sourceFlags = sourceFlags, final = true,
    targetLang = if (who == Who.me) Lang.tr else Lang.ar, target = target, targetFlags = targetFlags, translated = true,
    options = emptyMap(), failed = null,
)

/** The Arabic of the date line: "القسط" is flagged in it. */
internal const val LONG_NEWEST_AR = "ممكن، القسط الأول بتاريخ 15-01-2027."

private val B1 = said("", Who.me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?")
private val B2 = said("", Who.guest, "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.")
private val B3 = said("", Who.me, "ممكن أشوفه اليوم بعد العصر؟", "Bugün ikindiden sonra görebilir miyim?")
private val B4 = said("", Who.guest, "Tabii, beşte olur mu?", "طبعاً، هل الساعة الخامسة مناسبة لك؟")
private val B7 = said("", Who.me, "هل الفواتير مشمولة بالإيجار؟", "Faturalar kiraya dahil mi?")
private val B8 = said("", Who.guest, "Su dahil, elektrik ve doğalgaz değil.", "الماء مشمول، أما الكهرباء والغاز فلا.")
private val B9 = said("", Who.me, "كم التأمين المطلوب؟", "Ne kadar depozito gerekiyor?")
private val B10 = said("", Who.guest, "İki kira, yani elli bin lira.", "إيجار شهرين، أي خمسون ألف ليرة.")
private val B11 = said("", Who.me, "ممكن أدفع على دفعتين؟", "İki taksitte ödeyebilir miyim?")

/** Arabic with a Latin name and a phone number; its Turkish translation has both too. */
internal val MIXED = said(
    "", Who.me, "تمام. إذا تأخرت اتصل بـ Mehmet Yılmaz على 0532 555 12 34",
    "Tamam. Gecikirsem Mehmet Yılmaz'ı 0532 555 12 34'ten arayın.",
)

/** The long Turkish word, wider than a line at font scale 1.3. */
internal val LONG_WORD = said("", Who.guest, "Çekoslovakyalılaştıramadıklarımızdanmışsınız, değil mi?", "يبدو أنك لست من هنا، أليس كذلك؟")

/** The date in groups; "القسط" is flagged in its Arabic translation (the owner half). */
internal val FLAGGED_DATE = said(
    "", Who.guest, "Olur, ilk taksit 15-01-2027 tarihinde.", LONG_NEWEST_AR,
    targetFlags = listOf(Flag(1, LONG_NEWEST_AR.indexOf("القسط"), LONG_NEWEST_AR.indexOf("القسط") + 5)),
)

private fun numbered(vararg u: Utterance) = u.mapIndexed { i, it -> it.copy(id = "u${i + 1}") }

/**
 * Twelve utterances of a rent conversation (plan Review Focus 5), the hard ones newest so that they are on screen:
 * the long Turkish word is the newest (Live on both halves), the Arabic line with a Latin name and a phone number
 * before it and the flagged date line before that (Recent). Older lines scroll away under the controls row.
 */
internal val TWELVE: List<Utterance> = numbered(B1, B2, B3, B4, B7, B8, B9, B10, B11, FLAGGED_DATE, MIXED, LONG_WORD)

/** The same conversation with the two hard lines the other way round: the mixed Arabic line Live, the long word Recent. */
internal val TWELVE_MIXED_LAST: List<Utterance> = numbered(B1, B2, B3, B4, B7, B8, B9, B10, B11, FLAGGED_DATE, LONG_WORD, MIXED)

internal val TWELVE_STATE = ConversationState(
    connection = Connection.online, phase = Phase.translating, who = Who.guest, utterances = TWELVE,
)

internal val TWELVE_MIXED_LAST_STATE = ConversationState(
    connection = Connection.online, phase = Phase.translating, who = Who.me, utterances = TWELVE_MIXED_LAST,
)

/** Records every action, by name and arguments, in the order called. */
internal class RecordingActions : ConversationActions {
    val calls = mutableListOf<String>()
    override fun toggleListening() { calls += "toggleListening" }
    override fun openHistory() { calls += "openHistory" }
    override fun openSettings() { calls += "openSettings" }
    override fun toggleLayout() { calls += "toggleLayout" }
    override fun replayForGuest() { calls += "replayForGuest" }
    override fun openFix(id: String, flag: Int) { calls += "openFix $id $flag" }
    override fun talk(who: Who, down: Boolean) { calls += "talk $who $down" }
    override fun chooseFix(replacement: String) { calls += "chooseFix $replacement" }
    override fun keepWord() { calls += "keepWord" }
    override fun dismissFix() { calls += "dismissFix" }
    override fun setGuestLanguage(lang: Lang) { calls += "setGuestLanguage $lang" }

    /** The texts and languages of every replay, exactly as passed. */
    val replays = mutableListOf<Pair<String, Lang>>()
    override fun replay(text: String, lang: Lang) {
        calls += "replay $lang"
        replays += text to lang
    }
}

/**
 * Figma A2 / iOS 06: the fix sheet of "القصر" (fixture `fix-a-word` up to its `options`) over two earlier lines of
 * the rent dialogue. Without [options] the alternatives have not arrived yet.
 */
internal fun fixUi(options: Boolean = true): ConversationUi {
    val state = replayed("fix-a-word") { "\"options\"" in it }
    val u1 = state.utterances.single()
    val flag = u1.sourceFlags.single()
    val shown = state.copy(utterances = listOf(B1.copy(id = "1/u1"), B2.copy(id = "1/u2")) + state.utterances)
    return uiOf(shown, SeamState.Idle, canReplayForGuest = true).copy(
        fix = FixUi(u1.id, flag.n, u1.source.substring(flag.start, flag.end), if (options) u1.options[flag.n].orEmpty() else emptyList()),
    )
}

/** Figma iOS 10: the rent dialogue in handheld mode while the guest's last sentence is read to the owner. */
internal fun handheldUi(): ConversationUi =
    uiOf(replayed("rent-dialogue").copy(phase = Phase.speaking, who = Who.guest), SeamState.Guest, canReplayForGuest = true)
        .copy(handheld = true)
