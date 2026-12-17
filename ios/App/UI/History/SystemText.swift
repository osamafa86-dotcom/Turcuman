// What `saved.copy` and the share button do with the text in the app (the tests pass their own closures).
import UIKit

/// The system's pasteboard and share sheet, for `SavedConversationScreen`'s `copy` and `share`.
@MainActor enum SystemText {
    /// Puts `text` on the general pasteboard.
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }

    /// Offers `text` to the system's share sheet, presented over the topmost screen of the active window.
    static func share(_ text: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let sheet = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        // On a phone the sheet rises from the bottom; the anchor matters only where it is a popover.
        sheet.popoverPresentationController?.sourceView = top.view
        top.present(sheet, animated: true)
    }
}
