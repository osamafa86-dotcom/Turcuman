// The user's choices (spec section 5) and where they are kept.
import Foundation

/// The user's choices; `mine` is always Arabic, so only the guest language is kept.
public struct Settings: Codable, Equatable, Sendable {
    public var speak: Bool
    public var voice: Voice
    public var rate: Double
    public var mode: ListenMode
    public var guest: Lang
    public var layoutHandheld: Bool
    public var saveHistory: Bool
    public var onboarded: Bool

    public init(
        speak: Bool = true, voice: Voice = .manCalm, rate: Double = 1.0, mode: ListenMode = .auto, guest: Lang = .tr,
        layoutHandheld: Bool = false, saveHistory: Bool = true, onboarded: Bool = false
    ) {
        self.speak = speak
        self.voice = voice
        self.rate = rate
        self.mode = mode
        self.guest = guest
        self.layoutHandheld = layoutHandheld
        self.saveHistory = saveHistory
        self.onboarded = onboarded
    }
}

extension Settings {
    /// The speech rates the engine takes in `hello` (slow, normal, fast); any other rate ends the session (4400).
    public static let rates: [Double] = [0.85, 1.0, 1.15]

    /// The rate of `rates` nearest to `rate`, the one rule for a kept rate (when settings are read, and for the
    /// settings screen's label). A rate exactly halfway between two goes to normal (1); a value that is not a finite
    /// positive number gives the default rate.
    public static func snappedRate(_ rate: Double) -> Double {
        guard rate.isFinite, rate > 0 else { return Settings().rate }
        if rate < 0.925 { return 0.85 }
        if rate > 1.075 { return 1.15 }
        return 1.0
    }
}

/// Where `Settings` are kept: `UserDefaults` in the app, `MemorySettings` in tests.
///
/// `onChange` has one listener, the conversation controller; it is called on the main actor after every `update`
/// that changed `current`, with the new value, and never for an update that changed nothing.
@MainActor public protocol SettingsSource: AnyObject {
    var current: Settings { get }
    var onChange: (@MainActor (Settings) -> Void)? { get set }
    func update(_ change: (inout Settings) -> Void)
}

/// Settings held in memory.
@MainActor public final class MemorySettings: SettingsSource {
    public private(set) var current: Settings
    public var onChange: (@MainActor (Settings) -> Void)?

    public init(_ initial: Settings = Settings()) {
        current = initial
    }

    public func update(_ change: (inout Settings) -> Void) {
        var next = current
        change(&next)
        guard next != current else { return }
        current = next
        onChange?(next)
    }
}
