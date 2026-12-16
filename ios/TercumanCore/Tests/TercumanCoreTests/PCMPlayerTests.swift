import Foundation
import Testing
@testable import TercumanCore

/// One player on a virtual clock, with a fake sink, recording what it reports.
@MainActor private final class Rig {
    let scheduler = ManualScheduler()
    let sink = FakeSink()
    let player: PCMPlayer
    var events: [PlaybackEvent] = []

    init() {
        player = PCMPlayer(sink: sink, scheduler: scheduler)
        player.onEvent = { [unowned self] in events.append($0) }
    }

    /// The sink has presented `frames` frames; the player has had time to look.
    func playTo(_ frames: Int64) {
        sink.played = frames
        scheduler.advance(by: .milliseconds(100))
    }

    /// `Start`, a chunk of zero bytes for each count, and (unless `end` is false) `End`.
    func utterance(_ id: String, _ chunkBytes: Int..., end: Bool = true, sampleRate: Int = 24_000) {
        player.handle(.start(id: id, sampleRate: sampleRate))
        for n in chunkBytes { player.handle(.chunk(id: id, pcm: Data(count: n))) }
        if end { player.handle(.end(id: id)) }
    }
}

private let started = PlaybackEvent.started
private let ended = PlaybackEvent.ended

@MainActor @Suite struct PCMPlayerTests {
    // MARK: the Kotlin PcmPlayerTest, case for case

    @Test func startedWhenTheFirstFrameOfAnIdHasPlayedEndedWhenAllOfItsFramesHave() {
        let rig = Rig()
        rig.utterance("u1", 4800, 4800)
        #expect(rig.sink.calls == ["open 24000", "write 4800", "write 4800"])

        rig.playTo(0)
        #expect(rig.events == [])
        rig.playTo(1)
        #expect(rig.events == [started("u1")])
        rig.playTo(4799)
        #expect(rig.events == [started("u1")])
        rig.playTo(4800)
        #expect(rig.events == [started("u1"), ended("u1")])
        rig.playTo(4800)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func endedWaitsForTheEndOfTheIdEvenWhenEveryFrameReceivedSoFarHasPlayed() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(2400)
        #expect(rig.events == [started("u1")])

        rig.player.handle(.end(id: "u1"))
        rig.playTo(2400)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func twoUtterancesQueueEndedU1ComesBeforeStartedOfTheNext() {
        let rig = Rig()
        rig.utterance("u1", 4800, 4800)
        rig.utterance("r1", 4800) // a replay id is played and reported like any other
        #expect(rig.sink.calls == ["open 24000", "write 4800", "write 4800", "write 4800"])

        rig.playTo(1)
        #expect(rig.events == [started("u1")])
        rig.playTo(4800)
        #expect(rig.events == [started("u1"), ended("u1")])
        rig.playTo(4801)
        #expect(rig.events == [started("u1"), ended("u1"), started("r1")])
        rig.playTo(7200)
        #expect(rig.events == [started("u1"), ended("u1"), started("r1"), ended("r1")])
    }

    @Test func aJumpOverAWholeUtteranceStillReportsItInOrder() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.utterance("u2", 4800)
        rig.playTo(3000)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")])
    }

    @Test func anUtteranceWithoutAudioIsNeverReported() {
        let rig = Rig()
        rig.utterance("u1")
        rig.utterance("u2", 4800)
        rig.playTo(1)
        #expect(rig.events == [started("u2")])
        rig.playTo(2400)
        #expect(rig.events == [started("u2"), ended("u2")])
    }

    @Test func stopFlushesTheSinkAndReportsEndedForThePlayingIdOnlyOnce() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(10)
        #expect(rig.events == [started("u1")])

        rig.player.handle(.stop(id: "u1"))
        #expect(rig.sink.calls.last == "flush")
        #expect(rig.events == [started("u1"), ended("u1")])

        rig.player.handle(.end(id: "u1"))
        rig.player.handle(.stop(id: "u1"))
        rig.playTo(2400)
        rig.player.stopAll()
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func stopOfThePlayingIdKeepsTheUtteranceQueuedBehindIt() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.utterance("u2", 4800)
        rig.playTo(10)
        rig.sink.calls.removeAll()

        rig.player.handle(.stop(id: "u1"))
        #expect(rig.sink.calls == ["flush", "write 4800"])
        #expect(rig.events == [started("u1"), ended("u1")])

        rig.playTo(1)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")])
        rig.playTo(2400)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2"), ended("u2")])
    }

    @Test func stopOfAnIdQueuedBehindThePlayingOneLeavesThePlayingOneWhereItWas() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.utterance("u2", 4800)
        rig.playTo(1000)
        rig.sink.calls.removeAll()

        rig.player.handle(.stop(id: "u2"))
        // u2's frames were already in the sink: flushed, and u1 written again from frame 1000 (byte 2000).
        #expect(rig.sink.calls == ["flush", "write 2800"])
        #expect(rig.events == [started("u1")])

        rig.playTo(1400)
        #expect(rig.events == [started("u1"), ended("u1")])
        rig.playTo(5000)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func chunksForAnIdThatWasStoppedAreDiscarded() {
        let rig = Rig()
        rig.player.handle(.start(id: "u1", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u1", pcm: Data(count: 4800)))
        rig.player.handle(.stop(id: "u1"))
        rig.sink.calls.removeAll()

        rig.player.handle(.chunk(id: "u1", pcm: Data(count: 4800)))
        rig.player.handle(.end(id: "u1"))
        rig.playTo(2400)
        #expect(rig.sink.calls == [])
        #expect(rig.events == []) // u1 had not started: nothing to report
    }

    @Test func stopWithoutAnIdSilencesEverythingReportsThePlayingIdOnceAndReleasesTheSink() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.utterance("u2", 4800)
        rig.playTo(10)

        rig.player.handle(.stop(id: nil))
        #expect(rig.sink.calls.last == "release")
        #expect(rig.events == [started("u1"), ended("u1")])

        rig.player.handle(.chunk(id: "u2", pcm: Data(count: 4800)))
        rig.player.stopAll()
        rig.playTo(5000)
        #expect(rig.events == [started("u1"), ended("u1")])

        rig.sink.calls.removeAll()
        rig.utterance("u3", 4800)
        #expect(rig.sink.calls == ["open 24000", "write 4800"])
        rig.playTo(1)
        #expect(rig.events == [started("u1"), ended("u1"), started("u3")])
    }

    @Test func aNewSampleRateReopensTheSink() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(1)
        rig.sink.calls.removeAll()

        rig.player.handle(.start(id: "u2", sampleRate: 16_000))
        #expect(rig.sink.calls == ["release", "open 16000"])
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func aSinkThatCannotOpenKeepsNothingAndReportsNothingAndTheNextStartOpensItAgain() {
        let rig = Rig()
        rig.sink.canOpen = false
        rig.utterance("u1", 4800, 4800)
        #expect(rig.sink.calls == ["open 24000"])
        #expect(rig.player.heldBytes == 0)
        #expect(!rig.player.watching)
        rig.playTo(5000)
        #expect(rig.events == [])

        rig.sink.canOpen = true
        rig.sink.calls.removeAll()
        rig.utterance("u2", 4800)
        #expect(rig.sink.calls == ["open 24000", "write 4800"])
        #expect(rig.player.watching)
        rig.playTo(1)
        #expect(rig.events == [started("u2")])
        rig.playTo(2400)
        #expect(rig.events == [started("u2"), ended("u2")])
    }

    @Test func aSinkThatFailsMidUtteranceHoldsAndReportsNothingMoreAndTheNextStartPlaysAgain() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(10)
        #expect(rig.events == [started("u1")])
        #expect(rig.player.heldBytes == 4800)

        rig.sink.canPlay = false // a write failed for good
        rig.sink.calls.removeAll()
        rig.player.handle(.chunk(id: "u1", pcm: Data(count: 4800)))
        rig.player.handle(.end(id: "u1"))
        #expect(rig.sink.calls == [])
        #expect(rig.player.heldBytes == 0)
        rig.playTo(2400)
        #expect(!rig.player.watching)
        #expect(rig.events == [started("u1")]) // cut off: no ended (the engine closes it)

        rig.utterance("u2", 4800)
        #expect(rig.sink.calls == ["open 24000", "write 4800"])
        rig.playTo(1)
        rig.playTo(2400)
        #expect(rig.events == [started("u1"), started("u2"), ended("u2")])
    }

    @Test func aFailureSeenWhileOnlyWatchingDropsEverythingQueuedAndStopsTheWatcher() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.utterance("u2", 4800)
        rig.playTo(1)
        #expect(rig.player.heldBytes == 9600)

        rig.sink.canPlay = false
        rig.playTo(3000)
        #expect(rig.player.heldBytes == 0)
        #expect(!rig.player.watching)
        #expect(rig.events == [started("u1")])
    }

    // MARK: cases the notes add

    @Test func aShortUtteranceStartsAtOnceWithNoStartThreshold() {
        let rig = Rig()
        rig.utterance("u1", 2) // one frame
        #expect(rig.sink.calls == ["open 24000", "write 2"])
        rig.playTo(1)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func anOddByteWaitsForTheNextChunkOfTheSameIdTheSinkOnlyGetsWholeFrames() {
        let rig = Rig()
        rig.player.handle(.start(id: "u1", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u1", pcm: Data([1, 2, 3])))
        rig.player.handle(.chunk(id: "u1", pcm: Data([4, 5, 6])))
        rig.player.handle(.end(id: "u1"))
        #expect(rig.sink.calls == ["open 24000", "write 2", "write 4"])
        #expect(rig.sink.writes == [Data([1, 2]), Data([3, 4, 5, 6])])
        rig.playTo(2)
        #expect(rig.events == [started("u1")])
        rig.playTo(3)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func anOddTrailingByteOfAnIdIsDroppedAndTheNextIdStartsOnAWholeFrame() {
        let rig = Rig()
        rig.player.handle(.start(id: "u1", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u1", pcm: Data(repeating: 1, count: 4801)))
        rig.player.handle(.end(id: "u1"))
        rig.player.handle(.start(id: "u2", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u2", pcm: Data(repeating: 2, count: 4800)))
        rig.player.handle(.end(id: "u2"))
        #expect(rig.sink.calls == ["open 24000", "write 4800", "write 4800"])
        #expect(rig.sink.writes == [Data(repeating: 1, count: 4800), Data(repeating: 2, count: 4800)])

        rig.playTo(2400)
        #expect(rig.events == [started("u1"), ended("u1")])
        rig.playTo(2401)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")])
        rig.playTo(4800)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2"), ended("u2")])
    }

    @Test func anOddByteLeftWhenTheNextIdStartsWithoutAnEndIsDroppedToo() {
        let rig = Rig()
        rig.player.handle(.start(id: "u1", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u1", pcm: Data(repeating: 1, count: 3)))
        rig.player.handle(.start(id: "u2", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u2", pcm: Data(repeating: 2, count: 2)))
        #expect(rig.sink.writes == [Data([1, 1]), Data([2, 2])])
    }

    @Test func anIdWhoseAudioIsOneByteIsNeverReported() {
        let rig = Rig()
        rig.utterance("u1", 1)
        rig.utterance("u2", 2)
        #expect(rig.sink.calls == ["open 24000", "write 2"])
        rig.playTo(1)
        #expect(rig.events == [started("u2"), ended("u2")])
    }

    @Test func stopOfAQueuedIdWritesTheOthersAgainFromTheFrameTheSinkHadReached() {
        // u1 is in two chunks; the rewrite skips the first chunk whole and part of the second.
        let rig = Rig()
        rig.player.handle(.start(id: "u1", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u1", pcm: Data(repeating: 1, count: 100)))
        rig.player.handle(.chunk(id: "u1", pcm: Data(repeating: 2, count: 100)))
        rig.player.handle(.end(id: "u1"))
        rig.utterance("u2", 100)
        rig.playTo(60)
        rig.sink.calls.removeAll()
        rig.sink.writes.removeAll()

        rig.player.handle(.stop(id: "u2"))
        #expect(rig.sink.calls == ["flush", "write 80"])
        #expect(rig.sink.writes == [Data(repeating: 2, count: 80)])
        rig.playTo(39)
        #expect(rig.events == [started("u1")])
        rig.playTo(40)
        #expect(rig.events == [started("u1"), ended("u1")])
        #expect(!rig.player.watching)
    }

    @Test func aSinkThatFailedIsNotReleasedAndItsStartedIdGetsNoEndedEvenOnStopAll() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(10)
        rig.sink.canPlay = false // failed for good, and the player has not looked yet
        rig.sink.calls.removeAll()

        rig.player.stopAll()
        #expect(rig.sink.calls == [])
        #expect(rig.events == [started("u1")])
        #expect(rig.player.heldBytes == 0)
    }

    @Test func aSinkThatFailedIsOpenedAgainByTheNextStartAtTheSameRate() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.playTo(10)
        rig.sink.canPlay = false
        rig.sink.calls.removeAll()

        rig.utterance("u2", 4800)
        #expect(rig.sink.calls == ["open 24000", "write 4800"])
        rig.playTo(1)
        #expect(rig.events == [started("u1"), started("u2")])
    }

    @Test func theWatcherRunsOnlyWhileSomethingIsQueuedAndPollsEvery20Ms() {
        let rig = Rig()
        #expect(!rig.player.watching)
        rig.utterance("u1", 4800)
        #expect(rig.player.watching)
        #expect(rig.scheduler.pending == 1)

        rig.sink.played = 1
        rig.scheduler.advance(by: .milliseconds(19))
        #expect(rig.events == [])
        rig.scheduler.advance(by: .milliseconds(1))
        #expect(rig.events == [started("u1")])

        rig.playTo(2400)
        #expect(rig.events == [started("u1"), ended("u1")])
        #expect(!rig.player.watching)
        #expect(rig.scheduler.pending == 0)
    }

    @Test func stopAllStopsTheWatcherAndHoldsNothing() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.player.stopAll()
        #expect(!rig.player.watching)
        #expect(rig.scheduler.pending == 0)
        #expect(rig.player.heldBytes == 0)
        #expect(rig.sink.calls == ["open 24000", "write 4800", "release"])
        #expect(rig.events == []) // nothing had started
    }

    @Test func stopAllWithNothingOpenTouchesNothing() {
        let rig = Rig()
        rig.player.stopAll()
        rig.player.handle(.stop(id: nil))
        rig.player.handle(.stop(id: "u1"))
        #expect(rig.sink.calls == [])
        #expect(rig.events == [])
    }

    @Test func chunksAndEndsForAnIdThatIsNotTheOneArrivingAreIgnored() {
        let rig = Rig()
        rig.player.handle(.chunk(id: "u1", pcm: Data(count: 4800))) // before any start
        rig.player.handle(.start(id: "u2", sampleRate: 24_000))
        rig.player.handle(.chunk(id: "u1", pcm: Data(count: 4800)))
        rig.player.handle(.end(id: "u1"))
        rig.player.handle(.chunk(id: "u2", pcm: Data(count: 4800)))
        #expect(rig.sink.calls == ["open 24000", "write 4800"])
        rig.playTo(2400)
        #expect(rig.events == [started("u2")]) // u2 has not ended
    }

    @Test func aCallbackMayCallBackInAndEventsStayInOrder() {
        let rig = Rig()
        rig.player.onEvent = { [unowned rig] event in
            rig.events.append(event)
            if event == started("u1") { rig.player.stopAll() }
        }
        rig.utterance("u1", 4800)
        rig.utterance("u2", 4800)
        rig.playTo(1)
        #expect(rig.events == [started("u1"), ended("u1")])
        #expect(rig.sink.calls.last == "release")
        #expect(!rig.player.watching)
    }

    // MARK: fix round 1

    @Test func aPositionThatCountsSilenceBetweenTwoIdsDoesNotStartTheSecondBeforeItsFirstSamplePlays() {
        let rig = Rig()
        rig.utterance("u1", 4800) // 2400 frames
        rig.playTo(2400)
        #expect(rig.events == [started("u1"), ended("u1")])

        rig.sink.played = 3000 // a sink that wrongly counts 600 frames of silence after u1
        rig.utterance("u2", 4800) // written when the position is 3000: its first sample is position 3001
        rig.playTo(3000)
        #expect(rig.events == [started("u1"), ended("u1")], "u2 has not been heard yet")
        rig.playTo(3001)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")])
        rig.playTo(5399)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")])
        rig.playTo(5400)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2"), ended("u2")])
    }

    @Test func aPositionThatCountsSilenceDuringAnUnderrunDoesNotEndAudioNotYetWritten() {
        let rig = Rig()
        rig.utterance("u1", 2400, end: false) // 1200 frames so far
        rig.playTo(1200)
        #expect(rig.events == [started("u1")])

        rig.playTo(2000) // the network is late; the sink wrongly counts 800 frames of silence
        rig.player.handle(.chunk(id: "u1", pcm: Data(count: 2400))) // 1200 more, from position 2000
        rig.player.handle(.end(id: "u1"))
        rig.playTo(2000)
        #expect(rig.events == [started("u1")], "the second chunk has not played")
        rig.playTo(3199)
        #expect(rig.events == [started("u1")])
        rig.playTo(3200)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func aPositionPastWhatWasWrittenMeansEverythingWrittenHasPlayedNeverMore() {
        let rig = Rig()
        rig.utterance("u1", 4800)
        rig.utterance("u2", 4800, end: false)
        rig.playTo(1_000_000) // far past the 4800 frames written
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")], "u2 is not ended: it has no end yet")
        rig.player.handle(.chunk(id: "u2", pcm: Data(count: 2)))
        rig.player.handle(.end(id: "u2"))
        rig.playTo(1_000_000)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")], "the last frame of u2 was written later")
        rig.playTo(1_000_001)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2"), ended("u2")])
    }

    @Test func stopOfAStartedIdOnASinkThatFailedBeforeThePlayerLookedReportsNoEnded() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(10)
        rig.sink.canPlay = false
        rig.sink.calls.removeAll()

        rig.player.handle(.stop(id: "u1"))
        #expect(rig.sink.calls == [])
        #expect(rig.events == [started("u1")])
        #expect(rig.player.heldBytes == 0)
        #expect(!rig.player.watching)
    }

    @Test func aRateChangeWhoseOpenFailsEndsThePlayingIdAndThenHoldsNothing() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(10)
        rig.sink.calls.removeAll()
        rig.sink.canOpen = false

        rig.utterance("u2", 4800, sampleRate: 16_000)
        #expect(rig.sink.calls == ["release", "open 16000"])
        #expect(rig.events == [started("u1"), ended("u1")])
        #expect(rig.player.heldBytes == 0)
        #expect(!rig.player.watching)
        rig.playTo(5000)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    @Test func aStartWithNoEndWhileThePreviousIdPlaysCompletesThePreviousOne() {
        let rig = Rig()
        rig.utterance("u1", 4800, end: false)
        rig.playTo(10)
        rig.utterance("u2", 4800) // u1 gets no end of its own
        rig.playTo(2399)
        #expect(rig.events == [started("u1")])
        rig.playTo(2400)
        #expect(rig.events == [started("u1"), ended("u1")])
        rig.playTo(2401)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2")])
        rig.playTo(4800)
        #expect(rig.events == [started("u1"), ended("u1"), started("u2"), ended("u2")])
    }

    @Test func thePlayerIsAPlayer() {
        let rig = Rig()
        let player: any Player = rig.player
        player.handle(.start(id: "u1", sampleRate: 24_000))
        player.handle(.chunk(id: "u1", pcm: Data(count: 2)))
        player.handle(.end(id: "u1"))
        rig.playTo(1)
        #expect(rig.events == [started("u1"), ended("u1")])
    }

    // MARK: fix round 2 (ruling I45): a sink that calls back into the player during `write`

    /// The re-review's probe: the engine gave up inside `write` and its `onStopped` made the conversation call
    /// `stopAll()` there. The written-frame count must not come back stale, or the next id never ends.
    @Test func aStopAllFromInsideWriteLeavesNoStaleCountAndTheNextIdIsReported() {
        let rig = Rig()
        rig.player.handle(.start(id: "u1", sampleRate: 24_000))
        rig.sink.duringNextWrite = { [unowned rig] in
            rig.sink.canPlay = false // the sink failed for good, as the engine's failPlayback does
            rig.player.stopAll()
        }
        rig.player.handle(.chunk(id: "u1", pcm: Data(count: 960)))
        rig.player.handle(.end(id: "u1"))
        #expect(rig.player.heldBytes == 0)
        #expect(!rig.player.watching)

        rig.utterance("u2", 4800)
        rig.playTo(2400) // everything of u2 has played
        #expect(rig.events == [started("u2"), ended("u2")])
    }

    /// The same from inside the rewrite of `stop(id)`: nothing more is written after the `stopAll`, and the next id is
    /// measured from zero.
    @Test func aStopAllFromInsideTheRewriteOfAStopWritesNothingMoreAndTheNextIdIsReported() {
        let rig = Rig()
        rig.utterance("u1", 960)
        rig.utterance("u2", 960, 960)
        rig.playTo(240)
        #expect(rig.events == [started("u1")])
        rig.sink.duringNextWrite = { [unowned rig] in rig.player.stopAll() }
        rig.player.handle(.stop(id: "u1"))
        #expect(rig.sink.calls.suffix(3) == ["flush", "write 960", "release"]) // u2's second chunk is not written
        #expect(rig.player.heldBytes == 0)
        #expect(rig.events == [started("u1"), ended("u1")])

        rig.utterance("u3", 960)
        rig.playTo(480)
        #expect(rig.events == [started("u1"), ended("u1"), started("u3"), ended("u3")])
    }
}
