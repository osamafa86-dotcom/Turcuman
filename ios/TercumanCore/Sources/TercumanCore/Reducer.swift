// The pure state transition for one server message (spec section 5, "Reducer rules"). No side effects.
import Foundation

public struct Utterance: Equatable, Sendable {
    public var id: String
    public var who: Who
    public var sourceLang: Lang
    public var source: String
    public var sourceFlags: [Flag]
    public var final: Bool
    public var targetLang: Lang
    public var target: String
    public var targetFlags: [Flag]
    public var translated: Bool
    public var options: [Int: [String]]
    public var failed: String?

    public init(
        id: String, who: Who,
        sourceLang: Lang, source: String, sourceFlags: [Flag] = [], final: Bool = false,
        targetLang: Lang, target: String = "", targetFlags: [Flag] = [], translated: Bool = false,
        options: [Int: [String]] = [:], failed: String? = nil
    ) {
        self.id = id
        self.who = who
        self.sourceLang = sourceLang
        self.source = source
        self.sourceFlags = sourceFlags
        self.final = final
        self.targetLang = targetLang
        self.target = target
        self.targetFlags = targetFlags
        self.translated = translated
        self.options = options
        self.failed = failed
    }
}

public struct ConversationState: Equatable, Sendable {
    public var connection: Connection
    public var phase: Phase
    public var who: Who?
    public var playing: String?
    public var utterances: [Utterance]

    public init(
        connection: Connection = .connecting, phase: Phase = .idle, who: Who? = nil,
        playing: String? = nil, utterances: [Utterance] = []
    ) {
        self.connection = connection
        self.phase = phase
        self.who = who
        self.playing = playing
        self.utterances = utterances
    }
}

public func reduce(_ state: ConversationState, _ msg: ServerMsg, pair: LanguagePair) -> ConversationState {
    var s = state
    switch msg {
    case .ready:
        s.connection = .online
    case let .state(phase, who):
        s.phase = phase
        s.who = who
    case let .partial(id, who, lang, text):
        s.upsert(id, who: who, pair: pair) {
            $0.who = who; $0.sourceLang = lang; $0.targetLang = pair.other(than: who)
            $0.source = text; $0.final = false
        }
    case let .final(id, who, lang, text, flags):
        s.upsert(id, who: who, pair: pair) {
            $0.who = who; $0.sourceLang = lang; $0.targetLang = pair.other(than: who)
            $0.source = text; $0.sourceFlags = flags; $0.final = true
        }
    case let .delta(id, text):
        s.update(id) { $0.target += text }
    case let .translated(id, _, text, flags):
        s.update(id) { $0.target = text; $0.targetFlags = flags; $0.translated = true }
    case let .options(id, flag, options):
        s.update(id) { $0.options[flag] = options }
    case let .revised(id, text, flags):
        s.update(id) {
            $0.source = text; $0.sourceFlags = flags
            $0.target = ""; $0.targetFlags = []; $0.options = [:]; $0.translated = false; $0.failed = nil
        }
    case let .unflagged(id):
        s.update(id) { $0.sourceFlags = []; $0.targetFlags = []; $0.options = [:] }
    case let .dropped(id, _):
        s.utterances.removeAll { $0.id == id }
    case let .audioStart(id, _):
        s.playing = id
    case .audioEnd:
        s.playing = nil
    case let .error(code, _, id, fatal):
        if let id { s.update(id) { $0.failed = code } }
        if fatal { s.connection = .offline }
    case .timing:
        break
    }
    return s
}

private extension LanguagePair {
    /// The language an utterance spoken by `who` is translated into.
    func other(than who: Who) -> Lang { who == .me ? guest : mine }
}

private extension ConversationState {
    mutating func update(_ id: String, _ change: (inout Utterance) -> Void) {
        guard let i = utterances.firstIndex(where: { $0.id == id }) else { return }
        change(&utterances[i])
    }

    /// `partial` and `final` create the utterance at the end of the list when `id` is new.
    mutating func upsert(_ id: String, who: Who, pair: LanguagePair, _ change: (inout Utterance) -> Void) {
        if let i = utterances.firstIndex(where: { $0.id == id }) {
            change(&utterances[i])
            return
        }
        var fresh = Utterance(id: id, who: who, sourceLang: pair.mine, source: "", targetLang: pair.other(than: who))
        change(&fresh)
        utterances.append(fresh)
    }
}

// MARK: - Snapshot JSON

extension ConversationState {
    /// Same shape as the `*.expected.json` fixtures: keys sorted, explicit `null` for an absent `who`,
    /// `playing` and `failed`, option keys as strings. Written by hand because synthesized encoding drops `nil`.
    public func snapshotJSON() -> String {
        let us = utterances.map { u -> String in
            let opts = u.options.keys.sorted { String($0) < String($1) }.map { k in
                "\(jsonString(String(k))):[\((u.options[k] ?? []).map(jsonString).joined(separator: ","))]"
            }.joined(separator: ",")
            return "{" + [
                "\"failed\":\(jsonOptional(u.failed))",
                "\"final\":\(u.final)",
                "\"id\":\(jsonString(u.id))",
                "\"options\":{\(opts)}",
                "\"source\":\(jsonString(u.source))",
                "\"sourceFlags\":\(jsonFlags(u.sourceFlags))",
                "\"sourceLang\":\(jsonString(u.sourceLang.rawValue))",
                "\"target\":\(jsonString(u.target))",
                "\"targetFlags\":\(jsonFlags(u.targetFlags))",
                "\"targetLang\":\(jsonString(u.targetLang.rawValue))",
                "\"translated\":\(u.translated)",
                "\"who\":\(jsonString(u.who.rawValue))",
            ].joined(separator: ",") + "}"
        }
        return "{" + [
            "\"connection\":\(jsonString(connection.rawValue))",
            "\"phase\":\(jsonString(phase.rawValue))",
            "\"playing\":\(jsonOptional(playing))",
            "\"utterances\":[\(us.joined(separator: ","))]",
            "\"who\":\(jsonOptional(who?.rawValue))",
        ].joined(separator: ",") + "}"
    }
}

private func jsonString(_ s: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    // Encoding a String cannot fail.
    return String(decoding: (try? encoder.encode(s)) ?? Data("\"\"".utf8), as: UTF8.self)
}

private func jsonOptional(_ s: String?) -> String { s.map(jsonString) ?? "null" }

private func jsonFlags(_ flags: [Flag]) -> String {
    "[" + flags.map { "{\"end\":\($0.end),\"n\":\($0.n),\"start\":\($0.start)}" }.joined(separator: ",") + "]"
}
