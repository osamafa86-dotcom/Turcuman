// Debug builds only: none of this file is compiled into a release build.
#if DEBUG
import Foundation
import SwiftUI
import TercumanCore

/// The launch argument with which the UI tests (`TercumanUITests`) start the app's real navigation as on a first
/// launch, over a permission that is never granted, settings kept in memory, and no conversation: no container, so no
/// socket, no microphone and no audio session.
enum UITestNavigationLaunch {
    static let argument = "--ui-test-navigation"

    static func isRequested(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains(argument)
    }

    /// The router over `MemorySettings` (not onboarded), `UITestPermission` and `UITestNoConversation`; opening the
    /// app's page in Settings does nothing, so the test stays in the app.
    @MainActor static func navigation() -> NavigationModel {
        NavigationModel(
            router: AppRouter(
                settings: MemorySettings(), permission: UITestPermission(), conversation: UITestNoConversation(),
                openAppSettings: {}
            )
        )
    }
}

/// A permission the system has not asked for; asked, it is refused, after which only Settings could give it.
@MainActor final class UITestPermission: MicPermission {
    private(set) var status: MicStatus = .undetermined

    func request() async -> Bool {
        status = .denied
        return false
    }
}

/// No conversation: never shown, since the permission is never granted.
@MainActor final class UITestNoConversation: ConversationScreen {
    func onVisible() {}
    func onHidden() {}
    func continueSaved(id: Int) {}
}

/// `AppNavigation` over `UITestNavigationLaunch.navigation()`.
struct UITestNavigationScreen: View {
    let navigation: NavigationModel
    let strings: Strings

    var body: some View {
        AppNavigation(navigation: navigation, strings: strings) { _ in
            Color.clear
        }
    }
}
#endif
