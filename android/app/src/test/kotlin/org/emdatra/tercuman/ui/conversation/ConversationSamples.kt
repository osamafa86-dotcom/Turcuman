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

/** The newest translation for the owner: "القسط" is flagged in it. */
internal const val LONG_NEWEST_AR = "ممكن، القسط الأول بتاريخ 15-01-2027."

/**
 * Twelve utterances of a rent conversation (plan Review Focus 5): an Arabic line with a Latin name and a phone
 * number, a long Turkish word, a date in groups, and a flag on the newest line of the owner half.
 */
internal val TWELVE: List<Utterance> = listOf(
    said("u1", Who.me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?"),
    said("u2", Who.guest, "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
    said("u3", Who.me, "ممكن أشوفه اليوم بعد العصر؟", "Bugün ikindiden sonra görebilir miyim?"),
    said("u4", Who.guest, "Tabii, beşte olur mu?", "طبعاً، هل الساعة الخامسة مناسبة لك؟"),
    said(
        "u5", Who.me, "تمام. إذا تأخرت اتصل بـ Mehmet Yılmaz على 0532 555 12 34",
        "Tamam. Gecikirsem Mehmet Yılmaz'ı 0532 555 12 34'ten arayın.",
    ),
    said("u6", Who.guest, "Çekoslovakyalılaştıramadıklarımızdanmışsınız, değil mi?", "يبدو أنك لست من هنا، أليس كذلك؟"),
    said("u7", Who.me, "هل الفواتير مشمولة بالإيجار؟", "Faturalar kiraya dahil mi?"),
    said("u8", Who.guest, "Su dahil, elektrik ve doğalgaz değil.", "الماء مشمول، أما الكهرباء والغاز فلا."),
    said("u9", Who.me, "كم التأمين المطلوب؟", "Ne kadar depozito gerekiyor?"),
    said("u10", Who.guest, "İki kira, yani elli bin lira.", "إيجار شهرين، أي خمسون ألف ليرة."),
    said("u11", Who.me, "ممكن أدفع على دفعتين؟", "İki taksitte ödeyebilir miyim?"),
    said(
        "u12", Who.guest, "Olur, ilk taksit 15-01-2027 tarihinde.", LONG_NEWEST_AR,
        targetFlags = listOf(Flag(1, LONG_NEWEST_AR.indexOf("القسط"), LONG_NEWEST_AR.indexOf("القسط") + 5)),
    ),
)

internal val TWELVE_STATE = ConversationState(
    connection = Connection.online, phase = Phase.translating, who = Who.guest, utterances = TWELVE,
)

/** Records every action, by name and arguments, in the order called. */
internal class RecordingActions : ConversationActions {
    val calls = mutableListOf<String>()
    override fun toggleListening() { calls += "toggleListening" }
    override fun openHistory() { calls += "openHistory" }
    override fun openSettings() { calls += "openSettings" }
    override fun toggleLayout() { calls += "toggleLayout" }
    override fun openMyLanguage() { calls += "openMyLanguage" }
    override fun openGuestLanguage() { calls += "openGuestLanguage" }
    override fun replayForGuest() { calls += "replayForGuest" }
    override fun openFix(id: String, flag: Int) { calls += "openFix $id $flag" }
    override fun talk(who: Who, down: Boolean) { calls += "talk $who $down" }
}
