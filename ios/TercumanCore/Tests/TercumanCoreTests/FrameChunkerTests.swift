import Foundation
import Testing
@testable import TercumanCore

@Suite struct FrameChunkerTests {
    @Test func frames1280BytesAcrossUnevenReadsRemainderKept() {
        var c = FrameChunker()
        #expect(c.push(Data(count: 1000)).isEmpty)
        #expect(c.push(Data(count: 2000)).map(\.count) == [1280, 1280]) // 440 bytes remain inside
        #expect(c.push(Data(count: 840)).map(\.count) == [1280])
    }

    @Test func framesKeepTheBytesInOrderAcrossReadsAndReadOnlyTheBytesGiven() {
        var c = FrameChunker(frameBytes: 4)
        let read = Data([1, 2, 3, 99, 99])
        #expect(c.push(read.prefix(3)).isEmpty)
        let frames = c.push(Data([4, 5, 6, 7, 8, 9]))
        #expect(frames == [Data([1, 2, 3, 4]), Data([5, 6, 7, 8])])
        #expect(c.push(Data([10, 11, 12])) == [Data([9, 10, 11, 12])])
    }

    @Test func aSliceThatDoesNotStartAtIndexZeroIsReadFromItsOwnStart() {
        var c = FrameChunker(frameBytes: 4)
        let read = Data([99, 1, 2, 3, 4, 5, 99])
        let frames = c.push(read[1..<6])
        #expect(frames == [Data([1, 2, 3, 4])])
        #expect(frames.first?.startIndex == 0, "a frame is indexed from zero")
        #expect(c.push(Data([6, 7, 8])) == [Data([5, 6, 7, 8])])
    }

    @Test func resetDropsTheRemainder() {
        var c = FrameChunker(frameBytes: 4)
        _ = c.push(Data([1, 2, 3]))
        c.reset()
        #expect(c.push(Data([5, 6, 7, 8])) == [Data([5, 6, 7, 8])])
    }

    @Test func aFrameReturnedToTheCallerIsNotChangedByLaterPushes() {
        var c = FrameChunker(frameBytes: 2)
        let first = c.push(Data([1, 2]))
        _ = c.push(Data([3, 4]))
        #expect(first == [Data([1, 2])])
    }
}
