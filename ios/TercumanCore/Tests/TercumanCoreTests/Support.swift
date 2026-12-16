import Foundation
import TercumanCore

/// The repository root, where `protocol/` and `design/` live. This file is
/// `ios/TercumanCore/Tests/TercumanCoreTests/Support.swift`, five directories below it.
let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 1...5 { url.deleteLastPathComponent() }
    return url
}()

/// Parsed JSON with `JSONDecoder` semantics: `true` and `1` differ, and numbers compare by value (`1` equals `1.0`).
enum JSONValue: Equatable, Decodable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    init(_ json: String) throws {
        self = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    }

    var json: String {
        switch self {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let d): return d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d)
        case .string(let s):
            let e = JSONEncoder()
            e.outputFormatting = .withoutEscapingSlashes
            return String(decoding: (try? e.encode(s)) ?? Data(), as: UTF8.self)
        case .array(let a): return "[" + a.map(\.json).joined(separator: ",") + "]"
        case .object(let o): return "{" + o.map { JSONValue.string($0.key).json + ":" + $0.value.json }.joined(separator: ",") + "}"
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }
}

struct FixtureLine {
    let file: String
    let dir: String
    /// The `msg` object as JSON text; nil for a binary line.
    let msg: String?
}

enum Fixtures {
    /// The lines of one fixture file, by name without extension.
    static func lines(_ name: String) throws -> [FixtureLine] {
        try allLines().filter { $0.file == name + ".jsonl" }
    }

    static func allLines() throws -> [FixtureLine] {
        let dir = repoRoot.appending(path: "protocol/fixtures")
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".jsonl") }.sorted()
        var out: [FixtureLine] = []
        for file in files {
            let text = try String(contentsOf: dir.appending(path: file), encoding: .utf8)
            for raw in text.split(separator: "\n") where !raw.isEmpty {
                let v = try JSONValue(String(raw))
                guard case .string(let d)? = v["dir"] else { continue }
                out.append(FixtureLine(file: file, dir: d, msg: v["msg"]?.json))
            }
        }
        return out
    }
}

/// Reads a client frame back into a `ClientMsg`, independently of `Wire`.
enum TestDecode {
    static func client(_ json: String) -> ClientMsg? {
        guard let v = try? JSONValue(json), case .string(let type)? = v["type"] else { return nil }
        func s(_ k: String) -> String? { if case .string(let x)? = v[k] { return x }; return nil }
        func b(_ k: String) -> Bool? { if case .bool(let x)? = v[k] { return x }; return nil }
        func n(_ k: String) -> Double? { if case .number(let x)? = v[k] { return x }; return nil }
        func lang(_ k: String) -> Lang? { s(k).flatMap(Lang.init(rawValue:)) }
        switch type {
        case "hello":
            guard let mine = lang("mine"), let guest = lang("guest"), let mode = s("mode").flatMap(ListenMode.init(rawValue:)),
                  let speak = b("speak"), let voice = s("voice").flatMap(Voice.init(rawValue:)), let rate = n("rate") else { return nil }
            return .hello(mine: mine, guest: guest, mode: mode, speak: speak, voice: voice, rate: rate)
        case "config":
            return .config(guest: lang("guest"), mode: s("mode").flatMap(ListenMode.init(rawValue:)), speak: b("speak"),
                           voice: s("voice").flatMap(Voice.init(rawValue:)), rate: n("rate"))
        case "ptt":
            guard let who = s("who").flatMap(Who.init(rawValue:)), let down = b("down") else { return nil }
            return .ptt(who: who, down: down)
        case "pause": return .pause
        case "resume": return .resume
        case "bye": return .bye
        case "playback":
            guard let id = s("id"), let st = s("state").flatMap(PlaybackState.init(rawValue:)) else { return nil }
            return .playback(id: id, state: st)
        case "fix":
            guard let id = s("id"), let f = n("flag"), let r = s("replacement") else { return nil }
            return .fix(id: id, flag: Int(f), replacement: r)
        case "keep":
            guard let id = s("id"), let f = n("flag") else { return nil }
            return .keep(id: id, flag: Int(f))
        case "speak":
            guard let id = s("id"), let t = s("text"), let l = lang("lang") else { return nil }
            return .speak(id: id, text: t, lang: l)
        default: return nil
        }
    }
}

/// Virtual time for tests: `advance(by:)` runs the work that falls due, in time order (equal times in the
/// order they were scheduled), synchronously, including work scheduled by work it runs. Nothing waits.
@MainActor final class ManualScheduler: Scheduler {
    private(set) var now: Duration = .zero
    private var queue: [Entry] = []
    private var scheduled = 0

    private final class Entry: ScheduledWork {
        let due: Duration
        let order: Int
        let work: @MainActor () -> Void
        var cancelled = false

        init(due: Duration, order: Int, work: @escaping @MainActor () -> Void) {
            self.due = due
            self.order = order
            self.work = work
        }

        func cancel() { cancelled = true }
    }

    func after(_ delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        let entry = Entry(due: now + max(delay, .zero), order: scheduled, work: work)
        scheduled += 1
        queue.append(entry)
        return entry
    }

    /// Work scheduled and neither run nor cancelled.
    var pending: Int { queue.filter { !$0.cancelled }.count }

    func advance(by delay: Duration) {
        let target = now + delay
        while let next = queue.filter({ !$0.cancelled && $0.due <= target }).min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) {
            queue.removeAll { $0 === next }
            now = next.due
            next.work()
        }
        now = target
    }
}

/// A microphone the test drives: it records starts and stops, can refuse to start, delivers the frames the test
/// chooses while started, and can stop by itself as a microphone that could not be restarted does.
@MainActor final class FakeMic: Mic {
    var onStopped: (@MainActor () -> Void)?
    /// What the next `start` answers.
    var available = true
    private(set) var starts = 0
    private(set) var stops = 0
    private var onFrame: (@MainActor (Data) -> Void)?

    var running: Bool { onFrame != nil }

    func start(onFrame: @escaping @MainActor (Data) -> Void) -> Bool {
        starts += 1
        guard available else { return false }
        self.onFrame = onFrame
        return true
    }

    func stop() {
        stops += 1
        onFrame = nil
    }

    /// Delivers `frame` if started; false otherwise.
    @discardableResult func emit(_ frame: Data) -> Bool {
        guard let onFrame else { return false }
        onFrame(frame)
        return true
    }

    /// The started microphone stopped by itself and could not be started again.
    func stopByItself() {
        guard running else { return }
        onFrame = nil
        onStopped?()
    }
}
