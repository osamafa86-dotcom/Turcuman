import Foundation
import Testing
import TercumanCore

/// Rules whose microphone has started on engine `id` (returned).
private func micStarted() -> (AudioEngineRules, UInt64) {
    var rules = AudioEngineRules()
    #expect(rules.start(engineRunning: false) == .build)
    let id = rules.built(withMic: true)
    rules.micRunning()
    return (rules, id)
}

@Suite struct AudioEngineRulesTests {
    // MARK: - Which frames may still be delivered

    @Test func framesFromTheRunningMicrophoneAreDelivered() {
        let (rules, id) = micStarted()
        #expect(rules.mayDeliverFrame(from: id))
    }

    @Test func noFrameIsDeliveredAfterStop() {
        var (rules, id) = micStarted()
        #expect(rules.stop(audioWaiting: false) == .removeEngine)
        rules.removed()
        #expect(!rules.mayDeliverFrame(from: id))
    }

    @Test func noFrameIsDeliveredAfterStopEvenBeforeTheEngineIsTornDown() {
        var (rules, id) = micStarted()
        _ = rules.stop(audioWaiting: false)
        #expect(!rules.mayDeliverFrame(from: id))
    }

    @Test func noFrameFromTheEngineOfAnEarlierStartIsDelivered() {
        var (rules, old) = micStarted()
        _ = rules.stop(audioWaiting: false)
        rules.removed()
        #expect(rules.start(engineRunning: false) == .build)
        let new = rules.built(withMic: true)
        rules.micRunning()
        #expect(new != old)
        #expect(!rules.mayDeliverFrame(from: old))
        #expect(rules.mayDeliverFrame(from: new))
    }

    @Test func noFrameIsDeliveredFromASpeakerOnlyEngineOrBeforeTheMicrophoneRuns() {
        var rules = AudioEngineRules()
        let speaker = rules.built(withMic: false)
        #expect(!rules.mayDeliverFrame(from: speaker))
        #expect(rules.start(engineRunning: false) == .build)
        let mic = rules.built(withMic: true)
        #expect(!rules.mayDeliverFrame(from: mic)) // not yet `micRunning`
        rules.micRunning()
        #expect(rules.mayDeliverFrame(from: mic))
    }

    @Test func noFrameIsDeliveredAfterTheMicrophoneIsGivenUp() {
        var (rules, id) = micStarted()
        for _ in 0..<AudioEngineRules.maxRebuildsWithoutAudio {
            #expect(rules.trouble(.configurationChange(graph: rules.graph!.id)) == .rebuild(withMic: true))
            _ = rules.built(withMic: true)
        }
        let last = rules.graph!.id
        #expect(rules.trouble(.configurationChange(graph: last)) == .giveUp(notifyStopped: true))
        #expect(!rules.mayDeliverFrame(from: last))
        #expect(!rules.mayDeliverFrame(from: id))
    }

    // MARK: - Which playback reports are stale

    @Test func aPlaybackReportCountsOnlyFromTheCurrentRunningEngine() {
        var rules = AudioEngineRules()
        let first = rules.built(withMic: false)
        #expect(rules.mayCountPlayback(from: first, engineRunning: true))
        #expect(!rules.mayCountPlayback(from: first, engineRunning: false)) // a stopped engine reports what it dropped
        #expect(rules.trouble(.configurationChange(graph: first)) == .rebuild(withMic: false))
        let second = rules.built(withMic: false)
        #expect(!rules.mayCountPlayback(from: first, engineRunning: true)) // rebuilt: the old engine's reports are stale
        #expect(rules.mayCountPlayback(from: second, engineRunning: true))
        rules.removed()
        #expect(!rules.mayCountPlayback(from: second, engineRunning: true)) // released
    }

    // MARK: - onStopped

    @Test func aRebuildThatFailsCallsOnStoppedOnceForAStartedMicrophone() {
        var (rules, id) = micStarted()
        #expect(rules.trouble(.configurationChange(graph: id)) == .rebuild(withMic: true))
        rules.removed() // the app tears the old engine down; the new one does not start
        #expect(rules.rebuildFailed() == .giveUp(notifyStopped: true))
        #expect(!rules.micStarted)
        // Nothing more about it: no second onStopped.
        #expect(rules.trouble(.configurationChange(graph: id)) == .ignore)
        #expect(rules.trouble(.foundStopped) == .ignore)
        #expect(rules.rebuildFailed() == .giveUp(notifyStopped: false))
    }

    @Test func onStoppedIsNeverDueAfterStop() {
        var (rules, id) = micStarted()
        _ = rules.stop(audioWaiting: false)
        #expect(rules.trouble(.configurationChange(graph: id)) == .rebuild(withMic: true)) // not yet torn down
        #expect(rules.rebuildFailed() == .giveUp(notifyStopped: false))
    }

    @Test func aSpeakerOnlyEngineThatCannotBeRebuiltGivesUpWithoutOnStopped() {
        var rules = AudioEngineRules()
        let id = rules.built(withMic: false)
        #expect(rules.trouble(.configurationChange(graph: id)) == .rebuild(withMic: false))
        #expect(rules.rebuildFailed() == .giveUp(notifyStopped: false))
    }

    // MARK: - Rebuilds without audio, and giving up

    @Test func theFourthRebuildWithoutAudioGivesUp() {
        var (rules, _) = micStarted()
        for n in 1...AudioEngineRules.maxRebuildsWithoutAudio {
            #expect(rules.trouble(.configurationChange(graph: rules.graph!.id)) == .rebuild(withMic: true))
            #expect(rules.rebuildsWithoutAudio == n)
            _ = rules.built(withMic: true)
        }
        #expect(rules.trouble(.configurationChange(graph: rules.graph!.id)) == .giveUp(notifyStopped: true))
        #expect(rules.graph == nil)
    }

    @Test func audioInBetweenStartsTheCountAgain() {
        var (rules, _) = micStarted()
        for _ in 0..<10 {
            #expect(rules.trouble(.configurationChange(graph: rules.graph!.id)) == .rebuild(withMic: true))
            _ = rules.built(withMic: true)
            rules.audioWentThrough()
        }
        #expect(rules.rebuildsWithoutAudio == 0)
        #expect(rules.micStarted)
    }

    @Test func aNewStartStartsTheCountAgain() {
        var (rules, _) = micStarted()
        for _ in 0..<AudioEngineRules.maxRebuildsWithoutAudio {
            _ = rules.trouble(.foundStopped)
            _ = rules.built(withMic: true)
        }
        _ = rules.stop(audioWaiting: false)
        rules.removed()
        #expect(rules.start(engineRunning: false) == .build)
        #expect(rules.rebuildsWithoutAudio == 0)
    }

    @Test func aConfigurationChangeOfAnEngineLetGoOfIsIgnored() {
        var rules = AudioEngineRules()
        #expect(rules.trouble(.configurationChange(graph: 0)) == .ignore) // no engine
        #expect(rules.trouble(.foundStopped) == .ignore)
        let old = rules.built(withMic: false)
        _ = rules.built(withMic: true)
        #expect(rules.trouble(.configurationChange(graph: old)) == .ignore)
        #expect(rules.rebuildsWithoutAudio == 0)
    }

    // MARK: - Found stopped at an entry point (ruling I42)

    @Test func anEngineFoundStoppedIsRebuiltAsAConfigurationChangeIs() {
        var rules = AudioEngineRules()
        _ = rules.built(withMic: false)
        #expect(rules.trouble(.foundStopped) == .rebuild(withMic: false))
        var (mic, _) = micStarted()
        #expect(mic.trouble(.foundStopped) == .rebuild(withMic: true))
        #expect(mic.rebuildsWithoutAudio == 1)
    }

    @Test func startWhileRunningOnlyReplacesTheHandler() {
        var (rules, id) = micStarted()
        #expect(rules.start(engineRunning: true) == .replaceHandler)
        #expect(rules.graph?.id == id)
    }

    @Test func startFindingTheMicrophonesEngineStoppedRebuildsItAndRefusesWhenThatKeepsHappening() {
        var (rules, _) = micStarted()
        for _ in 0..<AudioEngineRules.maxRebuildsWithoutAudio {
            #expect(rules.start(engineRunning: false) == .rebuild)
            _ = rules.built(withMic: true)
        }
        #expect(rules.start(engineRunning: false) == .refuse)
        #expect(!rules.micStarted)
        #expect(rules.graph == nil)
        #expect(rules.start(engineRunning: false) == .build) // the next start begins afresh
    }

    @Test func aStartWhoseEngineDoesNotStartLeavesTheMicrophoneOff() {
        var rules = AudioEngineRules()
        #expect(rules.start(engineRunning: false) == .build)
        let id = rules.built(withMic: true)
        rules.startFailed()
        #expect(!rules.micStarted)
        #expect(!rules.mayDeliverFrame(from: id))
        #expect(rules.stop(audioWaiting: true) == .nothing)
    }

    // MARK: - Stop with audio waiting (no speaker-only engine for a turn)

    @Test func stopWithoutAudioWaitingRemovesTheEngine() {
        var (rules, _) = micStarted()
        #expect(rules.stop(audioWaiting: false) == .removeEngine)
        #expect(rules.stop(audioWaiting: false) == .nothing) // stopped already
        #expect(rules.turnAfterStop(audioWaiting: true) == false)
    }

    @Test func stopWithAudioWaitingBuildsASpeakerOnlyEngineOneTurnLaterIfAudioIsStillWaiting() {
        var (rules, _) = micStarted()
        #expect(rules.stop(audioWaiting: true) == .removeEngineAndWaitOneTurn)
        rules.removed()
        #expect(rules.turnAfterStop(audioWaiting: true) == true)
        #expect(rules.turnAfterStop(audioWaiting: true) == false) // once
    }

    @Test func stopThenStopAllInTheSameTurnBuildsNothing() {
        var (rules, _) = micStarted()
        #expect(rules.stop(audioWaiting: true) == .removeEngineAndWaitOneTurn)
        rules.removed()
        #expect(rules.turnAfterStop(audioWaiting: false) == false) // stopAll or a flush emptied it
    }

    @Test func theTurnAfterStopBuildsNothingWhenAnEngineWasBuiltOrTheMicrophoneStartedMeanwhile() {
        var (rules, _) = micStarted()
        _ = rules.stop(audioWaiting: true)
        rules.removed()
        _ = rules.built(withMic: false) // a write built one
        #expect(rules.turnAfterStop(audioWaiting: true) == false)

        var (again, _) = micStarted()
        _ = again.stop(audioWaiting: true)
        again.removed()
        #expect(again.start(engineRunning: false) == .build)
        #expect(again.turnAfterStop(audioWaiting: true) == false)
    }
}
