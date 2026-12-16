import Foundation
import Testing
import TercumanCore

@MainActor @Suite struct FakeMicTests {
    @Test func framesReachTheCallerOnlyWhileStarted() {
        let mic = FakeMic()
        var frames: [Data] = []
        #expect(!mic.emit(Data([1])))
        #expect(mic.start { frames.append($0) })
        #expect(mic.emit(Data([2])))
        mic.stop()
        #expect(!mic.emit(Data([3])))
        #expect(frames == [Data([2])])
        #expect(mic.starts == 1 && mic.stops == 1)
    }

    @Test func aMicThatIsNotAvailableRefusesToStart() {
        let mic = FakeMic()
        mic.available = false
        #expect(!mic.start { _ in })
        #expect(!mic.running)
    }

    @Test func onStoppedIsCalledOnlyWhenAStartedMicStopsByItself() {
        let mic = FakeMic()
        var stopped = 0
        mic.onStopped = { stopped += 1 }
        mic.stopByItself() // not started: nothing
        #expect(mic.start { _ in })
        mic.stop() // asked to stop: not "by itself"
        #expect(stopped == 0)
        #expect(mic.start { _ in })
        mic.stopByItself()
        #expect(stopped == 1)
        #expect(!mic.running)
        let asProtocol: any Mic = mic
        #expect(asProtocol.onStopped != nil)
    }
}
