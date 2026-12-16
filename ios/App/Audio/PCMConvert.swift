// Sample formats between the phone's audio and the engine's wire (spec section 3): the only place a sample format is
// converted. Capture goes to PCM s16le mono 16 kHz; the engine's PCM s16le mono speech goes to the player node's
// format.
// AVFAudio's buffer and converter types are used from the audio threads that own them; the import keeps the SDK's
// missing Sendable annotations from being errors where such a value is captured by the converter's input block.
@preconcurrency import AVFAudio
import Foundation
import os

enum PCMConvert {
    /// What the engine takes from the microphone: PCM s16le mono 16 kHz.
    static var captureFormat: AVAudioFormat? { int16Mono(sampleRate: 16_000) }

    /// PCM s16 mono at `sampleRate`, interleaved (one channel), as the engine sends its speech; nil for a rate the
    /// platform cannot describe.
    static func int16Mono(sampleRate: Double) -> AVAudioFormat? {
        guard sampleRate > 0 else { return nil }
        return AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)
    }

    /// A converter from what the microphone gives (`input`) to `captureFormat`; several channels are mixed down.
    static func captureConverter(from input: AVAudioFormat) -> AVAudioConverter? {
        guard let output = captureFormat, input.sampleRate > 0, input.channelCount > 0,
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        converter.downmix = true
        return converter
    }

    /// A converter from the engine's PCM s16 mono at `sampleRate` to `output`, the player node's format. The one
    /// channel feeds every output channel. Primed with silence (`.none`): each conversion gives its share of output
    /// at once instead of holding the first frames back, so every slice of audio comes out in its own buffer.
    static func playbackConverter(sampleRate: Int, to output: AVAudioFormat) -> AVAudioConverter? {
        guard let input = int16Mono(sampleRate: Double(sampleRate)), output.sampleRate > 0, output.channelCount > 0,
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        converter.channelMap = Array(repeating: NSNumber(value: 0), count: Int(output.channelCount))
        converter.primeMethod = .none
        return converter
    }

    /// Converts a microphone buffer with `converter` (from `captureConverter`) to PCM s16le mono 16 kHz bytes. The
    /// converter keeps what it cannot give out yet for the next call, so a stream of buffers converts as one.
    static func toInt16Mono16k(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter) -> Data {
        guard buffer.frameLength > 0 else { return Data() }
        return bytes(of: run(converter, input: buffer).outputs)
    }

    /// The end of a captured stream: what `converter` still holds, as PCM s16le mono 16 kHz bytes. The converter is
    /// reset afterwards and can start a new stream.
    static func finishInt16Mono16k(using converter: AVAudioConverter) -> Data {
        let data = bytes(of: run(converter, input: nil).outputs)
        converter.reset()
        return data
    }

    /// Converts PCM s16le mono bytes (an even count; a trailing odd byte is ignored) with `converter` (from
    /// `playbackConverter`) to one buffer in `format`, the converter's output format. The buffer is empty
    /// (`frameLength` 0) when the input is less than one output frame: at an output rate below the input's, a frame or
    /// two of input may give no frame yet. Nil when there is nothing to convert, `format` is not the converter's, or
    /// the conversion fails.
    static func bufferFromInt16Mono24k(
        _ data: Data, to format: AVAudioFormat, using converter: AVAudioConverter
    ) -> AVAudioPCMBuffer? {
        guard format == converter.outputFormat, converter.inputFormat.commonFormat == .pcmFormatInt16,
              converter.inputFormat.channelCount == 1 else { return nil }
        let frames = data.count / 2
        guard frames > 0,
              let input = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: AVAudioFrameCount(frames)),
              let samples = input.int16ChannelData else { return nil }
        data.withUnsafeBytes { raw in
            UnsafeMutableRawPointer(samples[0]).copyMemory(from: raw.baseAddress!, byteCount: frames * 2)
        }
        input.frameLength = AVAudioFrameCount(frames)
        let result = run(converter, input: input)
        guard !result.failed else { return nil }
        guard !result.outputs.isEmpty else { return AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1) }
        return joined(result.outputs, format: format)
    }

    // MARK: - Converting

    /// Runs `converter` over `input` (nil: the end of the stream) and returns every buffer it gave out, and whether
    /// it reported an error.
    private static func run(
        _ converter: AVAudioConverter, input: AVAudioPCMBuffer?
    ) -> (outputs: [AVAudioPCMBuffer], failed: Bool) {
        let ratio = converter.outputFormat.sampleRate / converter.inputFormat.sampleRate
        let frames = Double(input?.frameLength ?? 0)
        // Room for this input and for the frames the converter held from before.
        let capacity = AVAudioFrameCount((frames * ratio).rounded(.up)) + 4096
        // The input block is called on this thread, inside `convert`, as often as the converter needs input. It is
        // given no more frames than it asks for (handed more, it drops the rest); the lock only gives the read offset
        // a Sendable home.
        let total = Int(input?.frameLength ?? 0)
        let offset = OSAllocatedUnfairLock(initialState: 0)
        var outputs: [AVAudioPCMBuffer] = []
        while let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) {
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { wanted, inputStatus in
                guard let input else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                let (start, count) = offset.withLock { read in
                    let count = min(total - read, max(Int(wanted), 1))
                    defer { read += count }
                    return (read, count)
                }
                guard count > 0, let part = slice(input, from: start, count: count) else {
                    inputStatus.pointee = .noDataNow
                    return nil
                }
                inputStatus.pointee = .haveData
                return part
            }
            if status == .error { return (outputs, true) }
            guard output.frameLength > 0 else { break }
            outputs.append(output)
            // Ask again until a call gives nothing more (a full output buffer leaves more to come); the end of the
            // stream and an error end it at once.
            guard status != .endOfStream else { break }
        }
        return (outputs, false)
    }

    private static func bytes(of buffers: [AVAudioPCMBuffer]) -> Data {
        var data = Data()
        for buffer in buffers {
            guard let samples = buffer.int16ChannelData else { continue }
            data.append(Data(bytes: samples[0], count: Int(buffer.frameLength) * 2))
        }
        return data
    }

    /// `count` frames of `buffer` from frame `start`: the buffer itself when that is all of it, else a copy.
    private static func slice(_ buffer: AVAudioPCMBuffer, from start: Int, count: Int) -> AVAudioPCMBuffer? {
        if start == 0 && count == Int(buffer.frameLength) { return buffer }
        guard let part = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(count)) else {
            return nil
        }
        let bytesPerFrame = Int(buffer.format.streamDescription.pointee.mBytesPerFrame)
        let target = UnsafeMutableAudioBufferListPointer(part.mutableAudioBufferList)
        let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        for (to, from) in zip(target, source) {
            guard let destination = to.mData, let origin = from.mData else { continue }
            destination.copyMemory(from: origin + start * bytesPerFrame, byteCount: count * bytesPerFrame)
        }
        part.frameLength = AVAudioFrameCount(count)
        return part
    }

    /// `buffers` (all in `format`) as one buffer.
    private static func joined(_ buffers: [AVAudioPCMBuffer], format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if buffers.count == 1 { return buffers[0] }
        let total = buffers.reduce(0) { $0 + $1.frameLength }
        guard total > 0, let joined = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: total) else { return nil }
        let bytesPerFrame = Int(format.streamDescription.pointee.mBytesPerFrame)
        let target = UnsafeMutableAudioBufferListPointer(joined.mutableAudioBufferList)
        var offset = 0
        for buffer in buffers {
            let source = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            let count = Int(buffer.frameLength) * bytesPerFrame
            for (to, from) in zip(target, source) {
                guard let destination = to.mData, let origin = from.mData else { continue }
                (destination + offset).copyMemory(from: origin, byteCount: count)
            }
            offset += count
        }
        joined.frameLength = total
        return joined
    }
}
