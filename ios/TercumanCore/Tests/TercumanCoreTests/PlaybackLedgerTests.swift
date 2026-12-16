import Foundation
import Testing
import TercumanCore

/// The speaker's position (the app's `AudioEngine.framesPlayed`) as `PlaybackLedger` keeps it: only written audio
/// whose buffer has played back counts.
@Suite struct PlaybackLedgerTests {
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

    // MARK: - Slices that convert to no frames (a short tail at an output rate below the sink's)

    /// 1 000 frames at 24 kHz slice to 480 + 480 + 40; at a 16 kHz or 8 kHz output the 40-frame tail may give no
    /// frame. The id's position must still reach what was written once the slices that have buffers report.
    @Test func aTailThatConvertsToNothingIsCountedWithTheSliceBeforeIt() {
        var ledger = PlaybackLedger()
        let slices = ledger.add(pcm(frames: 1_000), sliceFrames: 480)
        #expect(slices.map(\.frames) == [480, 480, 40])
        ledger.convertedToNothing(slices[2].serial)
        #expect(ledger.written == 1_000)
        ledger.played(through: slices[0].serial)
        #expect(ledger.presented == 480)
        ledger.played(through: slices[1].serial) // the last report that will ever come
        #expect(ledger.presented == 1_000)
        #expect(ledger.pending.isEmpty)
    }

    @Test func aSliceThatConvertsToNothingWithASlicePendingBeforeItWaitsForThatSlicesReport() {
        var ledger = PlaybackLedger()
        let first = ledger.add(pcm(frames: 480), sliceFrames: 480)
        let tail = ledger.add(pcm(frames: 1), sliceFrames: 480)
        ledger.convertedToNothing(tail[0].serial)
        #expect(ledger.presented == 0) // not counted before the audio ahead of it has played
        #expect(ledger.pending.map(\.serial) == [first[0].serial])
        #expect(ledger.pending.map(\.frames) == [481])
        #expect(ledger.pending.first?.pcm.count == 962) // written again whole after a rebuild
        ledger.played(through: first[0].serial)
        #expect(ledger.presented == 481)
    }

    @Test func aSliceThatConvertsToNothingWithNothingPendingIsPresentedAtOnce() {
        var ledger = PlaybackLedger()
        let first = ledger.add(pcm(frames: 480), sliceFrames: 480)
        ledger.played(through: first[0].serial)
        let tail = ledger.add(pcm(frames: 1), sliceFrames: 480)
        ledger.convertedToNothing(tail[0].serial)
        #expect(ledger.presented == 481)
        #expect(ledger.presented == ledger.written)
        #expect(ledger.pending.isEmpty)
    }

    @Test func severalSlicesInARowThatConvertToNothingAllJoinTheSliceBeforeThem() {
        var ledger = PlaybackLedger()
        let first = ledger.add(pcm(frames: 480), sliceFrames: 480)
        let tails = ledger.add(pcm(frames: 3), sliceFrames: 1)
        #expect(tails.count == 3)
        for tail in tails { ledger.convertedToNothing(tail.serial) }
        #expect(ledger.pending.map(\.frames) == [483])
        ledger.played(through: first[0].serial)
        #expect(ledger.presented == 483)

        // With nothing pending, several in a row are presented at once.
        let more = ledger.add(pcm(frames: 2), sliceFrames: 1)
        for slice in more { ledger.convertedToNothing(slice.serial) }
        #expect(ledger.presented == 485)
        #expect(ledger.pending.isEmpty)
    }

    @Test func aSliceThatConvertsToNothingAfterAFlushIsCountedInTheNewPositionOnly() {
        var ledger = PlaybackLedger()
        let old = ledger.add(pcm(frames: 960), sliceFrames: 480)
        ledger.reset()
        ledger.convertedToNothing(old[1].serial) // about a slice the flush dropped: nothing
        #expect(ledger.presented == 0)
        #expect(ledger.written == 0)
        let new = ledger.add(pcm(frames: 520), sliceFrames: 480)
        ledger.convertedToNothing(new[1].serial)
        ledger.played(through: new[0].serial)
        #expect(ledger.presented == 520)
        #expect(ledger.pending.isEmpty)
    }

    @Test func aSliceThatConvertsToNothingIsCountedOnceOnly() {
        var ledger = PlaybackLedger()
        let slices = ledger.add(pcm(frames: 481), sliceFrames: 480)
        ledger.convertedToNothing(slices[1].serial)
        ledger.convertedToNothing(slices[1].serial)
        ledger.played(through: slices[1].serial)
        ledger.played(through: slices[0].serial)
        #expect(ledger.presented == 481)
    }

    private func pcm(frames: Int) -> Data { Data(repeating: 0, count: frames * 2) }
}
