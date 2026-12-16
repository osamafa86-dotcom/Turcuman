// When the phone's audio pauses the conversation (spec section 5, "Recording"), as the Android client's
// `AudioRouter`: its rules, without the platform calls. The app's audio-session controller turns the system's
// notifications into `RouteInput`s and carries out the `RouteOutcome`s.
import Foundation

/// Why the audio route changed: `AVAudioSession.RouteChangeReason`, case for case.
public enum RouteChangeReason: Equatable, Sendable {
    case unknown
    case newDeviceAvailable
    case oldDeviceUnavailable
    case categoryChange
    case override
    case wakeFromSleep
    case noSuitableRouteForCategory
    case routeConfigurationChange
}

/// What happened to the phone's audio.
public enum RouteInput: Equatable, Sendable {
    /// The controller acquired the route (the session is active for a conversation).
    case acquired
    /// The controller was asked to release the route.
    case released
    /// The system interrupted our audio session (a call, Siri), or ended that interruption.
    case interruptionBegan
    case interruptionEnded
    case routeChanged(RouteChangeReason)
    case mediaServicesReset
}

/// What the controller does about an input: first report `interruption` if there is one, then let go of the session
/// if `letGo` (deactivate it, as `release()` does). The report comes first so that the conversation stops the
/// microphone and the player in answer to it before the session is deactivated under them.
public struct RouteOutcome: Equatable, Sendable {
    public var letGo: Bool
    public var interruption: AudioInterruption?

    public init(letGo: Bool = false, interruption: AudioInterruption? = nil) {
        self.letGo = letGo
        self.interruption = interruption
    }
}

/// The route's rules. Interruptions are reported only while acquired, one `began` per cause.
///
/// - A passing interruption (`interruptionBegan`) reports `began` and keeps the route acquired; its end reports
///   `ended`. An end with no interruption before it reports nothing.
/// - Permanent causes report one `began`, never an `ended`, and let go of the route: a headset that came or went
///   (route change `newDeviceAvailable` or `oldDeviceUnavailable`; the user resumes on the new route), media
///   services reset. After a permanent cause the route is no longer acquired, so a second notification the system
///   posts for the same cause reports nothing. A permanent cause during a passing interruption lets go without a
///   second `began`, and that interruption's end is not reported.
/// - An audio engine configuration change is not an input (ruling I31): the engine restarts itself after one, and
///   reports a microphone it could not restart through `Mic.onStopped`.
/// - Route changes for other reasons (among them the category change and override that our own `acquire` causes)
///   report nothing.
/// - `acquired` starts afresh, also during an interruption: the next interruption is a new one.
/// - `released` lets go when acquired and does nothing otherwise.
public struct RouteRules: Equatable, Sendable {
    private enum State: Equatable, Sendable {
        case released, acquired, interrupted
    }

    private var state: State = .released

    public init() {}

    /// True from `acquired` until `released` or a permanent cause; also during a passing interruption.
    public var isAcquired: Bool { state != .released }

    public mutating func handle(_ input: RouteInput) -> RouteOutcome {
        switch input {
        case .acquired:
            state = .acquired
            return RouteOutcome()
        case .released:
            guard isAcquired else { return RouteOutcome() }
            state = .released
            return RouteOutcome(letGo: true)
        case .interruptionBegan:
            guard state == .acquired else { return RouteOutcome() }
            state = .interrupted
            return RouteOutcome(interruption: .began)
        case .interruptionEnded:
            guard state == .interrupted else { return RouteOutcome() }
            state = .acquired
            return RouteOutcome(interruption: .ended)
        case let .routeChanged(reason):
            switch reason {
            case .newDeviceAvailable, .oldDeviceUnavailable:
                return losePermanently()
            case .unknown, .categoryChange, .override, .wakeFromSleep, .noSuitableRouteForCategory,
                 .routeConfigurationChange:
                return RouteOutcome()
            }
        case .mediaServicesReset:
            return losePermanently()
        }
    }

    private mutating func losePermanently() -> RouteOutcome {
        let before = state
        guard before != .released else { return RouteOutcome() }
        state = .released
        return RouteOutcome(letGo: true, interruption: before == .acquired ? .began : nil)
    }
}
