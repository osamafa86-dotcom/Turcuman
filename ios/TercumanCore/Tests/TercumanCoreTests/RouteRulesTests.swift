import Foundation
import Testing
import TercumanCore

private let nothing = RouteOutcome()
private let began = RouteOutcome(interruption: .began)
private let ended = RouteOutcome(interruption: .ended)
/// A permanent cause while running: report one `began`, then let go.
private let lost = RouteOutcome(letGo: true, interruption: .began)
private let letGo = RouteOutcome(letGo: true)

private let permanentCauses: [RouteInput] = [
    .routeChanged(.oldDeviceUnavailable), // a headset went
    .routeChanged(.newDeviceAvailable), // a headset came
    .mediaServicesReset,
]

private let ignoredReasons: [RouteChangeReason] = [
    .unknown, .categoryChange, .override, .wakeFromSleep, .noSuitableRouteForCategory, .routeConfigurationChange,
]

/// Rules that have been told the route was acquired.
private func acquired() -> RouteRules {
    var rules = RouteRules()
    #expect(rules.handle(.acquired) == nothing)
    return rules
}

@Suite struct RouteRulesTests {
    @Test func newRulesHaveNotAcquiredAndEveryInputButAcquiredGivesNothing() {
        var rules = RouteRules()
        #expect(!rules.isAcquired)
        let inputs: [RouteInput] = [.interruptionBegan, .interruptionEnded, .released]
            + permanentCauses + ignoredReasons.map { .routeChanged($0) }
        for input in inputs {
            #expect(rules.handle(input) == nothing, "\(input)")
        }
        #expect(!rules.isAcquired)
    }

    @Test func acquiredMeansAcquired() {
        let rules = acquired()
        #expect(rules.isAcquired)
    }

    // MARK: passing interruptions (a call, Siri)

    @Test func anInterruptionThatBeginsGivesOneBeganAndTheRouteStaysAcquired() {
        var rules = acquired()
        #expect(rules.handle(.interruptionBegan) == began)
        #expect(rules.isAcquired)
        #expect(rules.handle(.interruptionBegan) == nothing, "one cause, one began")
        #expect(rules.isAcquired)
    }

    @Test func anInterruptionThatEndsGivesOneEnded() {
        var rules = acquired()
        #expect(rules.handle(.interruptionBegan) == began)
        #expect(rules.handle(.interruptionEnded) == ended)
        #expect(rules.isAcquired)
        #expect(rules.handle(.interruptionEnded) == nothing)
    }

    @Test func anEndedWithNoBeganBeforeItGivesNothing() {
        var rules = acquired()
        #expect(rules.handle(.interruptionEnded) == nothing)
        #expect(rules.isAcquired)
    }

    @Test func acquiringAgainDuringAnInterruptionStartsAfreshAndTheNextBeganIsANewOne() {
        // As Android: the user resumes by hand during a passing interruption.
        var rules = acquired()
        #expect(rules.handle(.interruptionBegan) == began)
        #expect(rules.handle(.interruptionEnded) == ended)
        #expect(rules.handle(.interruptionBegan) == began)
        #expect(rules.handle(.acquired) == nothing)
        #expect(rules.handle(.interruptionEnded) == nothing, "the old interruption's end is not an end of anything now")
        #expect(rules.handle(.interruptionBegan) == began)
    }

    // MARK: permanent causes

    @Test(arguments: permanentCauses)
    func aPermanentCauseGivesOneBeganLetsGoAndNoEndedFollows(cause: RouteInput) {
        var rules = acquired()
        #expect(rules.handle(cause) == lost)
        #expect(!rules.isAcquired)
        #expect(rules.handle(.interruptionEnded) == nothing)
        #expect(rules.handle(cause) == nothing)
        #expect(rules.handle(.released) == nothing, "release after letting go touches nothing")
    }

    @Test(arguments: permanentCauses, permanentCauses)
    func twoInputsForOneCauseGiveOneBegan(first: RouteInput, second: RouteInput) {
        // The system may post more than one notification for one cause, in any order.
        var rules = acquired()
        #expect(rules.handle(first) == lost)
        #expect(rules.handle(second) == nothing)
    }

    @Test(arguments: permanentCauses)
    func aPermanentCauseDuringAPassingInterruptionLetsGoWithoutASecondBeganAndNoEndedFollows(cause: RouteInput) {
        var rules = acquired()
        #expect(rules.handle(.interruptionBegan) == began)
        #expect(rules.handle(cause) == letGo)
        #expect(!rules.isAcquired)
        #expect(rules.handle(.interruptionEnded) == nothing)
    }

    @Test(arguments: permanentCauses)
    func acquiringAfterAPermanentCauseActivatesAgainAndTheNextCauseIsANewOne(cause: RouteInput) {
        var rules = acquired()
        #expect(rules.handle(cause) == lost)
        #expect(rules.handle(.acquired) == nothing)
        #expect(rules.isAcquired)
        #expect(rules.handle(cause) == lost)
    }

    // MARK: what is not an interruption

    @Test(arguments: ignoredReasons)
    func aRouteChangeWithAnotherReasonGivesNothing(reason: RouteChangeReason) {
        var rules = acquired()
        #expect(rules.handle(.routeChanged(reason)) == nothing)
        #expect(rules.isAcquired)
        #expect(rules.handle(.interruptionBegan) == began, "and the next interruption is still reported")
    }

    @Test func noCauseIsReportedWhileNotAcquired() {
        // As Android: a headset connecting when not acquired emits nothing, even after an acquire and a release.
        var rules = acquired()
        #expect(rules.handle(.released) == letGo)
        for cause in permanentCauses + [.interruptionBegan, .interruptionEnded] {
            #expect(rules.handle(cause) == nothing, "\(cause)")
        }
    }

    // MARK: release

    @Test func releaseLetsGoOnceAndReleaseWhenNotAcquiredDoesNothing() {
        var rules = acquired()
        #expect(rules.handle(.released) == letGo)
        #expect(!rules.isAcquired)
        #expect(rules.handle(.released) == nothing)
    }

    @Test func acquiringAgainWhileAcquiredCountsNothingAndOneReleaseLetsGo() {
        var rules = acquired()
        #expect(rules.handle(.acquired) == nothing)
        #expect(rules.handle(.acquired) == nothing)
        #expect(rules.isAcquired)
        #expect(rules.handle(.released) == letGo)
        #expect(!rules.isAcquired)
        #expect(rules.handle(.released) == nothing)
        #expect(rules.handle(.interruptionBegan) == nothing)
    }

    @Test func releaseDuringAPassingInterruptionLetsGoAndItsEndIsNotReported() {
        // The user pauses, or the screen hides, while a call is in progress.
        var rules = acquired()
        #expect(rules.handle(.interruptionBegan) == began)
        #expect(rules.handle(.released) == letGo)
        #expect(rules.handle(.interruptionEnded) == nothing)
    }
}
