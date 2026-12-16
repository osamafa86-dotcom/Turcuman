// The microphone permission of the phone, for the navigation rules of the core (`AppRouter`).
import AVFAudio
import TercumanCore
import UIKit

/// The core's `MicPermission` over `AVAudioApplication`: the record permission as it is now, and the system's question.
@MainActor final class SystemMicPermission: MicPermission {
    var status: MicStatus { MicStatus(AVAudioApplication.shared.recordPermission) }

    /// Shows the system's question (only while the status is `undetermined`; otherwise the system answers at once).
    func request() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}

extension MicStatus {
    /// The core's status for the system's record permission. A value this build does not know reads as `denied`: only
    /// Settings can help then, and the screen offers it.
    init(_ permission: AVAudioApplication.recordPermission) {
        switch permission {
        case .granted: self = .granted
        case .undetermined: self = .undetermined
        case .denied: self = .denied
        @unknown default: self = .denied
        }
    }
}

/// The app's own page in the Settings app, where the microphone can be switched on once the system no longer asks.
enum AppSettingsPage {
    /// `UIApplication.openSettingsURLString`: the page of this app.
    static var url: URL? { URL(string: UIApplication.openSettingsURLString) }

    /// Opens the page with `open` (`UIApplication.open` in the app, a fake in tests).
    @MainActor static func open(with open: @MainActor (URL) -> Void = { UIApplication.shared.open($0) }) {
        guard let url else { return }
        open(url)
    }
}
