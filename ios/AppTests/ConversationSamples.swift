import Foundation
@testable import Tercuman
import TercumanCore

// States of the conversation screen for its snapshot and behaviour tests, built the way the controller builds them:
// the reducer over a fixture of protocol/fixtures/, then `halfLines` and `statusCaption`. The same samples as the
// Android screen's tests (ConversationSamples.kt).

enum ConversationSamples {
    static let pair = LanguagePair(mine: .ar, guest: .tr)

    /// The repository's protocol/fixtures, found from this file's own path (this file is directly in ios/AppTests/).
    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("protocol/fixtures")

    /// The state after the server messages of fixture `name`, up to and including the last one `last` picks (all of
    /// them when it picks none).
    static func replayed(_ name: String, upTo last: (String) -> Bool = { _ in false }) throws -> ConversationState {
        let text = try String(contentsOf: fixtures.appendingPathComponent("\(name).jsonl"), encoding: .utf8)
        var messages: [String] = []
        for raw in text.split(separator: "\n") where !raw.isEmpty {
            guard let line = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
                  line["dir"] as? String == "s2c", let msg = line["msg"] else { continue }
            let json = try JSONSerialization.data(withJSONObject: msg, options: [.withoutEscapingSlashes])
            messages.append(String(decoding: json, as: UTF8.self))
        }
        let end = messages.lastIndex(where: last) ?? messages.count - 1
        var state = ConversationState()
        for json in messages[...end] {
            guard let msg = Wire.decodeServer(json) else { throw SampleError.undecodable(json) }
            state = reduce(state, msg, pair: pair)
        }
        return state
    }

    /// What the controller shows for `state`: both halves, both captions, and the given seam.
    static func ui(
        _ state: ConversationState, seam: SeamState, ended: EndReason? = nil, canReplayForGuest: Bool = false,
        strings: Strings
    ) -> ConversationUi {
        let speaking = state.phase == .hearing || state.phase == .translating || state.phase == .speaking
        return ConversationUi(
            owner: halfLines(state, side: .owner),
            guest: halfLines(state, side: .guest),
            ownerCaption: statusCaption(state, side: .owner, pair: pair, strings: strings, ended: ended),
            guestCaption: statusCaption(state, side: .guest, pair: pair, strings: strings, ended: ended),
            seam: seam,
            speaker: speaking ? state.who : nil,
            pair: pair,
            mode: .auto,
            handheld: false,
            canReplayForGuest: canReplayForGuest,
            fix: nil,
            ended: ended,
            canReplay: canReplayForGuest
        )
    }

    /// A final, translated utterance; `me` speaks Arabic, the guest Turkish.
    static func said(
        _ id: String, _ who: Who, _ source: String, _ target: String,
        sourceFlags: [Flag] = [], targetFlags: [Flag] = []
    ) -> Utterance {
        Utterance(
            id: id, who: who, sourceLang: who == .me ? .ar : .tr, source: source, sourceFlags: sourceFlags, final: true,
            targetLang: who == .me ? .tr : .ar, target: target, targetFlags: targetFlags, translated: true
        )
    }

    /// The flag over the first `word` in `text`, in UTF-16 offsets.
    static func flag(_ n: Int, _ word: String, in text: String) -> Flag {
        guard let range = text.range(of: word) else { return Flag(n: n, start: 0, end: 0) }
        let start = text.utf16.distance(from: text.startIndex, to: range.lowerBound)
        return Flag(n: n, start: start, end: start + word.utf16.count)
    }

    /// The Arabic of the date line: "القسط" is flagged in it.
    static let dateArabic = "ممكن، القسط الأول بتاريخ 15-01-2027."

    /// Twelve utterances of a rent conversation (plan Review Focus 5), the hard ones newest so that they are on
    /// screen: the long Turkish word is the newest (Live on both halves), the Arabic line with a Latin name and a
    /// phone number (on both halves) before it, and the date line, flagged on the owner half, before that.
    static var twelve: [Utterance] {
        let lines = [
            said("", .me, "مرحبا، البيت لسّا للإيجار؟", "Merhaba, ev hâlâ kiralık mı?"),
            said("", .guest, "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
            said("", .me, "ممكن أشوفه اليوم بعد العصر؟", "Bugün ikindiden sonra görebilir miyim?"),
            said("", .guest, "Tabii, beşte olur mu?", "طبعاً، هل الساعة الخامسة مناسبة لك؟"),
            said("", .me, "هل الفواتير مشمولة بالإيجار؟", "Faturalar kiraya dahil mi?"),
            said("", .guest, "Su dahil, elektrik ve doğalgaz değil.", "الماء مشمول، أما الكهرباء والغاز فلا."),
            said("", .me, "كم التأمين المطلوب؟", "Ne kadar depozito gerekiyor?"),
            said("", .guest, "İki kira, yani elli bin lira.", "إيجار شهرين، أي خمسون ألف ليرة."),
            said("", .me, "ممكن أدفع على دفعتين؟", "İki taksitte ödeyebilir miyim?"),
            said(
                "", .guest, "Olur, ilk taksit 15-01-2027 tarihinde.", dateArabic,
                targetFlags: [flag(1, "القسط", in: dateArabic)]),
            said(
                "", .me, "تمام. إذا تأخرت اتصل بـ Mehmet Yılmaz على 0532 555 12 34",
                "Tamam. Gecikirsem Mehmet Yılmaz'ı 0532 555 12 34'ten arayın."),
            said("", .guest, "Çekoslovakyalılaştıramadıklarımızdanmışsınız, değil mi?", "يبدو أنك لست من هنا، أليس كذلك؟"),
        ]
        return lines.enumerated().map { i, u in
            var u = u
            u.id = "u\(i + 1)"
            return u
        }
    }

    /// The twelve while the guest's last sentence is translated.
    static var twelveState: ConversationState {
        ConversationState(connection: .online, phase: .translating, who: .guest, utterances: twelve)
    }

    enum SampleError: Error {
        case undecodable(String)
    }
}

extension ConversationActions {
    /// Actions that do nothing, for the snapshots.
    static var inert: ConversationActions {
        ConversationActions(
            toggleListening: {}, openHistory: {}, openSettings: {}, openMyLanguage: {}, openGuestLanguage: {},
            toggleLayout: {}, replayForGuest: {}, openFix: { _, _ in }
        )
    }

    /// Actions that write their name (and, for `openFix`, the line and flag) into `log`.
    @MainActor static func recording(into log: ActionLog) -> ConversationActions {
        ConversationActions(
            toggleListening: { log.calls.append("toggleListening") },
            openHistory: { log.calls.append("openHistory") },
            openSettings: { log.calls.append("openSettings") },
            openMyLanguage: { log.calls.append("openMyLanguage") },
            openGuestLanguage: { log.calls.append("openGuestLanguage") },
            toggleLayout: { log.calls.append("toggleLayout") },
            replayForGuest: { log.calls.append("replayForGuest") },
            openFix: { id, flag in log.calls.append("openFix \(id) \(flag)") }
        )
    }
}

/// The actions a screen called, in order.
@MainActor final class ActionLog {
    var calls: [String] = []
}
