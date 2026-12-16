// The phone's microphone and speaker for a conversation (spec section 5, "Recording"): one `AVAudioEngine` with the
// platform's voice processing (its echo canceller) while the microphone runs. It carries out what the core decides
// (`Mic`, `PCMSink`, `AudioEngineRules`, `PlaybackLedger`) and decides nothing itself: it keeps only the calls to
// AVFAudio and the hops between threads.
// AVFAudio's types are handed to the audio threads that use them; see `PCMConvert` for the import.
@preconcurrency import AVFAudio
import Foundation
import os
import TercumanCore

/// The microphone (`Mic`) and the speaker the player writes to (`PCMSink`), on one engine so that the echo
/// canceller hears what the speaker plays.
///
/// - The engine runs while the microphone is started, or while the sink is open and has been written to. With the
///   microphone it runs with voice processing on; without it, it never touches the input (no microphone in use, no
///   permission needed), as on the saved-conversation screen.
/// - Every change of what runs (the microphone starts or stops, a rebuild) builds a new engine; audio written and not
///   yet presented is scheduled again on it, from the start of the slice that was playing. After `stop()` with audio
///   still waiting, the speaker-only engine is built one main-actor turn later, and only if audio is still waiting
///   then (`AudioEngineRules.turnAfterStop`): the conversation calls `stopAll()` in the same turn, so a pause during
///   speech builds nothing. Until then the position stands still and nothing written is lost.
/// - When the microphone's engine does not start, an open sink loses its audio too and stops being able to play
///   (`canPlay` false, as a failure for good); the conversation then holds the session and calls `stopAll()` anyway.
/// - The engine stopping by itself while it is meant to run (ruling I42): a configuration change, or the engine found
///   not running at one of this class's own entry points (`start` while started, `open`, `write`). Either rebuilds the
///   engine and starts it again (ruling I31). When that fails, or when it keeps happening with no audio in between
///   (`AudioEngineRules.maxRebuildsWithoutAudio`), the engine tears itself down: an open sink stops being able to
///   play (`canPlay` false at once), and a started microphone calls `onStopped`: at once after a configuration
///   change; on the next main-actor turn when found inside `open` or `write` (ruling I45: the handler stops the
///   player, which must not happen inside the player's own call), unless a `start` came in between; `start` answers
///   false instead. No timer watches the engine, and none is needed: the other known causes of a stop, an
///   interruption and a media-services reset, reach the conversation through the audio route, which stops the
///   microphone itself; and the system stops running audio objects when a session is deactivated under them, which
///   happens only after the conversation has stopped them.
/// - Frames and playback reports reach the main actor through one ordered hop (the main queue) and carry the number
///   of the engine that produced them; `AudioEngineRules` says which still count. So no frame reaches `onFrame` after
///   `stop()` or `onStopped`, and no report from a replaced or stopped player moves the position; reports about audio
///   dropped by a flush are `PlaybackLedger`'s to ignore.
@MainActor final class AudioEngine: Mic, PCMSink {
    var onStopped: (@MainActor () -> Void)?
    private(set) var canPlay = false

    private let notifications: NotificationCenter
    private var rules = AudioEngineRules()
    /// The running engine: `rules.graph`'s AVFAudio objects.
    private var graph: Graph?
    /// Set while the microphone is started.
    private var onFrame: (@MainActor (Data) -> Void)?
    /// The sample rate of the open sink; nil while released.
    private var playbackRate: Int?
    private var ledger = PlaybackLedger()

    /// The running engine and what hangs on it.
    private final class Graph {
        let id: UInt64
        let engine: AVAudioEngine
        let player: AVAudioPlayerNode
        let playerFormat: AVAudioFormat
        let withMic: Bool
        var observer: (any NSObjectProtocol)?
        /// From the sink's sample rate to `playerFormat`; made at the first slice after an `open` or a flush.
        var playbackConverter: AVAudioConverter?

        init(id: UInt64, engine: AVAudioEngine, player: AVAudioPlayerNode, playerFormat: AVAudioFormat, withMic: Bool) {
            self.id = id
            self.engine = engine
            self.player = player
            self.playerFormat = playerFormat
            self.withMic = withMic
        }

        /// Drops what the player node holds and makes it ready for more, at whatever sample rate comes next.
        func resetPlayer() {
            player.stop()
            playbackConverter = nil
            if engine.isRunning { player.play() }
        }
    }

    init(notifications: NotificationCenter = .default) {
        self.notifications = notifications
    }

    /// Written audio is waiting to be presented.
    private var audioWaiting: Bool { playbackRate != nil && !ledger.pending.isEmpty }

    // MARK: - Mic

    func start(onFrame: @escaping @MainActor (Data) -> Void) -> Bool {
        if !rules.micStarted && AVAudioApplication.shared.recordPermission != .granted { return false }
        switch rules.start(engineRunning: graph?.engine.isRunning ?? false) {
        case .replaceHandler:
            self.onFrame = onFrame
            return true
        case .build, .rebuild:
            guard install(withMic: true) else {
                rules.startFailed()
                self.onFrame = nil
                return false
            }
            rules.micRunning()
            self.onFrame = onFrame
            return true
        case .refuse:
            self.onFrame = nil
            removeGraph()
            failPlayback()
            return false
        }
    }

    func stop() {
        switch rules.stop(audioWaiting: audioWaiting) {
        case .nothing:
            return
        case .removeEngine:
            onFrame = nil
            removeGraph()
        case .removeEngineAndWaitOneTurn:
            onFrame = nil
            removeGraph()
            Self.onMain { [weak self] in self?.turnAfterStop() }
        }
    }

    private func turnAfterStop() {
        if rules.turnAfterStop(audioWaiting: audioWaiting) { _ = install(withMic: false) }
    }

    // MARK: - PCMSink

    func open(sampleRate: Int) {
        ledger.reset()
        if let graph, !graph.engine.isRunning {
            handle(.foundStopped)
        } else {
            graph?.resetPlayer()
        }
        playbackRate = nil
        canPlay = false
        guard PCMConvert.int16Mono(sampleRate: Double(sampleRate)) != nil else { return }
        playbackRate = sampleRate
        canPlay = true
    }

    func write(_ pcm: Data) {
        guard canPlay, let rate = playbackRate else { return }
        let slices = ledger.add(pcm, sliceFrames: max(1, rate / 50)) // 20 ms slices
        guard !slices.isEmpty else { return }
        guard let graph else {
            // After a `stop()`, the turn that follows it builds the speaker-only engine for what is waiting.
            if !rules.waitingAfterStop { _ = install(withMic: false) } // schedules everything pending
            return
        }
        guard graph.engine.isRunning else {
            handle(.foundStopped) // a rebuild schedules everything pending, these slices included
            return
        }
        for slice in slices {
            guard schedule(slice, on: graph) else {
                failPlayback()
                return
            }
        }
    }

    func framesPlayed() -> Int64 { ledger.presented }

    func flush() {
        ledger.reset()
        graph?.resetPlayer()
    }

    func release() {
        ledger.reset()
        playbackRate = nil
        canPlay = false
        guard let graph else { return }
        if graph.withMic { graph.resetPlayer() } else { removeGraph() }
    }

    // MARK: - The engine

    /// Replaces the engine (if any) with a new one, with or without the microphone, and schedules on it the audio
    /// written and not yet presented. False when the new engine would not start: nothing runs then, and an open sink
    /// can no longer play.
    private func install(withMic: Bool) -> Bool {
        removeGraph()
        guard let built = makeGraph(withMic: withMic) else {
            rules.removed()
            failPlayback()
            return false
        }
        graph = built
        if playbackRate != nil {
            for slice in ledger.pending {
                guard schedule(slice, on: built) else {
                    failPlayback()
                    break
                }
            }
        }
        return true
    }

    private func makeGraph(withMic: Bool) -> Graph? {
        let id = rules.built(withMic: withMic)
        let engine = AVAudioEngine()
        var capture: AVAudioConverter?
        if withMic {
            // Voice processing first: it changes the input's format, which is read after it.
            do { try engine.inputNode.setVoiceProcessingEnabled(true) } catch { return nil }
            capture = PCMConvert.captureConverter(from: engine.inputNode.outputFormat(forBus: 0))
            guard capture != nil else { return nil }
        }
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let playerFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        guard playerFormat.sampleRate > 0, playerFormat.channelCount > 0 else { return nil }
        engine.connect(player, to: engine.mainMixerNode, format: playerFormat)
        let graph = Graph(id: id, engine: engine, player: player, playerFormat: playerFormat, withMic: withMic)
        if let capture { installTap(on: engine.inputNode, converter: capture, graph: id) }
        graph.observer = notifications.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { @Sendable [weak self] _ in
            Self.onMain { self?.handle(.configurationChange(graph: id)) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            tearDown(graph)
            return nil
        }
        player.play()
        return graph
    }

    /// The tap runs on an audio thread. The converter and the chunker are its own (behind a lock that is never
    /// contended: the tap is called one buffer at a time); whole frames go to the main actor in one hop per buffer.
    private func installTap(on input: AVAudioInputNode, converter: AVAudioConverter, graph id: UInt64) {
        let state = OSAllocatedUnfairLock(uncheckedState: Capture(converter: converter))
        input.installTap(onBus: 0, bufferSize: 1920, format: nil) { @Sendable [weak self] buffer, _ in
            let frames = state.withLockUnchecked { $0.frames(from: buffer) }
            guard !frames.isEmpty else { return }
            Self.onMain { self?.deliver(frames, graph: id) }
        }
    }

    /// What the tap thread owns: the converter to 16 kHz and the cutting into 1280-byte frames.
    private struct Capture {
        var converter: AVAudioConverter
        var chunker = FrameChunker()

        mutating func frames(from buffer: AVAudioPCMBuffer) -> [Data] {
            if buffer.format != converter.inputFormat, let fresh = PCMConvert.captureConverter(from: buffer.format) {
                converter = fresh // the input's format moved under the tap
            }
            return chunker.push(PCMConvert.toInt16Mono16k(buffer, using: converter))
        }
    }

    private func removeGraph() {
        guard let graph else { return }
        self.graph = nil
        rules.removed()
        tearDown(graph)
    }

    private func tearDown(_ graph: Graph) {
        if let observer = graph.observer {
            notifications.removeObserver(observer)
            graph.observer = nil
        }
        if graph.withMic { graph.engine.inputNode.removeTap(onBus: 0) }
        graph.player.stop()
        graph.engine.stop()
        if graph.withMic { try? graph.engine.inputNode.setVoiceProcessingEnabled(false) }
    }

    /// Converts `slice` for `graph`'s player and schedules it; its playback report names the graph and the slice.
    /// False when the conversion fails.
    private func schedule(_ slice: PlaybackLedger.Slice, on graph: Graph) -> Bool {
        guard let rate = playbackRate else { return false }
        if graph.playbackConverter == nil {
            graph.playbackConverter = PCMConvert.playbackConverter(sampleRate: rate, to: graph.playerFormat)
        }
        guard let converter = graph.playbackConverter,
              let buffer = PCMConvert.bufferFromInt16Mono24k(slice.pcm, to: graph.playerFormat, using: converter)
        else { return false }
        guard buffer.frameLength > 0 else {
            // Less than one output frame: no buffer, so no report of its own (the ledger counts it).
            ledger.convertedToNothing(slice.serial)
            return true
        }
        let id = graph.id
        let serial = slice.serial
        graph.player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
            Self.onMain { self?.slicePlayed(serial, graph: id) }
        }
        return true
    }

    /// The sink cannot play any more: it holds nothing until the next `open`.
    private func failPlayback() {
        guard playbackRate != nil else { return }
        ledger.reset()
        playbackRate = nil
        canPlay = false
        guard let graph else { return }
        if graph.withMic { graph.resetPlayer() } else { removeGraph() }
    }

    /// Carries out what the rules answer to a configuration change or an engine found stopped.
    private func handle(_ trouble: AudioEngineRules.Trouble) {
        switch rules.trouble(trouble) {
        case .ignore:
            return
        case let .rebuild(withMic):
            if install(withMic: withMic) { return }
            if case let .giveUp(stopped) = rules.rebuildFailed(after: trouble) { giveUp(stopped) }
        case let .giveUp(stopped):
            giveUp(stopped)
        }
    }

    /// Lets go of the engine and of the sink's audio now; reports the stopped microphone when the rules say: at once
    /// for a configuration change (its own turn), on the next turn for an engine found stopped inside `open` or
    /// `write`, so that `onStopped` (whose handler stops the player) never runs inside a call this engine serves.
    private func giveUp(_ stopped: AudioEngineRules.StoppedReport) {
        removeGraph()
        failPlayback()
        if stopped != .notDue { onFrame = nil }
        switch stopped {
        case .notDue:
            return
        case .now:
            onStopped?()
        case .nextTurn:
            Self.onMain { [weak self] in self?.turnAfterFailure() }
        }
    }

    private func turnAfterFailure() {
        if rules.turnAfterFailure() { onStopped?() }
    }

    // MARK: - Reports from the audio threads, on the main actor

    private func deliver(_ frames: [Data], graph id: UInt64) {
        for frame in frames {
            // Asked before each frame: `onFrame` may stop the microphone.
            guard rules.mayDeliverFrame(from: id), let onFrame else { return }
            rules.audioWentThrough()
            onFrame(frame)
        }
    }

    private func slicePlayed(_ serial: UInt64, graph id: UInt64) {
        guard rules.mayCountPlayback(from: id, engineRunning: graph?.engine.isRunning ?? false) else { return }
        rules.audioWentThrough()
        ledger.played(through: serial)
    }

    /// Runs `work` on the main actor, after everything already queued there.
    private nonisolated static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }
}
