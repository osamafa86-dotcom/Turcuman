import Foundation
import Testing
import TercumanCore

/// The shared fakes keep their protocols' contracts, clause by clause, so Task 9's tests see what the real
/// implementations do.
@MainActor @Suite struct FakeMicTests {
    @Test func framesReachTheCallerOnlyWhileStarted() {
        let mic = FakeMic()
        var frames: [Data] = []
        #expect(!mic.emit(Data([1])))
        #expect(mic.start { frames.append($0) })
        #expect(mic.emit(Data([2])))
        #expect(frames == [Data([2])])
    }

    @Test func noFrameArrivesAfterStopUntilTheNextStart() {
        let mic = FakeMic()
        var frames: [Data] = []
        #expect(mic.start { frames.append($0) })
        mic.stop()
        #expect(!mic.emit(Data([1])), "a frame still in flight after stop is dropped")
        #expect(mic.start { frames.append($0) })
        #expect(mic.emit(Data([2])))
        #expect(frames == [Data([2])])
    }

    @Test func noFrameArrivesAfterOnStoppedUntilTheNextStart() {
        let mic = FakeMic()
        var frames: [Data] = []
        var stopped = 0
        mic.onStopped = { stopped += 1 }
        #expect(mic.start { frames.append($0) })
        mic.stopByItself()
        #expect(stopped == 1)
        #expect(!mic.emit(Data([1])))
        #expect(frames == [])
    }

    @Test func onStoppedIsCalledOnlyWhenAStartedMicStopsByItself() {
        let mic = FakeMic()
        var stopped = 0
        mic.onStopped = { stopped += 1 }
        mic.stopByItself() // not started: nothing
        #expect(mic.start { _ in })
        mic.stop() // asked to stop: not "by itself"
        #expect(stopped == 0)
        let asProtocol: any Mic = mic
        #expect(asProtocol.onStopped != nil)
    }

    @Test func startWhileRunningReplacesTheHandlerAndAnswersTrueWithoutASecondEngine() {
        let mic = FakeMic()
        var first: [Data] = []
        var second: [Data] = []
        #expect(mic.start { first.append($0) })
        mic.available = false // a second engine could not be had, and none is asked for
        #expect(mic.start { second.append($0) })
        mic.emit(Data([1]))
        #expect(first == [])
        #expect(second == [Data([1])])
        #expect(mic.startCalls == 2)
        #expect(mic.engineStarts == 1)
    }

    @Test func stopWhenNotStartedDoesNothing() {
        let mic = FakeMic()
        mic.stop()
        #expect(mic.stops == 0)
        #expect(mic.start { _ in })
        mic.stop()
        mic.stop()
        #expect(mic.stops == 1)
    }

    @Test func aMicThatIsNotAvailableRefusesToStart() {
        let mic = FakeMic()
        mic.available = false
        #expect(!mic.start { _ in })
        #expect(!mic.running)
        #expect(mic.engineStarts == 0)
    }
}

@MainActor @Suite struct FakePlayerTests {
    @Test func recordsWhatItIsGivenAndReportsOnlyWhatTheTestSays() {
        let player = FakePlayer()
        var events: [PlaybackEvent] = []
        player.onEvent = { events.append($0) }
        player.handle(.start(id: "u1", sampleRate: 24_000))
        player.handle(.chunk(id: "u1", pcm: Data([1, 2])))
        player.stopAll()
        #expect(player.handled == [.start(id: "u1", sampleRate: 24_000), .chunk(id: "u1", pcm: Data([1, 2]))])
        #expect(player.stopAlls == 1)
        #expect(events == [], "nothing had started: stopAll reports nothing")
        let asProtocol: any Player = player
        player.report(.started("u1"))
        player.report(.ended("u1"))
        #expect(events == [.started("u1"), .ended("u1")])
        player.stopAll()
        #expect(events == [.started("u1"), .ended("u1")], "u1 had ended: stopAll reports nothing")
        #expect(asProtocol.onEvent != nil)
    }

    @Test func stopAllReportsEndedForTheIdThatHadStartedAndNotEndedOnce() {
        let player = FakePlayer()
        var events: [PlaybackEvent] = []
        player.onEvent = { events.append($0) }
        player.report(.started("u1"))
        player.report(.ended("u1"))
        player.report(.started("u2"))
        player.stopAll()
        #expect(events == [.started("u1"), .ended("u1"), .started("u2"), .ended("u2")], "as the real player does")
        player.stopAll()
        #expect(events.count == 4, "once")
        player.report(.started("r1"))
        player.report(.ended("r1"))
        player.stopAll()
        #expect(events.suffix(2) == [.started("r1"), .ended("r1")])
        #expect(player.stopAlls == 3)
    }
}

@MainActor @Suite struct FakeRouteTests {
    @Test func acquireAnswersWhatTheTestSetsAndReleaseWhenNotAcquiredDoesNothing() {
        let route = FakeRoute()
        route.release()
        #expect(route.releases == 0)
        route.acquireAnswer = false
        #expect(!route.acquire())
        #expect(!route.acquired)
        route.acquireAnswer = true
        #expect(route.acquire())
        #expect(route.acquires == 2)
        route.release()
        route.release()
        #expect(route.releases == 1)
    }

    @Test func interruptionsReachTheCallerOnlyWhileAcquiredAndAPermanentOneLetsGo() {
        let route = FakeRoute()
        var seen: [AudioInterruption] = []
        route.onInterruption = { seen.append($0) }
        #expect(!route.interrupt(.began))
        #expect(route.acquire())
        #expect(route.interrupt(.began))
        #expect(route.acquired, "a passing interruption keeps the route")
        #expect(route.interrupt(.ended))
        #expect(route.interrupt(.began, permanent: true))
        #expect(!route.acquired)
        #expect(!route.interrupt(.ended))
        route.release()
        #expect(route.releases == 0, "release after a permanent loss touches nothing")
        #expect(seen == [.began, .ended, .began])
        let asProtocol: any AudioRoute = route
        #expect(asProtocol.onInterruption != nil)
    }
}

@MainActor @Suite struct CallLogTests {
    @Test func theFakesLogEveryCallInOrderEvenOnesThatChangeNothing() {
        let log = CallLog()
        let mic = FakeMic(), player = FakePlayer(), route = FakeRoute()
        mic.log = log
        player.log = log
        route.log = log
        route.release()
        route.acquireAnswer = false
        _ = route.acquire()
        route.acquireAnswer = true
        _ = route.acquire()
        mic.stop()
        _ = mic.start { _ in }
        player.stopAll()
        mic.stop()
        route.release()
        #expect(log.entries == [
            "route.release", "route.acquire", "route.acquire", "mic.stop", "mic.start", "player.stopAll", "mic.stop",
            "route.release",
        ])
        #expect(route.releases == 1)
        #expect(mic.stops == 1)
    }
}

@MainActor @Suite struct FakePlayerStopTests {
    @Test func handleStopReportsEndedForTheIdThatHadStartedAndNotEndedAsTheRealPlayerDoes() {
        let player = FakePlayer()
        var events: [PlaybackEvent] = []
        player.onEvent = { events.append($0) }
        player.handle(.stop(id: nil))
        #expect(events == [], "nothing had started")
        player.report(.started("u1"))
        player.handle(.stop(id: "u2"))
        #expect(events == [.started("u1")], "a stop of another id leaves u1 playing")
        player.handle(.stop(id: "u1"))
        #expect(events == [.started("u1"), .ended("u1")])
        player.report(.started("u2"))
        player.handle(.stop(id: nil))
        player.handle(.stop(id: nil))
        player.stopAll()
        #expect(events == [.started("u1"), .ended("u1"), .started("u2"), .ended("u2")], "once")
        #expect(player.handled.count == 5, "every event is still recorded")
    }
}
