import SwiftUI
import TercumanCore
import UIKit

/// The core's `AppRouter` for SwiftUI: it holds the router and copies what the router shows (`screen`, `path`,
/// `micAction`) into observable properties each time the router reports a change, and tells `screens` the new path
/// (which closes a saved conversation taken off it). It decides nothing: every event goes to `router`.
@MainActor @Observable final class NavigationModel {
    @ObservationIgnored let router: AppRouter
    /// What the pushed screens use, and the saved conversation open on top.
    @ObservationIgnored let screens: PushedScreens
    /// The swipe back from the screen's right edge, one for the stack's life.
    @ObservationIgnored let swipeBack: EdgeSwipeBack
    private(set) var screen: RootScreen
    private(set) var path: [PushedScreen]
    private(set) var micAction: MicAction?

    init(router: AppRouter, screens: PushedScreens) {
        self.router = router
        self.screens = screens
        swipeBack = EdgeSwipeBack(back: { router.back() })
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

    /// The navigation stack's path became `new`: when it is shorter (however the stack closed a screen),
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
        screens.pathChanged(router.path)
        // A saved conversation the router was asked for without being opened from a history row has nothing to show:
        // it is closed at once, before the stack ever draws it (never an empty saved screen).
        if case .saved(let id)? = router.path.last, screens.page(for: id) == nil {
            router.back()
        }
    }
}

/// The app's screens and the way between them (spec §5): a `NavigationStack` whose root is the router's `screen`
/// (Welcome, the microphone screen, or the conversation's place: these take turns at the root, so the conversation has
/// no back button) and whose path is the router's `path` (history, a saved conversation, settings). It forwards the
/// taps, the closed screens and the scene's phase to the router and draws its answers.
///
/// `conversation` draws the conversation for the router (the app gives `ConversationRoute` over the container's model;
/// the router tells that model when it is visible). The pushed screens are drawn over `navigation.screens`: a history
/// row opens its conversation (`PushedScreens.openSaved`), a saved conversation's Continue goes to the router's
/// `continueSaved`, and every back control to the router's `back()`. A pushed screen is also left by a swipe from the
/// screen's right edge (`EdgeSwipeBack`), which calls the router's `back()` too.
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
                .background { EdgeSwipeHook(swipe: navigation.swipeBack) }
                .navigationDestination(for: PushedScreen.self) { pushed in
                    destination(pushed)
                        .toolbar(.hidden, for: .navigationBar)
                        .background { EdgeSwipeHook(swipe: navigation.swipeBack) }
                }
        }
        .preferredColorScheme(statusBarScheme)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        // Active: the scene is in front (also its phase when the root first appears); inactive and background: it is
        // not. The router reads the permission when the scene becomes active and tells the conversation; a saved
        // conversation's replay closes when the scene leaves the front.
        .onChange(of: scenePhase, initial: true) { _, phase in
            navigation.router.setActive(phase == .active)
            navigation.screens.sceneActive(phase == .active)
        }
    }

    /// A pushed screen over the container's objects; each back control calls the router's `back()`.
    @ViewBuilder private func destination(_ pushed: PushedScreen) -> some View {
        let router = navigation.router
        let screens = navigation.screens
        switch pushed {
        case .history:
            HistoryScreen(
                store: screens.history, strings: strings,
                onOpen: { screens.openSaved($0, router: router) }, onBack: { router.back() })
        case .saved(let id):
            if let page = screens.page(for: id) {
                SavedConversationScreen(
                    conversation: page.conversation, exchanges: page.exchanges, controller: page.controller,
                    strings: strings, onContinue: { router.continueSaved($0) }, onBack: { router.back() },
                    copy: { screens.copy($0) }, share: { screens.share($0) })
            } else {
                // Not reached: `NavigationModel` closes a saved screen with nothing to show before it is drawn.
                SurfaceOnly()
            }
        case .settings:
            let sample = screens.voiceSample(strings: strings)
            SettingsScreen(
                settings: screens.settings, history: screens.history, strings: strings, onBack: { router.back() },
                playSample: { sample.play() })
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
}

/// The screens' surface in the system's mode, and nothing on it.
private struct SurfaceOnly: View {
    var body: some View {
        Surface().systemThemeScope()
    }

    private struct Surface: View {
        @Environment(\.palette) private var palette

        var body: some View {
            palette.surfaceBase.ignoresSafeArea()
        }
    }
}

/// The app's navigation over its container: the conversation is `ConversationRoute` over the container's model, and
/// the pushed screens use the container's objects (what `TercumanApp` shows).
struct ContainerNavigation: View {
    let container: AppContainer
    let navigation: NavigationModel

    var body: some View {
        let conversation = container.conversation
        let strings = container.strings
        AppNavigation(navigation: navigation, strings: strings, handheld: { conversation.handheld }) { router in
            ConversationRoute(
                model: conversation, strings: strings,
                openHistory: { router.openHistory() }, openSettings: { router.openSettings() }
            )
        }
    }
}

extension NavigationModel {
    /// The app's navigation over `container`: its settings, the microphone permission (the phone's in the app), its
    /// conversation, the app's page in Settings, and the pushed screens over the container's objects.
    static func live(
        _ container: AppContainer, permission: any MicPermission = SystemMicPermission(),
        openAppSettings: @escaping @MainActor () -> Void = { AppSettingsPage.open() }
    ) -> NavigationModel {
        NavigationModel(
            router: AppRouter(
                settings: container.settings, permission: permission, conversation: container.conversation,
                openAppSettings: openAppSettings
            ),
            screens: PushedScreens(container)
        )
    }
}

// MARK: - The swipe back

/// The swipe back over a pushed screen (ruling I54): a drag that begins at the screen's right edge, the leading edge
/// of this right-to-left app whatever the phone's language, and travels a quarter of the screen's width towards the
/// left calls the router's `back()` once when the finger lifts. It is not interactive: the screen leaves with the
/// stack's own animation after the lift. It is a recogniser of ours on the stack's view (the system's own swipe back
/// stays off, as UIKit keeps it while the system's bar is hidden), made once for the stack's life; it may begin only
/// while a screen is pushed and no transition runs, so on the root nothing happens and nothing freezes. The router's
/// path changes, and the stack follows it, so the two never disagree. Over a pushed screen other pans (a scroll
/// view's, a list row's swipe) wait for it to fail, which it does at once for a touch that does not begin at the edge;
/// so a history row's own swipe keeps working. On the root nothing waits for it.
@MainActor final class EdgeSwipeBack: NSObject, UIGestureRecognizerDelegate {
    /// The recogniser, on the stack's view once a screen of the stack has appeared.
    let recognizer: UIScreenEdgePanGestureRecognizer
    private let back: @MainActor () -> Void
    private weak var stack: UINavigationController?
    #if DEBUG
    private var touches = 0
    private var asked = ""
    private var ended = ""
    #endif

    /// `back` is the router's `back()`.
    init(back: @escaping @MainActor () -> Void) {
        self.back = back
        recognizer = UIScreenEdgePanGestureRecognizer(target: nil, action: nil)
        super.init()
        recognizer.edges = .right
        recognizer.delegate = self
        recognizer.addTarget(self, action: #selector(swiped(_:)))
    }

    /// Puts the recogniser on `stack`'s view, once.
    func install(on stack: UINavigationController?) {
        guard let stack, recognizer.view !== stack.view else { return }
        self.stack = stack
        recognizer.view?.removeGestureRecognizer(recognizer)
        stack.view.addGestureRecognizer(recognizer)
    }

    /// A drag from the right edge ended `travel` points to the left of where it began, on a stack `width` points
    /// wide: a quarter of the width or more goes back once, when a screen is pushed and no transition runs.
    func finish(travel: CGFloat, width: CGFloat) {
        #if DEBUG
        ended = "travel=\(Int(travel))/\(Int(width))"
        #endif
        guard canGoBack, travel >= width / 4 else { return }
        back()
    }

    private var canGoBack: Bool {
        guard let stack else { return false }
        return stack.viewControllers.count > 1 && stack.transitionCoordinator == nil
    }

    @objc private func swiped(_ recognizer: UIScreenEdgePanGestureRecognizer) {
        guard recognizer.state == .ended, let view = recognizer.view else { return }
        finish(travel: -recognizer.translation(in: view).x, width: view.bounds.width)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        #if DEBUG
        asked = "begin=\(canGoBack)"
        #endif
        return canGoBack
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        #if DEBUG
        touches += 1
        #endif
        return true
    }

    /// Other pans wait for this one to fail, only while it could begin (a screen is pushed): on the root they never
    /// wait.
    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        canGoBack && otherGestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer !== gestureRecognizer
    }

    #if DEBUG
    /// Debug builds only: what the swipe saw, for the UI tests' diagnostics (`ui-test.swipe`).
    var report: String {
        guard let stack else { return "not installed" }
        return "depth=\(stack.viewControllers.count) on=\(recognizer.view === stack.view) touches=\(touches) "
            + "asked=\(asked) ended=\(ended) state=\(recognizer.state.rawValue)"
    }
    #endif
}

/// Placed behind the root and every pushed screen: when its screen appears, it puts the swipe on the stack's view.
private struct EdgeSwipeHook: UIViewControllerRepresentable {
    let swipe: EdgeSwipeBack

    func makeUIViewController(context: Context) -> HookController {
        HookController(swipe: swipe)
    }

    func updateUIViewController(_ controller: HookController, context: Context) {}

    final class HookController: UIViewController {
        private let swipe: EdgeSwipeBack

        init(swipe: EdgeSwipeBack) {
            self.swipe = swipe
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            swipe.install(on: navigationController)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            swipe.install(on: navigationController)
        }
    }
}
