import SwiftUI
import TercumanCore

@main
@MainActor
struct TercumanApp: App {
    /// The app's object graph and its navigation, built once at launch; nil when the app is the host of the unit tests
    /// (`AppLaunch`), and in debug builds when the UI tests start it with a launch argument of theirs.
    private let container: AppContainer?
    private let navigation: NavigationModel?
    #if DEBUG
    /// Debug builds only: the strings of the UI tests' conversation screen, when `UITestLaunch.argument` was given.
    private let uiTestStrings: Strings?
    /// Debug builds only: the navigation of the UI tests, when `UITestNavigationLaunch.argument` was given.
    private let uiTestNavigation: UITestNavigationScreen?
    #endif

    init() {
        #if DEBUG
        if UITestLaunch.isRequested() {
            // No container: no socket, no microphone, no audio session.
            container = nil
            navigation = nil
            uiTestStrings = try? AppContainer.bundledStrings()
            uiTestNavigation = nil
            return
        }
        uiTestStrings = nil
        if UITestNavigationLaunch.isRequested(), let strings = try? AppContainer.bundledStrings() {
            // No container either: the navigation over a fake permission and settings in memory.
            container = nil
            navigation = nil
            uiTestNavigation = UITestNavigationScreen(navigation: UITestNavigationLaunch.navigation(), strings: strings)
            return
        }
        uiTestNavigation = nil
        #endif
        let container = AppLaunch.start()
        self.container = container
        navigation = container.map { NavigationModel.live($0) }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let uiTestStrings {
                UITestConversationScreen(strings: uiTestStrings)
            } else if let uiTestNavigation {
                uiTestNavigation
            } else {
                app
            }
            #else
            app
            #endif
        }
    }

    /// The app's screens; nothing when the app hosts the unit tests.
    @ViewBuilder private var app: some View {
        if let container, let navigation {
            AppNavigation(navigation: navigation, strings: container.strings) { router in
                ConversationRoute(
                    model: container.conversation, strings: container.strings,
                    openHistory: { router.openHistory() }, openSettings: { router.openSettings() },
                    // The language sheets come with Task 11.
                    openMyLanguage: {}, openGuestLanguage: {},
                    beforeTask11: true
                )
            }
        }
    }
}
