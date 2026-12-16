import SwiftUI

@main
@MainActor
struct TercumanApp: App {
    /// The app's object graph, built once at launch; nil when the app is the host of the unit tests (`AppLaunch`).
    private let container: AppContainer?

    init() {
        container = AppLaunch.start()
    }

    var body: some Scene {
        WindowGroup {
            // The screens (Tasks 10 to 13) are drawn from `container`; the test host shows nothing.
            EmptyView()
        }
    }
}
