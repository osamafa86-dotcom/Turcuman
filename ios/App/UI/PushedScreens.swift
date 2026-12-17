// What the screens pushed over the conversation's place use, and the saved conversation open on top (spec section 5,
// "History"; rulings I37, I50).
import Foundation
import TercumanCore

/// A saved conversation opened from the history list: what the store held when it was opened, and the one
/// `ReplayController` of this push.
@MainActor final class SavedPage {
    let conversation: SavedConversation
    let exchanges: [SavedExchange]
    let controller: ReplayController

    init(conversation: SavedConversation, exchanges: [SavedExchange], controller: ReplayController) {
        self.conversation = conversation
        self.exchanges = exchanges
        self.controller = controller
    }
}

/// The objects the history, saved-conversation and settings screens use (the container's in the app, a test's
/// fakes in the hosted tests), and the saved conversation that is open, if any.
///
/// A saved conversation is opened only through `openSaved(_:router:)`: it is read from the store first, and a
/// conversation that is no longer there (deleted since the list was drawn) or cannot be read is not opened, so no
/// saved screen is ever empty (a saved screen the router is asked for any other way is closed at once by
/// `NavigationModel`). Its `ReplayController` is built once, when it is opened, with the app's session
/// factory, slot, player, route, settings and scheduler (ruling I37: the slot owns the audio; nothing here sets the
/// player's or the route's listeners). It is shut down when the router's path no longer holds the saved screen
/// (back, a swipe back, continue: `pathChanged(_:)`) and when the scene leaves the foreground (`sceneActive(_:)`;
/// the screen stays, and a later tap opens a session again, ruling I50). `shutDown()` is idempotent, so the
/// controller lets go of the session and the audio route exactly once per session, whichever exit comes first.
@MainActor final class PushedScreens {
    let history: any HistoryStore
    let settings: any SettingsSource
    /// What `saved.copy` and the share button do with the text (`SystemText` in the app).
    let copy: @MainActor (String) -> Void
    let share: @MainActor (String) -> Void
    /// The saved conversation on the router's path, if any.
    private(set) var saved: SavedPage?

    /// The settings screen's voice sample, made by `voiceSample(strings:)` after the screen is pushed.
    private var sample: VoiceSample?
    /// Whether settings is on the path as last reported, so a sample asked for while the screen is leaving is not kept.
    private var settingsOpen = false

    private let newSession: SessionFactory
    private let slot: SessionSlot
    private let player: any Player
    private let route: any AudioRoute
    private let scheduler: any Scheduler

    init(
        history: any HistoryStore, settings: any SettingsSource, newSession: @escaping SessionFactory,
        slot: SessionSlot, player: any Player, route: any AudioRoute, scheduler: any Scheduler,
        copy: @escaping @MainActor (String) -> Void = { SystemText.copy($0) },
        share: @escaping @MainActor (String) -> Void = { SystemText.share($0) }
    ) {
        self.history = history
        self.settings = settings
        self.newSession = newSession
        self.slot = slot
        self.player = player
        self.route = route
        self.scheduler = scheduler
        self.copy = copy
        self.share = share
    }

    /// Over the container's history, settings, session factory, slot, player, route and scheduler.
    convenience init(_ container: AppContainer) {
        self.init(
            history: container.history, settings: container.settings, newSession: container.newSession,
            slot: container.slot, player: container.player, route: container.route, scheduler: container.scheduler)
    }

    /// A history row was tapped: reads conversation `id` and asks the router to open it. Nothing is opened, and
    /// nothing changes, when the store no longer has it or cannot read it (logged in debug builds), nor when the router
    /// does not push it.
    func openSaved(_ id: Int, router: AppRouter) {
        let conversation: SavedConversation?
        let exchanges: [SavedExchange]
        do {
            conversation = try history.conversation(id: id)
            exchanges = try history.exchanges(id: id)
        } catch {
            StoreFailure.log("history.open", error)
            return
        }
        guard let conversation else { return }
        // The new page is held while the router decides, so that the push it makes finds it; a push it refuses (a
        // saved screen is already on top, or history is not) gives the page that was there back, untouched: the
        // screen's controller stays the one held here. The refused page's controller never opened anything.
        let shown = saved
        let before = router.path
        saved = SavedPage(
            conversation: conversation, exchanges: exchanges,
            controller: ReplayController(
                pair: LanguagePair(mine: conversation.mine, guest: conversation.guest), exchanges: exchanges,
                newSession: newSession, slot: slot, player: player, route: route, settings: settings,
                scheduler: scheduler))
        router.openSaved(id)
        if router.path == before { saved = shown }
    }

    /// The saved conversation `id` opened by `openSaved`, if it is still the one open.
    func page(for id: Int) -> SavedPage? {
        saved?.conversation.id == id ? saved : nil
    }

    /// The voice sample of the settings screen on the path: made on the first call after a push (guest language as set
    /// now, the sample sentence in Arabic and in the guest's language, the container's session factory, slot, player,
    /// route, settings and scheduler; ruling I37), and the same one until the screen leaves the path (a sample asked for
    /// when settings is not on the path is not kept).
    func voiceSample(strings: Strings) -> VoiceSample {
        if let sample { return sample }
        let guest = settings.current.guest
        let made = VoiceSample(
            guest: guest, mineText: strings.get("settings.voice.sample", .ar),
            guestText: strings.get("settings.voice.sample", guest), newSession: newSession, slot: slot,
            player: player, route: route, settings: settings, scheduler: scheduler)
        if settingsOpen { sample = made }
        return made
    }

    /// The router's path is now `path`: a saved conversation no longer on it is closed for good, and so is the voice
    /// sample when settings is no longer on it (it is shut down and dropped).
    func pathChanged(_ path: [PushedScreen]) {
        if let page = saved, !path.contains(.saved(page.conversation.id)) { close() }
        settingsOpen = path.contains(.settings)
        if !settingsOpen, let sample {
            self.sample = nil
            sample.shutDown()
        }
    }

    /// The scene came to the front (`true`) or left it: leaving shuts the replay and the voice sample down (the
    /// session says `bye`, the slot, the player and the route let go); the screen stays and its next tap opens a
    /// session again.
    func sceneActive(_ active: Bool) {
        guard !active else { return }
        saved?.controller.shutDown()
        sample?.shutDown()
    }

    private func close() {
        guard let page = saved else { return }
        saved = nil
        page.controller.shutDown()
    }
}
