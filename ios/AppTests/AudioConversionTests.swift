import AVFAudio
import Foundation
import Testing
@testable import Tercuman

/// `PCMConvert`, without an audio engine: buffers made here go through the converters the engine uses.
struct AudioConversionTests {
    /// One second of a 440 Hz sine at 48 kHz stereo float, fed as a microphone tap would (100 ms buffers), gives
    /// exactly one second of 16 kHz mono s16le once the converter is flushed at the end of the stream, and the sine is
    /// still a 440 Hz sine.
    @Test func oneSecondOfA440HzSineAt48kHzStereoFloatGives32000BytesOf16kHzMono() throws {
        let input = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let converter = try #require(PCMConvert.captureConverter(from: input))
        #expect(converter.outputFormat == PCMConvert.captureFormat)
        var data = Data()
        for part in 0..<10 {
            let buffer = try sine(hz: 440, format: input, frames: 4_800, startFrame: part * 4_800)
            data.append(PCMConvert.toInt16Mono16k(buffer, using: converter))
        }
        let beforeFlush = data.count
        data.append(PCMConvert.finishInt16Mono16k(using: converter))
        #expect(data.count == 32_000, "\(data.count) bytes, \(beforeFlush) before the flush")

        let samples = int16Samples(data)
        // 440 cycles in one second cross zero 880 times; a few at the ends may fall either side.
        let crossings = zeroCrossings(samples)
        #expect((875...885).contains(crossings), "\(crossings) zero crossings")
        let peak = samples.map { abs(Int($0)) }.max() ?? 0
        #expect(peak > 8_000, "peak \(peak)") // the sine's energy survived the mix-down (amplitude 0.5 per channel)
    }

    /// 48 000 bytes of 24 kHz mono s16le (one second) give a buffer of one second in the player's format, with the
    /// one channel in both of its channels.
    @Test func fortyEightThousandBytesOf24kHzMonoGiveOneSecondInTheOutputFormat() throws {
        let output = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let converter = try #require(PCMConvert.playbackConverter(sampleRate: 24_000, to: output))
        var data = Data()
        for n in 0..<24_000 {
            let value = Int16(12_000 * sin(2 * Double.pi * 440 * Double(n) / 24_000))
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        #expect(data.count == 48_000)
        let buffer = try #require(PCMConvert.bufferFromInt16Mono24k(data, to: output, using: converter))
        #expect(buffer.format == output)
        #expect(buffer.frameLength == 48_000)
        let channels = try #require(buffer.floatChannelData)
        for channel in 0..<2 {
            let values = UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength))
            let peak = values.map { abs($0) }.max() ?? 0
            #expect(peak > 0.3, "channel \(channel) peak \(peak)")
            let crossings = zeroCrossings(values.map { $0 })
            #expect((875...885).contains(crossings), "channel \(channel): \(crossings) zero crossings")
        }
    }

    /// Slices converted one after another come out as one continuous stream, slice for slice: the engine schedules
    /// each 20 ms slice as its own buffer and counts it played from that buffer's report.
    @Test func twentyMillisecondSlicesEachGiveTheirOwnShareOfOutput() throws {
        let output = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let converter = try #require(PCMConvert.playbackConverter(sampleRate: 24_000, to: output))
        var total: AVAudioFrameCount = 0
        for _ in 0..<50 {
            let slice = Data(repeating: 0x10, count: 960) // 480 frames, 20 ms at 24 kHz
            let buffer = try #require(PCMConvert.bufferFromInt16Mono24k(slice, to: output, using: converter))
            #expect(buffer.frameLength > 0)
            total += buffer.frameLength
        }
        #expect(total == 48_000)
    }

    /// At a player format below the sink's rate (16 kHz, as on a Bluetooth HFP route), the engine's 20 ms slices of
    /// a 1 000-frame chunk (480 + 480 + 40) and a 1-frame tail all convert: none fails, a slice of less than one output
    /// frame gives an empty buffer rather than nil (the engine then counts it with the slice before it), and together
    /// they give the whole chunk's share of output.
    @Test func slicesAtA16kHzOutputAllConvertAndATinyTailGivesAnEmptyBufferNotAFailure() throws {
        let output = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let converter = try #require(PCMConvert.playbackConverter(sampleRate: 24_000, to: output))
        var lengths: [AVAudioFrameCount] = []
        for frames in [480, 480, 40, 1] {
            let slice = Data(repeating: 0x10, count: frames * 2)
            let buffer = try #require(PCMConvert.bufferFromInt16Mono24k(slice, to: output, using: converter))
            #expect(buffer.format == output)
            lengths.append(buffer.frameLength)
        }
        #expect(lengths[0] == 320 && lengths[1] == 320, "\(lengths)")
        #expect(lengths[3] <= 1, "\(lengths)") // a third or two thirds of a frame: at most one, often none
        let total = lengths.reduce(0, +)
        #expect((666...668).contains(total), "\(lengths): 1 001 frames at 24 kHz are 667.3 at 16 kHz")
    }

    @Test func playbackRefusesAFormatThatIsNotTheConvertersAndEmptyData() throws {
        let output = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let other = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let converter = try #require(PCMConvert.playbackConverter(sampleRate: 24_000, to: output))
        #expect(PCMConvert.bufferFromInt16Mono24k(Data(count: 960), to: other, using: converter) == nil)
        #expect(PCMConvert.bufferFromInt16Mono24k(Data(), to: output, using: converter) == nil)
        #expect(PCMConvert.bufferFromInt16Mono24k(Data([1]), to: output, using: converter) == nil)
    }

    @Test func formats() throws {
        let capture = try #require(PCMConvert.captureFormat)
        #expect(capture.commonFormat == .pcmFormatInt16)
        #expect(capture.sampleRate == 16_000)
        #expect(capture.channelCount == 1)
        #expect(capture.isInterleaved)
        #expect(PCMConvert.int16Mono(sampleRate: 0) == nil)
    }
}

private func sine(hz: Double, format: AVAudioFormat, frames: Int, startFrame: Int) throws -> AVAudioPCMBuffer {
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
    buffer.frameLength = AVAudioFrameCount(frames)
    let channels = try #require(buffer.floatChannelData)
    for n in 0..<frames {
        let value = Float(0.5 * sin(2 * Double.pi * hz * Double(startFrame + n) / format.sampleRate))
        for channel in 0..<Int(format.channelCount) { channels[channel][n] = value }
    }
    return buffer
}

private func int16Samples(_ data: Data) -> [Int16] {
    stride(from: 0, to: data.count - 1, by: 2).map { offset in
        let low = UInt16(data[data.startIndex + offset])
        let high = UInt16(data[data.startIndex + offset + 1])
        return Int16(bitPattern: low | high << 8)
    }
}

/// Sign changes, ignoring samples near zero so that converter noise around a crossing counts once.
private func zeroCrossings<T: BinaryFloatingPoint>(_ samples: [T]) -> Int {
    crossings(samples.map { Double($0) }, threshold: 0.01)
}

private func zeroCrossings(_ samples: [Int16]) -> Int {
    crossings(samples.map { Double($0) / 32_768 }, threshold: 0.01)
}

private func crossings(_ samples: [Double], threshold: Double) -> Int {
    var count = 0
    var sign = 0
    for value in samples where abs(value) > threshold {
        let next = value > 0 ? 1 : -1
        if sign != 0 && next != sign { count += 1 }
        sign = next
    }
    return count
}
