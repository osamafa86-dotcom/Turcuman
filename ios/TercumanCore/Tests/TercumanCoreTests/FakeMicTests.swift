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
        #expect(events == [], "stopAll reports nothing by itself")
        let asProtocol: any Player = player
        player.report(.started("u1"))
        player.report(.ended("u1"))
        #expect(events == [.started("u1"), .ended("u1")])
        #expect(asProtocol.onEvent != nil)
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
