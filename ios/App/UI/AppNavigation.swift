import SwiftUI
import TercumanCore
import UIKit

/// The core's `AppRouter` for SwiftUI: it holds the router and copies what the router shows (`screen`, `path`,
/// `micAction`) into observable properties each time the router reports a change. It decides nothing: every event goes
/// to `router`.
@MainActor @Observable final class NavigationModel {
    @ObservationIgnored let router: AppRouter
    private(set) var screen: RootScreen
    private(set) var path: [PushedScreen]
    private(set) var micAction: MicAction?

    init(router: AppRouter) {
        self.router = router
        screen = router.screen
        path = router.path
        micAction = router.micAction
        router.onChange = { [weak self] in self?.mirror() }
    }

    /// The path as the navigation stack reads and writes it: it reads `path`; a write goes to `pathChanged(to:)`.
    var stackPath: [PushedScreen] {
        get { path }
        set { pathChanged(to: newValue) }
    }

    /// The navigation stack's path became `new`: when it is shorter (the back button of the system, a swipe back),
    /// `back()` once for each screen removed. The path changes no other way: pushes go through the router's events.
    func pathChanged(to new: [PushedScreen]) {
        let removed = path.count - new.count
        guard removed > 0 else { return }
        for _ in 0..<removed { router.back() }
    }

    private func mirror() {
        screen = router.screen
        path = router.path
        micAction = router.micAction
    }
}

/// The app's screens and the way between them (spec §5): a `NavigationStack` whose root is the router's `screen`
/// (Welcome, the microphone screen, or the conversation's place: these take turns at the root, so the conversation has
/// no back button) and whose path is the router's `path` (history, a saved conversation, settings: placeholders until
/// Task 13). It forwards the taps, the closed screens and the scene's phase to the router and draws its answers.
///
/// `conversation` draws the conversation for the router (the app gives `ConversationRoute` over the container's model;
/// the router tells that model when it is visible).
///
/// The status bar: Welcome and the conversation's facing layout have Porcelain at the top, so while one of them is
/// shown with nothing pushed the window asks for dark status-bar content (the light colour scheme, A62); the
/// conversation's handheld layout is Ink all over, so while it is shown with nothing pushed the window asks for light
/// status-bar content (the dark colour scheme; `handheld` says which layout the conversation is in). Every other screen
/// follows the system setting. Dynamic Type is capped at the accessibility size 3, above which the theme's type hierarchy inverts
/// (ruling I29).
struct AppNavigation<Conversation: View>: View {
    private let navigation: NavigationModel
    private let strings: Strings
    private let handheld: @MainActor () -> Bool
    private let conversation: @MainActor (AppRouter) -> Conversation
    @Environment(\.scenePhase) private var scenePhase

    init(
        navigation: NavigationModel, strings: Strings, handheld: @escaping @MainActor () -> Bool = { false },
        @ViewBuilder conversation: @escaping @MainActor (AppRouter) -> Conversation
    ) {
        self.navigation = navigation
        self.strings = strings
        self.handheld = handheld
        self.conversation = conversation
    }

    var body: some View {
        @Bindable var bound = navigation
        NavigationStack(path: $bound.stackPath) {
            root
                .toolbar(.hidden, for: .navigationBar)
                .background { SwipeBack() }
                .navigationDestination(for: PushedScreen.self) { pushed in
                    PlaceholderScreen(title: title(of: pushed), strings: strings, onBack: { navigation.router.back() })
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        .preferredColorScheme(statusBarScheme)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        // Active: the scene is in front (also its phase when the root first appears); inactive and background: it is
        // not. The router reads the permission when the scene becomes active and tells the conversation.
        .onChange(of: scenePhase, initial: true) { _, phase in
            navigation.router.setActive(phase == .active)
        }
    }

    @ViewBuilder private var root: some View {
        let router = navigation.router
        switch navigation.screen {
        case .welcome:
            WelcomeScreen(strings: strings, onStart: { router.start() })
        case .microphone(let inPlace):
            MicPermissionScreen(
                strings: strings, inPlace: inPlace, action: navigation.micAction,
                onMain: { Task { await router.allow() } },
                onLater: { router.later() },
                onOpenHistory: { router.openHistory() },
                onOpenSettings: { router.openSettings() }
            )
        case .conversation:
            conversation(router)
        }
    }

    /// With nothing pushed: the light scheme (dark status-bar content) over Welcome and the facing conversation, the
    /// dark scheme (light content) over the handheld conversation; else none.
    private var statusBarScheme: ColorScheme? {
        guard navigation.path.isEmpty else { return nil }
        switch navigation.screen {
        case .welcome: return .light
        case .conversation: return handheld() ? .dark : .light
        case .microphone: return nil
        }
    }

    private func title(of screen: PushedScreen) -> String {
        switch screen {
        case .history: strings.get("history.title", .ar)
        case .settings: strings.get("settings.title", .ar)
        case .saved: ""
        }
    }
}

/// Keeps the system's swipe back on the pushed screens. The screens draw their own bar (`NavBar`), so the system's is
/// hidden, and UIKit then stops its edge swipe back: this gives the stack's swipe a delegate of ours, which lets it
/// begin whenever a screen is pushed and no transition is running. Placed on the root, it lasts as long as the stack.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private let gate = SwipeBackGate()

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let stack = navigationController, let swipe = stack.interactivePopGestureRecognizer else { return }
            gate.stack = stack
            swipe.delegate = gate
            swipe.isEnabled = true
        }
    }
}

/// Lets the swipe back begin only over a pushed screen, never on the root, and not during a transition.
@MainActor private final class SwipeBackGate: NSObject, UIGestureRecognizerDelegate {
    weak var stack: UINavigationController?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let stack else { return false }
        return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
    }
}

extension NavigationModel {
    /// The app's navigation over `container`: its settings, the phone's microphone permission, its conversation, and
    /// the app's page in Settings.
    static func live(_ container: AppContainer) -> NavigationModel {
        NavigationModel(
            router: AppRouter(
                settings: container.settings, permission: SystemMicPermission(), conversation: container.conversation,
                openAppSettings: { AppSettingsPage.open() }
            )
        )
    }
}
