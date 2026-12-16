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
        speak: Bool = true, voice: Voice = .calm, rate: Double = 1.0, mode: ListenMode = .auto, guest: Lang = .tr,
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
