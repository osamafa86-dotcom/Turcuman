// The bookkeeping of the app's audio engine (the `Mic` and the speaker's `PCMSink` over one `AVAudioEngine`), without
// the platform calls (ruling I43). The app's engine asks these rules and carries out the answers; the speaker's
// position is `PlaybackLedger`'s.
import Foundation

/// Which engine runs, which reports from the audio threads still count, and what to do when the engine stops by
/// itself.
///
/// - Every engine the app builds gets a number (`built`); a frame or a playback report names the engine it came
///   from. A frame is delivered only while the microphone is started and its engine is the current one, which has
///   the microphone: so none after `stop`, none after the microphone was given up, and none from an engine of an
///   earlier `start`. A playback report counts only from the current engine while it runs; reports about audio
///   dropped by a flush, an `open` or a `release` are the ledger's to ignore (`PlaybackLedger`'s serials).
/// - Trouble is a configuration change of the current engine, or the current engine found stopped at one of the
///   app's entry points (ruling I42). Either rebuilds the same engine and starts it again, until
///   `maxRebuildsWithoutAudio` rebuilds have come with no frame captured and no audio played in between; the next
///   gives up. Giving up, or a rebuild that fails, lets go of the engine; `onStopped` is due only if the microphone
///   was started, once, and never after `stop`.
/// - `stop` with written audio still waiting does not build a speaker-only engine at once: one main-actor turn later
///   (`turnAfterStop`) it is built only if audio is still waiting and nothing else has built an engine meanwhile. The
///   conversation calls `stopAll` in the same turn as `stop`, so a pause normally builds nothing.
public struct AudioEngineRules: Equatable, Sendable {
    /// The engine that runs: its number, and whether it has the microphone.
    public struct Graph: Equatable, Sendable {
        public let id: UInt64
        public let withMic: Bool

        public init(id: UInt64, withMic: Bool) {
            self.id = id
            self.withMic = withMic
        }
    }

    /// What `start` asks of the engine.
    public enum Start: Equatable, Sendable {
        /// Already running: only the frame handler is replaced.
        case replaceHandler
        /// Build an engine with the microphone (replacing a speaker-only one), then `micRunning` or `startFailed`.
        case build
        /// The microphone's engine was found stopped: build it again, then `micRunning` or `startFailed`.
        case rebuild
        /// Found stopped once too often: the microphone is given up; let go of the engine and answer false.
        case refuse
    }

    /// What `stop` asks of the engine.
    public enum Stop: Equatable, Sendable {
        /// The microphone was not started.
        case nothing
        /// Tear the engine down.
        case removeEngine
        /// Tear the engine down and call `turnAfterStop` one main-actor turn later.
        case removeEngineAndWaitOneTurn
    }

    public enum Trouble: Equatable, Sendable {
        /// The engine `graph` posted a configuration change.
        case configurationChange(graph: UInt64)
        /// The current engine was found not running at an entry point while it is meant to run.
        case foundStopped
    }

    public enum Response: Equatable, Sendable {
        /// Not about the current engine: nothing to do.
        case ignore
        /// Build the same kind of engine again; then, if that fails, `rebuildFailed`.
        case rebuild(withMic: Bool)
        /// Let go of the engine, stop playback for good, and call `onStopped` if `notifyStopped`.
        case giveUp(notifyStopped: Bool)
    }

    public static let maxRebuildsWithoutAudio = 3

    /// The engine built and not torn down.
    public private(set) var graph: Graph?
    /// From a `start` that worked until `stop` or until the microphone is given up.
    public private(set) var micStarted = false
    public private(set) var rebuildsWithoutAudio = 0
    /// Between a `stop` that left audio waiting and the `turnAfterStop` after it.
    public private(set) var waitingAfterStop = false
    private var nextID: UInt64 = 0

    public init() {}

    // MARK: - Engines

    /// An engine is being built, replacing any: its number. If it does not start, `removed` follows.
    public mutating func built(withMic: Bool) -> UInt64 {
        let id = nextID
        nextID &+= 1
        graph = Graph(id: id, withMic: withMic)
        return id
    }

    /// The engine was torn down.
    public mutating func removed() {
        graph = nil
    }

    // MARK: - The microphone

    public mutating func start(engineRunning: Bool) -> Start {
        guard micStarted else {
            rebuildsWithoutAudio = 0
            waitingAfterStop = false
            return .build
        }
        if engineRunning && graph?.withMic == true { return .replaceHandler }
        rebuildsWithoutAudio += 1
        guard rebuildsWithoutAudio <= Self.maxRebuildsWithoutAudio else {
            micStarted = false
            graph = nil
            return .refuse
        }
        return .rebuild
    }

    /// The engine with the microphone runs: frames may be delivered.
    public mutating func micRunning() {
        micStarted = true
    }

    /// The engine `start` asked for did not start: the microphone is off (`start` answers false; no `onStopped`).
    public mutating func startFailed() {
        micStarted = false
        graph = nil
    }

    public mutating func stop(audioWaiting: Bool) -> Stop {
        guard micStarted else { return .nothing }
        micStarted = false
        guard audioWaiting else { return .removeEngine }
        waitingAfterStop = true
        return .removeEngineAndWaitOneTurn
    }

    /// One main-actor turn after a `stop` that left audio waiting: whether to build a speaker-only engine now. No when
    /// nothing is waiting any more (a `stopAll` or a flush came in between), when an engine was built meanwhile, or
    /// when the microphone started again.
    public mutating func turnAfterStop(audioWaiting: Bool) -> Bool {
        guard waitingAfterStop else { return false }
        waitingAfterStop = false
        return audioWaiting && graph == nil
    }

    // MARK: - Reports from the audio threads

    public func mayDeliverFrame(from id: UInt64) -> Bool {
        micStarted && graph == Graph(id: id, withMic: true)
    }

    public func mayCountPlayback(from id: UInt64, engineRunning: Bool) -> Bool {
        engineRunning && graph?.id == id
    }

    /// A frame was captured or audio was played: the engine works, the rebuild count starts again.
    public mutating func audioWentThrough() {
        rebuildsWithoutAudio = 0
    }

    // MARK: - Trouble

    public mutating func trouble(_ trouble: Trouble) -> Response {
        guard let graph else { return .ignore }
        if case let .configurationChange(id) = trouble, id != graph.id { return .ignore }
        rebuildsWithoutAudio += 1
        guard rebuildsWithoutAudio <= Self.maxRebuildsWithoutAudio else { return giveUp() }
        return .rebuild(withMic: graph.withMic)
    }

    /// The rebuild `trouble` asked for did not start.
    public mutating func rebuildFailed() -> Response {
        giveUp()
    }

    private mutating func giveUp() -> Response {
        let notify = micStarted
        micStarted = false
        graph = nil
        return .giveUp(notifyStopped: notify)
    }
}
