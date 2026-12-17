// What each half of the screen shows: its lines and its status caption (spec section 5).
import Foundation

public enum Side: Sendable { case owner, guest }
public enum Level: Sendable { case live, recent, old }

/// Why the client will not reconnect: the daily limit (close 4429) or any other end.
public enum EndReason: Sendable { case limit, other }

/// One line of a half; `lang` is the language of `text`, `flags` index into `text`.
public struct Line: Equatable, Identifiable, Sendable {
    public let id: String
    public let role: Who
    public let lang: Lang
    public let text: String
    public let flags: [Flag]
    public let level: Level
    public let failed: Bool

    public init(id: String, role: Who, lang: Lang, text: String, flags: [Flag], level: Level, failed: Bool) {
        self.id = id
        self.role = role
        self.lang = lang
        self.text = text
        self.flags = flags
        self.level = level
        self.failed = failed
    }
}

/// Which status caption a `Caption` is; the raw value is the key of its title in `design/strings.json`.
public enum CaptionKind: String, Sendable {
    case idle = "idle.title"
    case listening = "status.listening"
    case translating = "status.translating"
    case reading = "status.reading"
    case paused = "status.paused"
    case offline = "status.offline"
    case ended = "status.ended"
    case limit = "status.limit"

    public var key: String { rawValue }
}

/// A status caption: its `title` (and `body`, for the idle hint) as drawn, and `kind`, which caption it is.
public struct Caption: Equatable, Sendable {
    public let title: String
    public let body: String?
    public let kind: CaptionKind?

    public init(title: String, body: String? = nil, kind: CaptionKind? = nil) {
        self.title = title
        self.body = body
        self.kind = kind
    }
}

/// What `side` shows, oldest first. Owner half: own speech as heard, the guest's as translated; guest half: the
/// reverse. A line with no text yet on that half is absent; levels are counted over the lines shown.
public func halfLines(_ state: ConversationState, side: Side) -> [Line] {
    let shown = state.utterances.compactMap { u -> (Utterance, String, Bool)? in
        let showsSource = (side == .owner) == (u.who == .me)
        let text = showsSource ? u.source : u.target
        return text.isEmpty ? nil : (u, text, showsSource)
    }
    return shown.enumerated().map { i, item in
        let (u, text, showsSource) = item
        let level: Level
        switch shown.count - 1 - i {
        case 0: level = .live
        case 1, 2: level = .recent
        default: level = .old
        }
        return Line(
            id: u.id, role: u.who,
            lang: showsSource ? u.sourceLang : u.targetLang,
            text: text,
            flags: showsSource ? u.sourceFlags : u.targetFlags,
            level: level,
            failed: u.failed != nil
        )
    }
}

/// The status caption of `side` in that half's language (spec section 5, "Status caption per half"), or `nil` when
/// the half shows none. `ended` is set by the session client when it will not reconnect; it wins over the
/// connection and the phase.
public func statusCaption(
    _ state: ConversationState, side: Side, pair: LanguagePair, strings: Strings, ended: EndReason? = nil
) -> Caption? {
    let lang = side == .owner ? pair.mine : pair.guest
    func status(_ kind: CaptionKind) -> Caption { Caption(title: strings.get(kind.key, lang), kind: kind) }
    if let ended { return status(ended == .limit ? .limit : .ended) }
    if state.connection == .reconnecting || state.connection == .offline { return status(.offline) }
    let mine = side == .owner
    switch state.phase {
    case .idle:
        return Caption(
            title: strings.get(CaptionKind.idle.key, lang),
            body: strings.get("idle.body", lang, ["guestLanguage": strings.languageName(of: pair.guest, in: lang)]),
            kind: .idle
        )
    case .hearing:
        switch state.who {
        case nil: return nil
        case .me?: return status(mine ? .listening : .translating)
        case .guest?: return status(mine ? .translating : .listening)
        }
    case .translating:
        return status(.translating)
    case .speaking:
        switch state.who {
        case nil: return nil
        case .me?: return mine ? status(.reading) : nil
        case .guest?: return mine ? nil : status(.reading)
        }
    case .paused:
        return status(.paused)
    }
}
