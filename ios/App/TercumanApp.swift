import SwiftUI
import TercumanCore

@main
@MainActor
struct TercumanApp: App {
    /// The app's object graph, built once at launch; nil when the app is the host of the unit tests (`AppLaunch`), and
    /// in debug builds when the UI tests start it with `UITestLaunch.argument`.
    private let container: AppContainer?
    #if DEBUG
    /// Debug builds only: the strings of the UI tests' conversation screen, when `UITestLaunch.argument` was given.
    private let uiTestStrings: Strings?
    #endif

    init() {
        #if DEBUG
        if UITestLaunch.isRequested() {
            // No container: no socket, no microphone, no audio session.
            container = nil
            uiTestStrings = try? AppContainer.bundledStrings()
            return
        }
        uiTestStrings = nil
        #endif
        container = AppLaunch.start()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let uiTestStrings {
                UITestConversationScreen(strings: uiTestStrings)
            } else {
                // The screens (Tasks 10 to 13) are drawn from `container` once Task 12B wires them; the test host
                // shows nothing.
                EmptyView()
            }
            #else
            EmptyView()
            #endif
        }
    }
}
