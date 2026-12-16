// The JSON frames the app exchanges with the engine (spec section 3).
import Foundation

/// Server to client text frames.
public enum ServerMsg: Equatable, Sendable {
    case ready(v: Int, session: String, maxSeconds: Int)
    case state(phase: Phase, who: Who?)
    case partial(id: String, who: Who, lang: Lang, text: String)
    case final(id: String, who: Who, lang: Lang, text: String, flags: [Flag])
    case delta(id: String, text: String)
    case translated(id: String, lang: Lang, text: String, flags: [Flag])
    case options(id: String, flag: Int, options: [String])
    case revised(id: String, text: String, flags: [Flag])
    case unflagged(id: String)
    case audioStart(id: String, sampleRate: Int)
    case audioEnd(id: String)
    case dropped(id: String, reason: DropReason)
    /// `code` stays text so a code added by a newer engine does not make the frame undecodable.
    case error(code: String, message: String, id: String?, fatal: Bool)
    case timing(id: String, endpointMs: Double, finalMs: Double, firstTextMs: Double, firstAudioMs: Double?)
}

/// Client to server text frames. Absent optional fields are left out of the JSON, never written as null.
public enum ClientMsg: Equatable, Sendable {
    case hello(mine: Lang, guest: Lang, mode: ListenMode, speak: Bool, voice: Voice, rate: Double)
    case config(guest: Lang? = nil, mode: ListenMode? = nil, speak: Bool? = nil, voice: Voice? = nil, rate: Double? = nil)
    case ptt(who: Who, down: Bool)
    case pause
    case resume
    case playback(id: String, state: PlaybackState)
    case fix(id: String, flag: Int, replacement: String)
    case keep(id: String, flag: Int)
    case speak(id: String, text: String, lang: Lang)
    case bye
}

public enum Wire {
    /// `nil` for an unknown type, a malformed frame or a value outside the schema; unknown fields are ignored.
    public static func decodeServer(_ json: String) -> ServerMsg? {
        let data = Data(json.utf8)
        let decoder = JSONDecoder()
        guard let type = try? decoder.decode(TypeOnly.self, from: data).type else { return nil }
        func body<T: Decodable>(_: T.Type) -> T? { try? decoder.decode(T.self, from: data) }
        switch type {
        case "ready":
            return body(Ready.self).map { .ready(v: $0.v ?? 1, session: $0.session, maxSeconds: $0.maxSeconds) }
        case "state":
            return body(State.self).map { .state(phase: $0.phase, who: $0.who) }
        case "partial":
            return body(Partial.self).map { .partial(id: $0.id, who: $0.who, lang: $0.lang, text: $0.text) }
        case "final":
            return body(Final.self).map { .final(id: $0.id, who: $0.who, lang: $0.lang, text: $0.text, flags: $0.flags) }
        case "delta":
            return body(Delta.self).map { .delta(id: $0.id, text: $0.text) }
        case "translated":
            return body(Translated.self).map { .translated(id: $0.id, lang: $0.lang, text: $0.text, flags: $0.flags) }
        case "options":
            guard let o = body(Options.self), o.options.count == 2 else { return nil }
            return .options(id: o.id, flag: o.flag, options: o.options)
        case "revised":
            return body(Revised.self).map { .revised(id: $0.id, text: $0.text, flags: $0.flags) }
        case "unflagged":
            return body(IdOnly.self).map { .unflagged(id: $0.id) }
        case "audio.start":
            return body(AudioStart.self).map { .audioStart(id: $0.id, sampleRate: $0.sampleRate) }
        case "audio.end":
            return body(IdOnly.self).map { .audioEnd(id: $0.id) }
        case "dropped":
            return body(Dropped.self).map { .dropped(id: $0.id, reason: $0.reason) }
        case "error":
            return body(ErrorFrame.self).map { .error(code: $0.code, message: $0.message, id: $0.id, fatal: $0.fatal) }
        case "timing":
            return body(Timing.self).map {
                .timing(id: $0.id, endpointMs: $0.endpointMs, finalMs: $0.finalMs, firstTextMs: $0.firstTextMs, firstAudioMs: $0.firstAudioMs)
            }
        default:
            return nil
        }
    }

    public static func encodeClient(_ msg: ClientMsg) -> String {
        var f: OutFrame
        switch msg {
        case let .hello(mine, guest, mode, speak, voice, rate):
            f = OutFrame("hello"); f.v = 1; f.mine = mine; f.guest = guest; f.mode = mode; f.speak = speak; f.voice = voice; f.rate = rate
        case let .config(guest, mode, speak, voice, rate):
            f = OutFrame("config"); f.guest = guest; f.mode = mode; f.speak = speak; f.voice = voice; f.rate = rate
        case let .ptt(who, down):
            f = OutFrame("ptt"); f.who = who; f.down = down
        case .pause:
            f = OutFrame("pause")
        case .resume:
            f = OutFrame("resume")
        case let .playback(id, state):
            f = OutFrame("playback"); f.id = id; f.state = state
        case let .fix(id, flag, replacement):
            f = OutFrame("fix"); f.id = id; f.flag = flag; f.replacement = replacement
        case let .keep(id, flag):
            f = OutFrame("keep"); f.id = id; f.flag = flag
        case let .speak(id, text, lang):
            f = OutFrame("speak"); f.id = id; f.text = text; f.lang = lang
        case .bye:
            f = OutFrame("bye")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Every field is a plain string, number or bool: encoding cannot fail.
        return String(decoding: (try? encoder.encode(f)) ?? Data(), as: UTF8.self)
    }

    // MARK: - Frame shapes (private)

    /// One shape for every client frame; synthesized `Encodable` leaves out the nil fields.
    private struct OutFrame: Encodable {
        let type: String
        var v: Int?
        var mine: Lang?
        var guest: Lang?
        var mode: ListenMode?
        var speak: Bool?
        var voice: Voice?
        var rate: Double?
        var who: Who?
        var down: Bool?
        var id: String?
        var state: PlaybackState?
        var flag: Int?
        var replacement: String?
        var text: String?
        var lang: Lang?
        init(_ type: String) { self.type = type }
    }

    private struct TypeOnly: Decodable { let type: String }
    private struct IdOnly: Decodable { let id: String }
    private struct Ready: Decodable { let v: Int?; let session: String; let maxSeconds: Int }
    private struct State: Decodable { let phase: Phase; let who: Who? }
    private struct Partial: Decodable { let id: String; let who: Who; let lang: Lang; let text: String }
    private struct Final: Decodable { let id: String; let who: Who; let lang: Lang; let text: String; let flags: [Flag] }
    private struct Delta: Decodable { let id: String; let text: String }
    private struct Translated: Decodable { let id: String; let lang: Lang; let text: String; let flags: [Flag] }
    private struct Options: Decodable { let id: String; let flag: Int; let options: [String] }
    private struct Revised: Decodable { let id: String; let text: String; let flags: [Flag] }
    private struct AudioStart: Decodable { let id: String; let sampleRate: Int }
    private struct Dropped: Decodable { let id: String; let reason: DropReason }
    private struct ErrorFrame: Decodable { let code: String; let message: String; let id: String?; let fatal: Bool }
    private struct Timing: Decodable {
        let id: String; let endpointMs: Double; let finalMs: Double; let firstTextMs: Double; let firstAudioMs: Double?
    }
}
