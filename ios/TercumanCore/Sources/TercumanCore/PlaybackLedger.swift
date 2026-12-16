// The speaker's position for the app's `PCMSink` (`framesPlayed`): what the audio engine has written to the player
// node and what of it has really played back.
import Foundation

/// The written audio not yet presented, and the frames presented since the sink was opened or flushed.
///
/// Written audio is cut into slices, each scheduled as its own buffer, and a slice counts as presented only when the
/// player reports that buffer played back. So the position moves only for written audio that has really been
/// played: never past what was written, and not at all while nothing written is waiting (the player node's render
/// time, which runs through silence, is not used).
///
/// A slice the converter turns into no frames at all (less than one output frame: a short tail at an output rate
/// below the sink's) has no buffer and so no report of its own. It is counted with the slice before it that is still
/// waiting for its report, or as presented at once when none is waiting: it is less than one output frame of sound,
/// so the position never waits on a report that cannot come.
public struct PlaybackLedger: Equatable, Sendable {
    public struct Slice: Equatable, Sendable {
        /// Increasing over the ledger's life, also across `reset`, so that a report about a slice dropped by a
        /// reset can never match a slice written after it.
        public let serial: UInt64
        /// PCM s16le mono, whole frames.
        public fileprivate(set) var pcm: Data
        public fileprivate(set) var frames: Int64

        public init(serial: UInt64, pcm: Data, frames: Int64) {
            self.serial = serial
            self.pcm = pcm
            self.frames = frames
        }
    }

    /// Written and not yet presented, in playing order.
    public private(set) var pending: [Slice] = []
    /// Frames presented since the last `reset`.
    public private(set) var presented: Int64 = 0
    private var nextSerial: UInt64 = 0

    public init() {}

    /// Frames written since the last `reset`.
    public var written: Int64 { pending.reduce(presented) { $0 + $1.frames } }

    /// Takes `pcm` (a trailing odd byte is ignored) as slices of at most `sliceFrames` frames, and returns them.
    public mutating func add(_ pcm: Data, sliceFrames: Int) -> [Slice] {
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

    /// The slice `serial` has played back, and so has every pending slice before it (one whose report was lost). A
    /// serial no pending slice has changes nothing.
    public mutating func played(through serial: UInt64) {
        while let first = pending.first, first.serial <= serial {
            presented += first.frames
            pending.removeFirst()
        }
    }

    /// The slice `serial` converted to no frames and gets no report of its own: it joins the pending slice before it
    /// (its frames and bytes, so a rebuilt engine writes them again together), or, when none is pending before it, it
    /// is presented at once. A serial no pending slice has changes nothing.
    public mutating func convertedToNothing(_ serial: UInt64) {
        guard let index = pending.firstIndex(where: { $0.serial == serial }) else { return }
        let slice = pending.remove(at: index)
        if index > 0 {
            pending[index - 1].frames += slice.frames
            pending[index - 1].pcm.append(slice.pcm)
        } else {
            presented += slice.frames
        }
    }

    /// Forgets everything written; the position counts from zero again.
    public mutating func reset() {
        pending = []
        presented = 0
    }
}
