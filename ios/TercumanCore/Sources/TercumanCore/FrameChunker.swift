// Cuts microphone reads into the engine's frames (spec section 3: 40 ms, 1280 bytes).
import Foundation

/// Cuts microphone reads of any length into frames of exactly `frameBytes`; a short remainder waits for the next read.
public struct FrameChunker: Sendable {
    public let frameBytes: Int
    /// Bytes of the frame being filled; always fewer than `frameBytes` between calls.
    private var pending = Data()

    public init(frameBytes: Int = 1280) {
        precondition(frameBytes > 0, "a frame holds at least one byte")
        self.frameBytes = frameBytes
    }

    /// The whole frames completed by `data`, in order. `data` may be a slice; each frame is indexed from zero.
    public mutating func push(_ data: Data) -> [Data] {
        var frames: [Data] = []
        var read = data.startIndex
        while read < data.endIndex {
            let n = min(frameBytes - pending.count, data.endIndex - read)
            pending.append(data[read..<(read + n)])
            read += n
            if pending.count == frameBytes {
                frames.append(pending)
                pending = Data()
            }
        }
        return frames
    }

    /// Forgets the remainder, e.g. when the microphone stops.
    public mutating func reset() {
        pending = Data()
    }
}
