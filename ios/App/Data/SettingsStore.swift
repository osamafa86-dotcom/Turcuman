// The user's choices and the install id, kept in `UserDefaults` (spec section 5).
import Foundation
import Observation
import TercumanCore

/// `Settings` in `UserDefaults`, one key per field, as the Android client's `DataStoreSettingsStore`: a missing value,
/// or one that does not decode (a wrong type, an unknown name, Arabic as the guest language), reads as the default
/// of that field, never as a crash. It also keeps the install id (`X-Install-Id`).
@MainActor @Observable final class SettingsStore: SettingsSource {
    /// The settings; observable, and current once `update` returns.
    private(set) var current: Settings
    /// The conversation controller's listener (`SettingsSource`): called after every update that changed `current`.
    @ObservationIgnored var onChange: (@MainActor (Settings) -> Void)?
    /// This install's id: a version 4 UUID in lower case, created once and kept.
    let installId: String

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        current = Self.read(defaults)
        if let id = defaults.string(forKey: Key.installId), Self.isInstallId(id) {
            installId = id
        } else {
            let id = UUID().uuidString.lowercased()
            defaults.set(id, forKey: Key.installId)
            installId = id
        }
    }

    func update(_ change: (inout Settings) -> Void) {
        var next = current
        change(&next)
        guard next != current else { return }
        current = next
        Self.write(next, to: defaults)
        onChange?(next)
    }

    private enum Key {
        static let speak = "settings.speak"
        static let voice = "settings.voice"
        static let rate = "settings.rate"
        static let mode = "settings.mode"
        static let guest = "settings.guest"
        static let layoutHandheld = "settings.layoutHandheld"
        static let saveHistory = "settings.saveHistory"
        static let onboarded = "settings.onboarded"
        static let installId = "installId"
    }

    private static func read(_ d: UserDefaults) -> Settings {
        let base = Settings()
        func bool(_ key: String) -> Bool? {
            guard let number = d.object(forKey: key) as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                return nil
            }
            return number.boolValue
        }
        func name(_ key: String) -> String? { d.object(forKey: key) as? String }
        // A kept rate is snapped to one the engine takes: any other would end every session (4400).
        let rate = (d.object(forKey: Key.rate) as? NSNumber).flatMap { n -> Double? in
            CFGetTypeID(n) == CFBooleanGetTypeID() ? nil : Settings.snappedRate(n.doubleValue)
        }
        return Settings(
            speak: bool(Key.speak) ?? base.speak,
            voice: name(Key.voice).flatMap(Voice.init(rawValue:)) ?? base.voice,
            rate: rate ?? base.rate,
            mode: name(Key.mode).flatMap(ListenMode.init(rawValue:)) ?? base.mode,
            guest: name(Key.guest).flatMap(Lang.init(rawValue:)).flatMap { $0 == .ar ? nil : $0 } ?? base.guest,
            layoutHandheld: bool(Key.layoutHandheld) ?? base.layoutHandheld,
            saveHistory: bool(Key.saveHistory) ?? base.saveHistory,
            onboarded: bool(Key.onboarded) ?? base.onboarded
        )
    }

    private static func write(_ s: Settings, to d: UserDefaults) {
        d.set(s.speak, forKey: Key.speak)
        d.set(s.voice.rawValue, forKey: Key.voice)
        d.set(s.rate, forKey: Key.rate)
        d.set(s.mode.rawValue, forKey: Key.mode)
        d.set(s.guest.rawValue, forKey: Key.guest)
        d.set(s.layoutHandheld, forKey: Key.layoutHandheld)
        d.set(s.saveHistory, forKey: Key.saveHistory)
        d.set(s.onboarded, forKey: Key.onboarded)
    }

    /// A version 4 UUID in lower case.
    static func isInstallId(_ id: String) -> Bool {
        guard id == id.lowercased(), let uuid = UUID(uuidString: id) else { return false }
        let bytes = uuid.uuid
        return bytes.6 >> 4 == 4 && bytes.8 >> 6 == 0b10
    }
}
