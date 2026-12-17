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
        #expect(rules.trouble(.configurationChange(graph: last)) == .giveUp(stopped: .now))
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
        #expect(rules.rebuildFailed(after: .configurationChange(graph: id)) == .giveUp(stopped: .now))
        #expect(!rules.micStarted)
        // Nothing more about it: no second onStopped.
        #expect(rules.trouble(.configurationChange(graph: id)) == .ignore)
        #expect(rules.trouble(.foundStopped) == .ignore)
        #expect(rules.rebuildFailed(after: .configurationChange(graph: id)) == .giveUp(stopped: .notDue))
    }

    @Test func onStoppedIsNeverDueAfterStop() {
        var (rules, id) = micStarted()
        _ = rules.stop(audioWaiting: false)
        #expect(rules.trouble(.configurationChange(graph: id)) == .rebuild(withMic: true)) // not yet torn down
        #expect(rules.rebuildFailed(after: .configurationChange(graph: id)) == .giveUp(stopped: .notDue))
    }

    @Test func aSpeakerOnlyEngineThatCannotBeRebuiltGivesUpWithoutOnStopped() {
        var rules = AudioEngineRules()
        let id = rules.built(withMic: false)
        #expect(rules.trouble(.configurationChange(graph: id)) == .rebuild(withMic: false))
        #expect(rules.rebuildFailed(after: .configurationChange(graph: id)) == .giveUp(stopped: .notDue))
    }

    // MARK: - Rebuilds without audio, and giving up

    @Test func theFourthRebuildWithoutAudioGivesUp() {
        var (rules, _) = micStarted()
        for n in 1...AudioEngineRules.maxRebuildsWithoutAudio {
            #expect(rules.trouble(.configurationChange(graph: rules.graph!.id)) == .rebuild(withMic: true))
            #expect(rules.rebuildsWithoutAudio == n)
            _ = rules.built(withMic: true)
        }
        #expect(rules.trouble(.configurationChange(graph: rules.graph!.id)) == .giveUp(stopped: .now))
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

    // MARK: - Fix round 2: no onStopped from inside a call the engine serves (ruling I45)

    /// The engine found stopped inside `write`, and the rebuild failed: nothing is reported during the call, one
    /// `onStopped` on the next turn.
    @Test func foundStoppedInWriteReportsTheStoppedMicrophoneOnTheNextTurnOnly() {
        var (rules, _) = micStarted()
        #expect(rules.trouble(.foundStopped) == .rebuild(withMic: true))
        rules.removed()
        #expect(rules.rebuildFailed(after: .foundStopped) == .giveUp(stopped: .nextTurn))
        #expect(!rules.micStarted) // no frame from here on
        #expect(rules.turnAfterFailure() == true)
        #expect(rules.turnAfterFailure() == false) // once
    }

    /// Found stopped beyond the limit gives up without a rebuild; the report still waits for the next turn.
    @Test func foundStoppedInOpenBeyondTheLimitAlsoReportsOnTheNextTurn() {
        var (rules, _) = micStarted()
        for _ in 0..<AudioEngineRules.maxRebuildsWithoutAudio {
            #expect(rules.trouble(.foundStopped) == .rebuild(withMic: true))
            _ = rules.built(withMic: true)
        }
        #expect(rules.trouble(.foundStopped) == .giveUp(stopped: .nextTurn))
        #expect(rules.turnAfterFailure() == true)
    }

    @Test func aStartBeforeTheNextTurnDropsTheWaitingReport() {
        var (rules, _) = micStarted()
        _ = rules.trouble(.foundStopped)
        rules.removed()
        #expect(rules.rebuildFailed(after: .foundStopped) == .giveUp(stopped: .nextTurn))
        #expect(rules.start(engineRunning: false) == .build) // the microphone runs again
        _ = rules.built(withMic: true)
        rules.micRunning()
        #expect(rules.turnAfterFailure() == false)
        #expect(rules.micStarted)
    }

    @Test func twoFailuresInOneTurnGiveOneReport() {
        var (rules, _) = micStarted()
        _ = rules.trouble(.foundStopped)
        rules.removed()
        #expect(rules.rebuildFailed(after: .foundStopped) == .giveUp(stopped: .nextTurn))
        // A speaker-only engine for new audio in the same turn, found stopped and not rebuilt.
        _ = rules.built(withMic: false)
        _ = rules.trouble(.foundStopped)
        rules.removed()
        #expect(rules.rebuildFailed(after: .foundStopped) == .giveUp(stopped: .notDue))
        #expect(rules.turnAfterFailure() == true)
        #expect(rules.turnAfterFailure() == false)
    }

    @Test func aConfigurationChangeOnItsOwnTurnReportsAtOnce() {
        var (rules, id) = micStarted()
        _ = rules.trouble(.configurationChange(graph: id))
        rules.removed()
        #expect(rules.rebuildFailed(after: .configurationChange(graph: id)) == .giveUp(stopped: .now))
        #expect(rules.turnAfterFailure() == false)
    }

    @Test func aSpeakerOnlyEngineFoundStoppedReportsNothing() {
        var rules = AudioEngineRules()
        _ = rules.built(withMic: false)
        _ = rules.trouble(.foundStopped)
        rules.removed()
        #expect(rules.rebuildFailed(after: .foundStopped) == .giveUp(stopped: .notDue))
        #expect(rules.turnAfterFailure() == false)
    }

    // MARK: - Fix round 2: the rebuild count of an engine built for a new purpose

    @Test func aSpeakerOnlyEngineBuiltForNewAudioStartsTheCountAgain() {
        var rules = AudioEngineRules()
        _ = rules.built(withMic: false)
        for _ in 0..<AudioEngineRules.maxRebuildsWithoutAudio {
            #expect(rules.trouble(.foundStopped) == .rebuild(withMic: false))
            _ = rules.built(withMic: false) // the rebuild: the count goes on
        }
        #expect(rules.rebuildsWithoutAudio == AudioEngineRules.maxRebuildsWithoutAudio)
        rules.removed() // released after the replay
        _ = rules.built(withMic: false) // new audio: a fresh engine
        #expect(rules.rebuildsWithoutAudio == 0)
        #expect(rules.trouble(.configurationChange(graph: rules.graph!.id)) == .rebuild(withMic: false))
    }

    @Test func aRebuildAskedForByStartKeepsTheCount() {
        var (rules, _) = micStarted()
        #expect(rules.start(engineRunning: false) == .rebuild)
        _ = rules.built(withMic: true)
        #expect(rules.rebuildsWithoutAudio == 1)
    }
}
