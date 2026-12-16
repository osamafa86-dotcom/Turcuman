import Foundation
import Testing
@testable import Tercuman

/// The speaker's position (`AudioEngine.framesPlayed`) as `PlaybackLedger` keeps it: only written audio whose buffer
/// has played back counts.
struct PlaybackLedgerTests {
    @Test func writtenAudioIsCutIntoSlicesOfAtMostTheGivenFrames() {
        var ledger = PlaybackLedger()
        let slices = ledger.add(pcm(frames: 1_000), sliceFrames: 480)
        #expect(slices.map(\.frames) == [480, 480, 40])
        #expect(slices.map(\.pcm.count) == [960, 960, 80])
        #expect(slices.map(\.serial) == [0, 1, 2])
        #expect(ledger.written == 1_000)
        #expect(ledger.presented == 0)
    }

    @Test func slicesKeepTheBytesInOrder() {
        var ledger = PlaybackLedger()
        let data = Data((0..<20).map { UInt8($0) })
        let slices = ledger.add(data[4...], sliceFrames: 3) // a slice of Data, as the player may pass
        #expect(slices.map(\.pcm) == [Data([4, 5, 6, 7, 8, 9]), Data([10, 11, 12, 13, 14, 15]), Data([16, 17, 18, 19])])
    }

    @Test func aTrailingOddByteIsIgnored() {
        var ledger = PlaybackLedger()
        #expect(ledger.add(Data([1]), sliceFrames: 480).isEmpty)
        #expect(ledger.add(Data([1, 2, 3]), sliceFrames: 480).map(\.frames) == [1])
        #expect(ledger.written == 1)
    }

    @Test func thePositionMovesOnlyWhenASliceHasPlayedBack() {
        var ledger = PlaybackLedger()
        let slices = ledger.add(pcm(frames: 960), sliceFrames: 480)
        #expect(ledger.presented == 0) // written, nothing played yet: no advance through time alone
        ledger.played(through: slices[0].serial)
        #expect(ledger.presented == 480)
        ledger.played(through: slices[1].serial)
        #expect(ledger.presented == 960)
        #expect(ledger.pending.isEmpty)
    }

    @Test func thePositionNeverPassesWhatWasWritten() {
        var ledger = PlaybackLedger()
        let slices = ledger.add(pcm(frames: 500), sliceFrames: 480)
        ledger.played(through: slices[1].serial)
        ledger.played(through: slices[1].serial) // a report repeated
        ledger.played(through: 1_000) // a report for a slice never written
        #expect(ledger.presented == 500)
        #expect(ledger.presented == ledger.written)
    }

    /// A slice that converted to no frames of its own, or whose report was lost, counts with the next one reported.
    @Test func aReportCountsEveryPendingSliceBeforeIt() {
        var ledger = PlaybackLedger()
        let slices = ledger.add(pcm(frames: 1_440), sliceFrames: 480)
        ledger.played(through: slices[1].serial)
        #expect(ledger.presented == 960)
        #expect(ledger.pending.map(\.serial) == [slices[2].serial])
    }

    @Test func aResetForgetsEverythingAndALateReportFromBeforeItMovesNothing() {
        var ledger = PlaybackLedger()
        let old = ledger.add(pcm(frames: 960), sliceFrames: 480)
        ledger.played(through: old[0].serial)
        ledger.reset()
        #expect(ledger.presented == 0)
        #expect(ledger.written == 0)
        let new = ledger.add(pcm(frames: 480), sliceFrames: 480)
        #expect(new[0].serial > old[1].serial)
        ledger.played(through: old[1].serial) // the flushed player reports the buffer it dropped
        #expect(ledger.presented == 0)
        ledger.played(through: new[0].serial)
        #expect(ledger.presented == 480)
    }

    private func pcm(frames: Int) -> Data { Data(repeating: 0, count: frames * 2) }
}
