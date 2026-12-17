// The app's navigation rules (spec section 5, "First launch" and "Microphone"), as the Android client's `AppNav`, without
// the platform: what is at the root of the app, which screens are pushed on top, and what each event does. The app's
// `NavigationStack` is bound to `screen` and `path`; it reports taps, the scene's phase and closed screens, and draws the
// answers.
import Foundation

/// The state of the microphone permission (`AVAudioApplication.recordPermission` in the app).
public enum MicStatus: Equatable, Sendable {
    /// The system has not asked yet; it will if asked.
    case undetermined
    case granted
    /// The user refused (or the permission is restricted); the system will not ask again, only Settings can change it.
    case denied
}

/// The microphone permission: what it is now, and asking for it.
@MainActor public protocol MicPermission: AnyObject {
    var status: MicStatus { get }
    /// Shows the system's question and answers whether the permission is now granted. Only asked when `status` is
    /// `undetermined`.
    func request() async -> Bool
}

/// What the router tells the conversation: the controller's `onVisible`, `onHidden` and `continueSaved`. The router does
/// not own the controller; the app does.
@MainActor public protocol ConversationScreen: AnyObject {
    func onVisible()
    func onHidden()
    func continueSaved(id: Int)
}

extension ConversationController: ConversationScreen {}

/// A screen pushed over the root (the conversation's place).
public enum PushedScreen: Hashable, Sendable {
    case history
    case saved(Int)
    case settings
}

/// What is at the root of the app.
public enum RootScreen: Equatable, Sendable {
    /// First launch, until Start.
    case welcome
    /// The microphone screen. `inPlace` false: after Welcome, with "not now" and no controls row. `inPlace` true: in the
    /// conversation's place, whenever the permission is missing there, with the history and settings buttons and no
    /// "not now".
    case microphone(inPlace: Bool)
    /// The conversation, with the permission.
    case conversation
}

/// What the microphone screen's main button does: its label is `mic.allow` or `mic.openSettings`.
public enum MicAction: Equatable, Sendable {
    /// Ask the system (`status` is `undetermined`).
    case allow
    /// Open the app's page in Settings (`status` is `denied`).
    case openSettings
}

/// The navigation rules. The conversation is the root, not a pushed page: Welcome, the first microphone screen and the
/// conversation's place take turns at the root, and only `history`, `saved(id)` and `settings` are pushed, so the
/// conversation has no back button.
///
/// The conversation is told it is visible only while the scene is active, the root is the conversation, nothing is pushed
/// over it and the permission is granted; the permission is read before that every time the scene becomes active and every
/// time the last pushed screen is closed. Without the permission the conversation is told nothing: no session, no
/// microphone.
///
/// What the app does with it:
/// - gives it the settings, the permission, the conversation's controller and a way to open the app's page in Settings;
/// - calls `setActive(true)` when the scene becomes active (at launch too) and `setActive(false)` when it leaves the
///   foreground (inactive or background);
/// - draws `screen`, `micAction` and `path`, and redraws when `onChange` is called;
/// - calls `start`, `allow` (awaited), `later`, `openHistory`, `openSettings`, `openSaved`, `continueSaved`, and `back`
///   once for each pushed screen that closes: its back button, a swipe from the screen's edge, or anything else that
///   shortens the navigation stack's path (the app's binding of the stack to `path` turns each screen removed into one
///   `back`).
@MainActor public final class AppRouter {
    private enum Root: Equatable {
        case welcome
        /// The microphone screen after Welcome.
        case mic
        /// The conversation's place: the conversation, or the microphone screen in place while the permission is missing.
        case place
    }

    private struct State: Equatable {
        var root: Root
        var status: MicStatus
        var path: [PushedScreen] = []
    }

    private let settings: any SettingsSource
    private let permission: any MicPermission
    private let conversation: any ConversationScreen
    private let openAppSettings: @MainActor () -> Void
    private var state: State {
        didSet { if state != oldValue { onChange?() } }
    }
    private var active = false
    /// What the conversation was last told.
    private var told = false
    /// The system's question is up: from the call to `request()` until its answer is handled.
    private var asking = false

    /// Called after a change of `screen`, `micAction` or `path`.
    public var onChange: (@MainActor () -> Void)?

    public init(
        settings: any SettingsSource, permission: any MicPermission, conversation: any ConversationScreen,
        openAppSettings: @escaping @MainActor () -> Void
    ) {
        self.settings = settings
        self.permission = permission
        self.conversation = conversation
        self.openAppSettings = openAppSettings
        state = State(root: settings.current.onboarded ? .place : .welcome, status: permission.status)
    }

    /// What is at the root.
    public var screen: RootScreen {
        switch state.root {
        case .welcome: return .welcome
        case .mic: return .microphone(inPlace: false)
        case .place: return state.status == .granted ? .conversation : .microphone(inPlace: true)
        }
    }

    /// The pushed screens, bottom first; empty at the root.
    public var path: [PushedScreen] { state.path }

    /// What the main button of the microphone screen does now.
    ///
    /// `nil` when the permission is granted: no microphone screen is shown then.
    public var micAction: MicAction? {
        switch state.status {
        case .undetermined: return .allow
        case .denied: return .openSettings
        case .granted: return nil
        }
    }

    // MARK: - Events

    /// The scene became active (`true`) or left the foreground (`false`). Becoming active reads the permission.
    public func setActive(_ value: Bool) {
        active = value
        if value { refresh() }
        reconcile()
    }

    /// Welcome's button: first launch is over. Leads to the microphone screen when the permission is not granted, straight
    /// to the conversation when it is. Only at Welcome.
    public func start() {
        guard state.root == .welcome else { return }
        settings.update { $0.onboarded = true }
        change {
            $0.status = permission.status
            $0.root = $0.status == .granted ? .place : .mic
        }
        reconcile()
    }

    /// The microphone screen's main button: asks the system when `micAction` is `allow` (then the permission's status
    /// decides: granted opens the conversation, refused leaves `openSettings`; a second press while the system is
    /// asking does nothing), opens the app's page in Settings when it is
    /// `openSettings`.
    public func allow() async {
        guard state.root != .welcome else { return }
        switch state.status {
        case .undetermined:
            guard !asking else { return }
            asking = true
            // The answer is read from the permission's status, the one source of truth.
            _ = await permission.request()
            asking = false
            refresh()
            reconcile()
        case .denied:
            openAppSettings()
        case .granted:
            break
        }
    }

    /// "Not now" on the first microphone screen: the conversation's place, showing the microphone screen in place.
    public func later() {
        guard state.root == .mic else { return }
        refresh()
        change { $0.root = .place }
        reconcile()
    }

    public func openHistory() {
        guard canPush, state.path.isEmpty else { return }
        push(.history)
    }

    public func openSettings() {
        guard canPush, state.path.isEmpty else { return }
        push(.settings)
    }

    /// A saved conversation is opened; only over history.
    public func openSaved(_ id: Int) {
        guard canPush, state.path == [.history] else { return }
        push(.saved(id))
    }

    /// A pushed screen closed (the top one). Closing the last one reads the permission before the conversation is told
    /// it is visible.
    public func back() {
        guard !state.path.isEmpty else { return }
        change { $0.path.removeLast() }
        if state.path.isEmpty { refresh() }
        reconcile()
    }

    /// "Continue" on a saved conversation: back to the root, and the controller is asked to continue it, once, while the
    /// conversation is still hidden; then it is shown if it can be. Only over an open saved screen with that id.
    public func continueSaved(_ id: Int) {
        guard state.path.last == .saved(id) else { return }
        conversation.continueSaved(id: id)
        change { $0.path = [] }
        refresh()
        reconcile()
    }

    // MARK: - Rules

    /// Pushes happen from the conversation's place, which is the conversation or the microphone screen in place.
    private var canPush: Bool {
        switch screen {
        case .conversation, .microphone(inPlace: true): return true
        case .welcome, .microphone(inPlace: false): return false
        }
    }

    private func push(_ screen: PushedScreen) {
        change { $0.path.append(screen) }
        reconcile()
    }

    /// Reads the permission.
    private func refresh() {
        let status = permission.status
        change {
            $0.status = status
            if status == .granted && $0.root == .mic { $0.root = .place }
        }
    }

    private func change(_ edit: (inout State) -> Void) {
        var next = state
        edit(&next)
        state = next
    }

    private func reconcile() {
        let visible = active && screen == .conversation && state.path.isEmpty
        guard visible != told else { return }
        told = visible
        if visible { conversation.onVisible() } else { conversation.onHidden() }
    }
}
