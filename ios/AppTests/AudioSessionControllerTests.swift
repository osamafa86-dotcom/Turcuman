import AVFAudio
import Foundation
import Testing
@testable import Tercuman
import TercumanCore

/// `AudioSessionController` with a fake session: crafted notifications are posted on a centre of the test's own, so
/// the real audio session is never touched.
@MainActor
struct AudioSessionControllerTests {
    let center = NotificationCenter()
    let session = FakeAudioSession()
    let controller: AudioSessionController
    var reported: [AudioInterruption] { box.events }
    private let box = Reported()

    init() {
        controller = AudioSessionController(session: session, notifications: center)
        controller.onInterruption = { [box] event in box.events.append(event) }
    }

    @Test func acquireSetsUpAVoiceChatOnTheLoudspeakerWithBluetoothAndActivates() {
        #expect(controller.acquire())
        #expect(session.calls == ["category playAndRecord voiceChat speaker+bluetooth", "activate"])
    }

    @Test func acquireMovesTheOutputFromTheEarpieceToTheLoudspeakerOnlyWhenOnTheEarpiece() {
        session.onReceiver = true
        #expect(controller.acquire())
        #expect(session.calls.last == "override speaker")
        session.calls = []
        session.onReceiver = false
        #expect(controller.acquire())
        #expect(!session.calls.contains("override speaker"))
    }

    @Test func aRefusedActivationAnswersFalseAndReportsNothingAfterIt() {
        session.activationFails = true
        #expect(!controller.acquire())
        post(interruption: .began)
        #expect(reported.isEmpty)
        controller.release()
        #expect(!session.calls.contains("deactivate"))
    }

    @Test func anInterruptionBeganAndEndedReachOnInterruption() {
        #expect(controller.acquire())
        post(interruption: .began)
        #expect(reported == [.began])
        post(interruption: .ended)
        #expect(reported == [.began, .ended])
        #expect(!session.calls.contains("deactivate")) // a passing interruption keeps the session
    }

    @Test func nothingIsReportedWhileNotAcquired() {
        post(interruption: .began)
        post(routeChange: .oldDeviceUnavailable)
        center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        #expect(controller.acquire())
        controller.release()
        post(interruption: .began)
        #expect(reported.isEmpty)
    }

    @Test(arguments: [
        PermanentCause.oldDevice, .newDevice, .mediaServicesReset,
    ])
    func aPermanentCauseReportsOneBeganAndDeactivatesTheSession(cause: PermanentCause) {
        #expect(controller.acquire())
        session.calls = []
        post(cause)
        #expect(reported == [.began])
        #expect(session.calls == ["deactivate"])
        // The system's second notification for the same cause, and the end of nothing.
        post(cause)
        post(interruption: .ended)
        #expect(reported == [.began])
        // Released by itself: the model's release does nothing more.
        controller.release()
        #expect(session.calls == ["deactivate"])
    }

    /// The model stops the microphone and the player inside its `began` callback; the session is deactivated only
    /// after that callback has returned.
    @Test(arguments: [PermanentCause.oldDevice, .newDevice, .mediaServicesReset])
    func aPermanentCauseIsReportedBeforeTheSessionIsDeactivated(cause: PermanentCause) {
        let session = session
        controller.onInterruption = { event in session.calls.append("reported \(event)") }
        #expect(controller.acquire())
        session.calls = []
        post(cause)
        #expect(session.calls == ["reported began", "deactivate"])
    }

    @Test func acquireAfterAPermanentCauseActivatesAgainAndReportsAgain() {
        #expect(controller.acquire())
        post(routeChange: .newDeviceAvailable)
        session.calls = []
        #expect(controller.acquire())
        #expect(session.calls == ["category playAndRecord voiceChat speaker+bluetooth", "activate"])
        post(interruption: .began)
        #expect(reported == [.began, .began])
    }

    @Test func releaseDeactivatesOnlyWhenAcquired() {
        controller.release()
        #expect(session.calls.isEmpty)
        #expect(controller.acquire())
        controller.release()
        #expect(session.calls.last == "deactivate")
        controller.release()
        #expect(session.calls.filter { $0 == "deactivate" }.count == 1)
    }

    @Test(arguments: [
        AVAudioSession.RouteChangeReason.categoryChange, .override, .wakeFromSleep, .noSuitableRouteForCategory,
        .routeConfigurationChange, .unknown,
    ])
    func aRouteChangeForAnyOtherReasonIsIgnored(reason: AVAudioSession.RouteChangeReason) {
        #expect(controller.acquire())
        session.calls = []
        post(routeChange: reason)
        #expect(reported.isEmpty)
        #expect(session.calls.isEmpty)
    }

    @Test func notificationsWithoutAUsableValueAreIgnored() {
        #expect(controller.acquire())
        session.calls = []
        center.post(name: AVAudioSession.interruptionNotification, object: nil, userInfo: nil)
        center.post(
            name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: UInt(99)]
        )
        // A reason this code does not know (one the SDK may add) is the rules' `.unknown`: ignored, no trap.
        center.post(
            name: AVAudioSession.routeChangeNotification, object: nil,
            userInfo: [AVAudioSessionRouteChangeReasonKey: UInt(999)]
        )
        center.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: nil)
        #expect(reported.isEmpty)
        #expect(session.calls.isEmpty)
    }

    @Test func everyReasonMapsToTheRulesReasonCaseForCase() {
        let pairs: [(AVAudioSession.RouteChangeReason, RouteChangeReason)] = [
            (.unknown, .unknown), (.newDeviceAvailable, .newDeviceAvailable),
            (.oldDeviceUnavailable, .oldDeviceUnavailable), (.categoryChange, .categoryChange),
            (.override, .override), (.wakeFromSleep, .wakeFromSleep),
            (.noSuitableRouteForCategory, .noSuitableRouteForCategory),
            (.routeConfigurationChange, .routeConfigurationChange),
        ]
        for (system, rules) in pairs { #expect(AudioSessionController.reason(system) == rules) }
        #expect(AudioSessionController.reason(AVAudioSession.RouteChangeReason(rawValue: 999)) == .unknown)
        #expect(AudioSessionController.reason(nil) == .unknown)
    }

    /// The system posts its audio-session notifications on its own threads: they reach `onInterruption` on the main
    /// actor.
    @Test func aNotificationPostedOnAnotherThreadIsReportedOnTheMainActor() async throws {
        #expect(controller.acquire())
        let center = center
        await Task.detached {
            center.post(
                name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
            )
        }.value
        for _ in 0..<100 where reported.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(reported == [.began])
    }

    // MARK: - Helpers

    enum PermanentCause: CaseIterable, Sendable {
        case oldDevice, newDevice, mediaServicesReset
    }

    private func post(_ cause: PermanentCause) {
        switch cause {
        case .oldDevice: post(routeChange: .oldDeviceUnavailable)
        case .newDevice: post(routeChange: .newDeviceAvailable)
        case .mediaServicesReset: center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        }
    }

    private func post(interruption type: AVAudioSession.InterruptionType) {
        center.post(
            name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue]
        )
    }

    private func post(routeChange reason: AVAudioSession.RouteChangeReason) {
        center.post(
            name: AVAudioSession.routeChangeNotification, object: nil,
            userInfo: [AVAudioSessionRouteChangeReasonKey: reason.rawValue]
        )
    }
}

@MainActor private final class Reported {
    var events: [AudioInterruption] = []
}

/// Records the calls as text; activation fails when the test says so.
@MainActor final class FakeAudioSession: AudioSessionCalls {
    var calls: [String] = []
    var activationFails = false
    var onReceiver = false

    struct Refused: Error {}

    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        var names: [String] = []
        if options.contains(.defaultToSpeaker) { names.append("speaker") }
        if options.contains(.allowBluetoothHFP) { names.append("bluetooth") }
        let known: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
        if !options.subtracting(known).isEmpty { names.append("other") }
        let category = category == .playAndRecord ? "playAndRecord" : category.rawValue
        let mode = mode == .voiceChat ? "voiceChat" : mode.rawValue
        calls.append("category \(category) \(mode) \(names.joined(separator: "+"))")
    }

    func activate() throws {
        calls.append("activate")
        if activationFails { throw Refused() }
    }

    func deactivate() {
        calls.append("deactivate")
    }

    var outputIsReceiver: Bool { onReceiver }

    func overrideOutputToSpeaker() throws {
        calls.append("override speaker")
    }
}
