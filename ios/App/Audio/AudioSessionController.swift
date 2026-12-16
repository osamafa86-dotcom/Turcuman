// The phone's audio session for a conversation (spec section 5, "Recording"): the `AudioRoute`. It turns the
// system's notifications into the core's `RouteInput`s and carries out what `RouteRules` answers; it decides nothing
// itself.
import AVFAudio
import Foundation
import TercumanCore

/// The audio-session calls the controller makes: `AVAudioSession.sharedInstance()` in the app, a fake in tests.
@MainActor protocol AudioSessionCalls: AnyObject {
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws
    func activate() throws
    /// Lets other apps' audio resume; never fails (a session that cannot be deactivated stays as it is).
    func deactivate()
    /// Whether the session plays through the earpiece now.
    var outputIsReceiver: Bool { get }
    /// Plays through the loudspeaker instead of the earpiece until the route next changes.
    func overrideOutputToSpeaker() throws
}

/// The app's audio session.
@MainActor final class SystemAudioSession: AudioSessionCalls {
    private var session: AVAudioSession { .sharedInstance() }

    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        try session.setCategory(category, mode: mode, options: options)
    }

    func activate() throws {
        try session.setActive(true)
    }

    func deactivate() {
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    var outputIsReceiver: Bool {
        session.currentRoute.outputs.contains { $0.portType == .builtInReceiver }
    }

    func overrideOutputToSpeaker() throws {
        try session.overrideOutputAudioPort(.speaker)
    }
}

/// The `AudioRoute` over the audio session. Observes the interruption, route-change and media-services-reset
/// notifications on the centre it is given; a notification posted on another thread is handled on the main actor,
/// after what is already queued there.
@MainActor final class AudioSessionController: AudioRoute {
    var onInterruption: (@MainActor (AudioInterruption) -> Void)?

    private let session: any AudioSessionCalls
    private var rules = RouteRules()
    private var observers: [any NSObjectProtocol] = []

    init(session: any AudioSessionCalls = SystemAudioSession(), notifications: NotificationCenter = .default) {
        self.session = session
        let names: [Notification.Name] = [
            AVAudioSession.interruptionNotification,
            AVAudioSession.routeChangeNotification,
            AVAudioSession.mediaServicesWereResetNotification,
        ]
        for name in names {
            let observer = notifications.addObserver(forName: name, object: nil, queue: nil) {
                @Sendable [weak self] notification in
                guard let input = Self.input(for: notification) else { return }
                Self.onMain { self?.handle(input) }
            }
            observers.append(observer)
        }
    }

    func acquire() -> Bool {
        do {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.activate()
        } catch {
            return false
        }
        if session.outputIsReceiver { try? session.overrideOutputToSpeaker() }
        handle(.acquired)
        return true
    }

    func release() {
        handle(.released)
    }

    private func handle(_ input: RouteInput) {
        let outcome = rules.handle(input)
        // The report first: the conversation stops the microphone and the player in answer to it, and only then is
        // the session deactivated under them (a session with running audio may refuse to deactivate).
        if let interruption = outcome.interruption { onInterruption?(interruption) }
        if outcome.letGo { session.deactivate() }
    }

    /// The rules' input for a notification, or nil when it is not one the rules take.
    nonisolated static func input(for notification: Notification) -> RouteInput? {
        let info = notification.userInfo
        switch notification.name {
        case AVAudioSession.interruptionNotification:
            guard let raw = info?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
            switch type {
            case .began: return .interruptionBegan
            case .ended: return .interruptionEnded
            @unknown default: return nil
            }
        case AVAudioSession.routeChangeNotification:
            let raw = info?[AVAudioSessionRouteChangeReasonKey] as? UInt
            return .routeChanged(reason(raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))))
        case AVAudioSession.mediaServicesWereResetNotification:
            return .mediaServicesReset
        default:
            return nil
        }
    }

    /// `AVAudioSession.RouteChangeReason`, case for case; a reason this code does not know is `.unknown`.
    nonisolated static func reason(_ reason: AVAudioSession.RouteChangeReason?) -> RouteChangeReason {
        guard let reason else { return .unknown }
        return switch reason {
        case .newDeviceAvailable: .newDeviceAvailable
        case .oldDeviceUnavailable: .oldDeviceUnavailable
        case .categoryChange: .categoryChange
        case .override: .override
        case .wakeFromSleep: .wakeFromSleep
        case .noSuitableRouteForCategory: .noSuitableRouteForCategory
        case .routeConfigurationChange: .routeConfigurationChange
        case .unknown: .unknown
        @unknown default: .unknown
        }
    }

    /// Runs `work` now when on the main thread, else on the main actor after what is queued there.
    private nonisolated static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(work) }
        }
    }
}
