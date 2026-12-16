// The phone's microphone and speaker for a conversation (spec section 5, "Recording"): one `AVAudioEngine` with the
// platform's voice processing (its echo canceller) while the microphone runs. It carries out what the core decides
// (`Mic`, `PCMSink`) and decides nothing itself.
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
/// - Every change of what runs (the microphone starts or stops, a configuration change) builds a new engine; audio
///   written and not yet presented is scheduled again on it, from the start of the slice that was playing.
/// - A configuration change while running rebuilds the engine and starts it again (ruling I31). When that fails, or
///   when changes keep coming before any audio has gone through (`maxRebuildsWithoutAudio`), the engine tears itself
///   down: a started microphone calls `onStopped`, an open sink stops being able to play (`canPlay` false).
/// - Frames and playback reports reach the main actor through one ordered hop (the main queue) and carry the number
///   of the engine that produced them; one from an engine that has since been replaced or stopped is dropped. So no
///   frame reaches `onFrame` after `stop()` or `onStopped`, and no report from a flushed or replaced player moves the
///   position.
@MainActor final class AudioEngine: Mic, PCMSink {
    var onStopped: (@MainActor () -> Void)?
    private(set) var canPlay = false

    /// Rebuilds in a row, after configuration changes, with no frame captured and no audio played in between; one
    /// more and the engine gives up rather than rebuild for ever.
    static let maxRebuildsWithoutAudio = 3

    private let notifications: NotificationCenter
    private var graph: Graph?
    private var nextGraphID: UInt64 = 0
    /// Set while the microphone is started.
    private var onFrame: (@MainActor (Data) -> Void)?
    /// The sample rate of the open sink; nil while released.
    private var playbackRate: Int?
    private var ledger = PlaybackLedger()
    private var rebuildsWithoutAudio = 0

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

    // MARK: - Mic

    func start(onFrame: @escaping @MainActor (Data) -> Void) -> Bool {
        if self.onFrame != nil {
            self.onFrame = onFrame
            return true
        }
        guard AVAudioApplication.shared.recordPermission == .granted else { return false }
        rebuildsWithoutAudio = 0
        guard install(withMic: true) else { return false }
        self.onFrame = onFrame
        return true
    }

    func stop() {
        guard onFrame != nil else { return }
        onFrame = nil
        if playbackRate != nil && !ledger.pending.isEmpty {
            _ = install(withMic: false) // the speaker keeps playing what was written, without the microphone
        } else {
            removeGraph()
        }
    }

    // MARK: - PCMSink

    func open(sampleRate: Int) {
        ledger.reset()
        graph?.resetPlayer()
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
            rebuildsWithoutAudio = 0
            _ = install(withMic: false) // schedules everything pending, these slices included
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
        let id = nextGraphID
        nextGraphID &+= 1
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
            Self.onMain { self?.configurationChanged(graph: id) }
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
    private func schedule(_ slice: PlaybackLedger.Slice, on graph: Graph) -> Bool {
        guard let rate = playbackRate else { return false }
        if graph.playbackConverter == nil {
            graph.playbackConverter = PCMConvert.playbackConverter(sampleRate: rate, to: graph.playerFormat)
        }
        guard let converter = graph.playbackConverter else { return false }
        guard let buffer = PCMConvert.bufferFromInt16Mono24k(slice.pcm, to: graph.playerFormat, using: converter) else {
            // The converter gave nothing out for so short a slice (it holds a few frames): they come out with the next
            // slice, whose report counts this one too (`PlaybackLedger.played(through:)`).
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

    // MARK: - Reports from the audio threads, on the main actor

    private func deliver(_ frames: [Data], graph id: UInt64) {
        for frame in frames {
            // Checked before each frame: `onFrame` may stop the microphone.
            guard let graph, graph.id == id, graph.withMic, let onFrame else { return }
            rebuildsWithoutAudio = 0
            onFrame(frame)
        }
    }

    private func slicePlayed(_ serial: UInt64, graph id: UInt64) {
        // A stopped engine reports the buffers it dropped as well: only a running one has played them.
        guard let graph, graph.id == id, graph.engine.isRunning else { return }
        rebuildsWithoutAudio = 0
        ledger.played(through: serial)
    }

    private func configurationChanged(graph id: UInt64) {
        guard let graph, graph.id == id else { return } // an engine already let go of
        let withMic = graph.withMic
        rebuildsWithoutAudio += 1
        if rebuildsWithoutAudio <= Self.maxRebuildsWithoutAudio && install(withMic: withMic) { return }
        removeGraph()
        failPlayback()
        if withMic && onFrame != nil {
            onFrame = nil
            onStopped?()
        }
    }

    /// Runs `work` on the main actor, after everything already queued there.
    private nonisolated static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }
}

/// The written audio not yet presented, and the frames presented since the sink was opened or flushed: the sink's
/// position (`PCMSink.framesPlayed`).
///
/// Written audio is cut into slices, each scheduled as its own buffer, and a slice counts as presented only when the
/// player reports that buffer played back. So the position moves only for written audio that has really been
/// played: never past what was written, and not at all while nothing written is waiting (the player node's render
/// time, which runs through silence, is not used).
struct PlaybackLedger {
    struct Slice: Equatable {
        /// Increasing over the ledger's life, also across `reset`, so that a report about a slice dropped by a
        /// reset can never match a slice written after it.
        let serial: UInt64
        /// PCM s16le mono, whole frames.
        let pcm: Data
        let frames: Int64
    }

    /// Written and not yet presented, in playing order.
    private(set) var pending: [Slice] = []
    /// Frames presented since the last `reset`.
    private(set) var presented: Int64 = 0
    private var nextSerial: UInt64 = 0

    /// Frames written since the last `reset`.
    var written: Int64 { pending.reduce(presented) { $0 + $1.frames } }

    /// Takes `pcm` (a trailing odd byte is ignored) as slices of at most `sliceFrames` frames, and returns them.
    mutating func add(_ pcm: Data, sliceFrames: Int) -> [Slice] {
        let sliceBytes = max(1, sliceFrames) * 2
        let end = pcm.startIndex + pcm.count - pcm.count % 2
        var slices: [Slice] = []
        var start = pcm.startIndex
        while start < end {
            let stop = min(start + sliceBytes, end)
            slices.append(Slice(serial: nextSerial, pcm: Data(pcm[start..<stop]), frames: Int64((stop - start) / 2)))
            nextSerial &+= 1
            start = stop
        }
        pending += slices
        return slices
    }

    /// The slice `serial` has played back, and so has every pending slice before it (one that converted to no
    /// frames of its own, or whose report was lost). A serial no pending slice has changes nothing.
    mutating func played(through serial: UInt64) {
        while let first = pending.first, first.serial <= serial {
            presented += first.frames
            pending.removeFirst()
        }
    }

    /// Forgets everything written; the position counts from zero again.
    mutating func reset() {
        pending = []
        presented = 0
    }
}
