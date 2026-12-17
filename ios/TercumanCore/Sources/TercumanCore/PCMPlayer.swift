// Plays the engine's speech and reports what the speaker really did (spec section 3, `playback`), as the Android
// client's `PcmPlayer`.
import Foundation

/// Where PCM s16le mono goes: the phone's speaker in the app, a fake in tests. Its calls return at once; `write`
/// never blocks on the device.
///
/// A sink that cannot play keeps nothing: when `open` cannot build the device's output, or the device refuses a
/// write for good, `canPlay` is false from then on, `write` drops what it is given and nothing is held, until an
/// `open` that works.
@MainActor public protocol PCMSink: AnyObject {
    /// True from an `open` that worked until `release` or a failure for good.
    var canPlay: Bool { get }
    /// Opens (again, if open) for `sampleRate`; see `canPlay` for whether it worked.
    func open(sampleRate: Int)
    /// Queues `pcm` after everything written before it. The player only ever writes whole frames (an even count).
    ///
    /// Neither `open` nor `write` calls back into the player, directly or through anything that does (such as
    /// `Mic.onStopped`, whose handler stops the player): a failure found during the call is reported on a later
    /// main-actor turn. (The player still keeps its counts right if a sink does.)
    func write(_ pcm: Data)
    /// Frames of written audio that the speaker has presented since `open` or the last `flush`. Only written audio
    /// counts: the position does not advance while nothing written is waiting (an underrun, or between ids), and it
    /// never exceeds the frames written since `open` or `flush`. (A player node's render time counts silence and
    /// is not this position.)
    func framesPlayed() -> Int64
    /// Discards everything written and not yet presented; `framesPlayed` counts from zero again.
    func flush()
    func release()
}

/// Plays `AudioEvent`s in order, one id after another, and reports `PlaybackEvent`s from what the sink has really
/// presented: `started` once the sink's position passes the first sample of an id, `ended` once it passes the last
/// one after the id's `end`. Ids are opaque: utterance and replay ids are treated alike.
///
/// Synchronous and on the main actor. While anything is queued it looks at the sink's position every 20 ms through
/// the scheduler; so it keeps looking while an id has a `start` and no `end` or `stop` (the engine ends every id).
/// As on Android, an id that is stopped less than one look after its first sample was presented gets neither
/// `started` nor `ended`.
///
/// The player does not trust the sink's position past what it has written: a position beyond the frames written
/// counts as "everything written has played", never more, and audio written after that is measured from the
/// position at the time it was written. So a sink that counts silence cannot make an id `started` before its first
/// sample is presented, nor `ended` before its last.
///
/// When the sink cannot play (`canPlay` false after opening, or later), the player drops everything it holds and
/// reports nothing more for it; an id already started gets no `ended` (the engine closes it by itself). The next
/// `start` opens the sink again.
///
/// An odd byte at the end of a chunk waits for the next chunk of the same id; an odd byte at the end of an id's
/// audio is dropped, so every id starts on a whole frame.
///
/// Events are reported once the call or poll that caused them has been handled in full, in the order they
/// happened. `onEvent` may call back into the player; what that call reports is reported from inside it, before the
/// outer callback returns.
@MainActor public final class PCMPlayer: Player {
    public var onEvent: (@MainActor (PlaybackEvent) -> Void)?

    private let sink: any PCMSink
    private let scheduler: any Scheduler

    /// One id's audio. Its frames sit in the sink's timeline from `start`; it is kept until it has ended.
    private final class Segment {
        let id: String
        var start: Int64
        /// What was written to the sink for this id, whole frames only.
        var chunks: [Data] = []
        var bytes = 0
        /// The odd byte of the last chunk, waiting for the next chunk of this id.
        var carry: UInt8?
        var complete = false
        var started = false
        var frames: Int64 { Int64(bytes / PCMPlayer.bytesPerFrame) }

        init(id: String, start: Int64) {
            self.id = id
            self.start = start
        }
    }

    /// Ids written to the sink and not yet reported ended, in playing order.
    private var queue: [Segment] = []
    /// The id whose chunks are arriving: between its `start` and its `end` or `stop`.
    private var receiving: Segment?
    /// Frames written to the sink since it was opened or flushed.
    private var written: Int64 = 0
    /// Frames the sink's position has counted beyond what was written (silence) since it was opened or flushed.
    private var skew: Int64 = 0
    private var openRate: Int?
    /// Changed whenever the player lets go of everything it holds (`silence`, `abandon`).
    private var epoch = 0
    private var watch: (any ScheduledWork)?

    private var pending: [PlaybackEvent] = []
    private var depth = 0

    private nonisolated static let bytesPerFrame = 2 // s16le mono
    private static let pollInterval: Duration = .milliseconds(20)

    public init(sink: any PCMSink, scheduler: any Scheduler) {
        self.sink = sink
        self.scheduler = scheduler
    }

    /// Audio held for ids not yet ended: kept to write again after a flush.
    var heldBytes: Int { queue.reduce(0) { $0 + $1.bytes } }

    /// Whether the position watcher is running.
    var watching: Bool { watch != nil }

    public func handle(_ event: AudioEvent) {
        handling {
            switch event {
            case let .start(id, sampleRate):
                start(id, sampleRate: sampleRate)
            case let .chunk(id, pcm):
                if let segment = receiving, segment.id == id { append(segment, pcm) }
            case let .end(id):
                if let segment = receiving, segment.id == id { finish(segment) }
            case let .stop(id):
                if let id { stop(id) } else { silence() }
            }
        }
    }

    public func stopAll() {
        handling { silence() }
    }

    private func silence() {
        epoch &+= 1
        cancelWatch()
        if let playing = queue.first(where: { $0.started }) { pending.append(.ended(playing.id)) }
        queue.removeAll()
        receiving = nil
        written = 0
        skew = 0
        if openRate != nil {
            sink.release()
            openRate = nil
        }
    }

    private func start(_ id: String, sampleRate: Int) {
        if let segment = receiving { finish(segment) } // the protocol ends one id before the next starts
        if openRate != sampleRate || !sink.canPlay {
            if openRate != nil { silence() }
            sink.open(sampleRate: sampleRate)
            openRate = sampleRate
            skew = 0
            guard sink.canPlay else {
                openRate = nil // nothing is queued, so this id's chunks and end are dropped
                return
            }
        }
        let segment = Segment(id: id, start: written)
        queue.append(segment)
        receiving = segment
        if watch == nil { scheduleWatch() }
    }

    private func append(_ segment: Segment, _ pcm: Data) {
        var bytes = Data()
        if let carry = segment.carry { bytes.append(carry) }
        bytes.append(pcm)
        segment.carry = nil
        if bytes.count % Self.bytesPerFrame == 1, let last = bytes.last {
            segment.carry = last
            bytes.removeLast()
        }
        guard !bytes.isEmpty else { return }
        _ = position() // audio written now is measured from the position now
        // Counted before the write, so that a sink calling back into the player from `write` (against its contract)
        // cannot leave a count that a `stopAll` made inside the call has already reset.
        segment.chunks.append(bytes)
        segment.bytes += bytes.count
        written += Int64(bytes.count / Self.bytesPerFrame)
        sink.write(bytes)
    }

    private func finish(_ segment: Segment) {
        segment.complete = true
        segment.carry = nil
        receiving = nil
    }

    /// Silences `id` at once; whatever is queued with it keeps its place.
    private func stop(_ id: String) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        let segment = queue[index]
        if receiving === segment { receiving = nil }
        if segment.started { pending.append(.ended(id)) }
        let played = position()
        queue.remove(at: index)
        if segment.bytes == 0 { return }
        // Its frames are in the sink: flush, and write again what had not been presented of the others. Everything
        // is counted before the first write; a `stopAll` made from inside a write (against the sink's contract) ends
        // the rewrite.
        sink.flush()
        written = 0
        skew = 0
        var rewrites: [Data] = []
        for other in queue {
            let skipFrames = min(max(played - other.start, 0), other.frames)
            other.start = written - skipFrames
            var skipBytes = Int(skipFrames) * Self.bytesPerFrame
            for chunk in other.chunks {
                if skipBytes >= chunk.count {
                    skipBytes -= chunk.count
                    continue
                }
                rewrites.append(skipBytes == 0 ? chunk : Data(chunk[(chunk.startIndex + skipBytes)...]))
                skipBytes = 0
            }
            written += other.frames - skipFrames
        }
        let epoch = self.epoch
        for data in rewrites {
            guard self.epoch == epoch else { return }
            sink.write(data)
        }
    }

    private func scheduleWatch() {
        watch = scheduler.after(Self.pollInterval) { [weak self] in
            guard let self else { return }
            self.handling { self.poll() }
        }
    }

    private func poll() {
        watch = nil
        if sink.canPlay { report(played: position()) } else { abandon() }
        if !queue.isEmpty { scheduleWatch() }
    }

    private func cancelWatch() {
        watch?.cancel()
        watch = nil
    }

    /// The sink failed for good: drop everything, report nothing more, stop watching.
    private func abandon() {
        epoch &+= 1
        cancelWatch()
        queue.removeAll()
        receiving = nil
        written = 0
        skew = 0
        openRate = nil
    }

    /// The sink's position in frames written: a position past what was written means everything written has
    /// played, and the excess (silence the sink counted) is remembered so that later audio is not measured
    /// against it.
    private func position() -> Int64 {
        let played = sink.framesPlayed() - skew
        guard played > written else { return played }
        skew += played - written
        return written
    }

    /// Reports, in order, what `played` frames mean for each queued id.
    private func report(played: Int64) {
        var kept: [Segment] = []
        for segment in queue {
            if !segment.started && segment.frames > 0 && played > segment.start {
                segment.started = true
                pending.append(.started(segment.id))
            }
            if segment.complete && played >= segment.start + segment.frames {
                if segment.started { pending.append(.ended(segment.id)) }
            } else {
                kept.append(segment)
            }
        }
        queue = kept
    }

    /// Runs `body`, then, unless this is a call made from inside another, reports what it found. A sink that has
    /// failed since the player last looked is abandoned first, so nothing more is written to it or reported for it.
    private func handling(_ body: () -> Void) {
        depth += 1
        if openRate != nil && !sink.canPlay { abandon() }
        body()
        depth -= 1
        guard depth == 0 else { return }
        while !pending.isEmpty {
            let event = pending.removeFirst()
            onEvent?(event)
        }
    }
}
