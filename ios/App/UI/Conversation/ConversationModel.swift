// What the conversation screen draws and what it can do, for SwiftUI (spec section 5).
import Foundation
import Observation
import TercumanCore
import UIKit

/// A mirror of the core's `ConversationController` for SwiftUI: it holds one controller, copies each field of the
/// controller's `ui` into an observable property whenever the controller reports a change, and forwards the
/// controller's methods one to one. It decides nothing.
///
/// `onHidden()` runs inside a background task, so that `pause` and the save are out before iOS suspends the app. The
/// router (`AppRouter`) tells the conversation when it is visible or hidden through `ConversationScreen`; screens do
/// not call `onVisible` / `onHidden` themselves. The model keeps the phone awake exactly while the conversation is
/// visible: `keepAwake` is called with `isVisible` wherever that changes, here and nowhere else. When the model is
/// discarded, the controller is shut down (the session stopped, the slot, microphone, player and route let go).
@MainActor @Observable final class ConversationModel: ConversationScreen {
    private(set) var owner: [Line]
    private(set) var guest: [Line]
    private(set) var ownerCaption: Caption?
    private(set) var guestCaption: Caption?
    private(set) var seam: SeamState
    /// Whose colour the captions take (A52).
    private(set) var speaker: Who?
    private(set) var pair: LanguagePair
    private(set) var mode: ListenMode
    private(set) var handheld: Bool
    private(set) var canReplay: Bool
    private(set) var canReplayForGuest: Bool
    /// The open fix sheet, with the heard word and the options once they arrive.
    private(set) var fix: FixUi?
    /// Not nil while the connection has ended; `toggleListening()` begins a new session.
    private(set) var ended: EndReason?
    /// Whether the conversation is what the user sees: true from `onVisible()` until `onHidden()`. The phone is kept
    /// awake while it is true.
    private(set) var isVisible = false

    private let controller: ConversationController
    /// Runs `onHidden`'s work: inside a background task in the app, as given in tests.
    private let aroundHidden: @MainActor (_ work: () -> Void) -> Void
    /// Sets whether the idle timer is off: `UIApplication.isIdleTimerDisabled` in the app, a fake in tests.
    private let keepAwake: @MainActor (Bool) -> Void

    init(
        controller: ConversationController,
        aroundHidden: @escaping @MainActor (_ work: () -> Void) -> Void = { ConversationModel.inBackgroundTask($0) },
        keepAwake: @escaping @MainActor (Bool) -> Void = ConversationModel.keepPhoneAwake
    ) {
        self.controller = controller
        self.aroundHidden = aroundHidden
        self.keepAwake = keepAwake
        let ui = controller.ui
        owner = ui.owner
        guest = ui.guest
        ownerCaption = ui.ownerCaption
        guestCaption = ui.guestCaption
        seam = ui.seam
        speaker = ui.speaker
        pair = ui.pair
        mode = ui.mode
        handheld = ui.handheld
        canReplay = ui.canReplay
        canReplayForGuest = ui.canReplayForGuest
        fix = ui.fix
        ended = ui.ended
        controller.onChange = { [weak self] ui in self?.mirror(ui) }
    }

    deinit {
        let controller = controller
        if Thread.isMainThread {
            MainActor.assumeIsolated { controller.shutDown() }
        } else {
            Task { @MainActor in controller.shutDown() }
        }
    }

    // MARK: - Forwarded to the controller

    func onVisible() {
        setVisible(true)
        controller.onVisible()
    }

    func onHidden() {
        setVisible(false)
        aroundHidden { controller.onHidden() }
    }

    func toggleListening() { controller.toggleListening() }

    func talk(_ who: Who, down: Bool) { controller.talk(who, down: down) }

    func openFix(id: String, flag: Int) { controller.openFix(id: id, flag: flag) }

    func chooseFix(_ replacement: String) { controller.chooseFix(replacement) }

    func keepWord() { controller.keepWord() }

    func dismissFix() { controller.dismissFix() }

    func setGuestLanguage(_ lang: Lang) { controller.setGuestLanguage(lang) }

    func setHandheld(_ on: Bool) { controller.setHandheld(on) }

    func replay(text: String, lang: Lang) { controller.replay(text: text, lang: lang) }

    func replayForGuest() { controller.replayForGuest() }

    func continueSaved(id: Int) { controller.continueSaved(id: id) }

    // MARK: -

    /// The app's `keepAwake`: the phone does not lock while `on` (`UIApplication.isIdleTimerDisabled`).
    static func keepPhoneAwake(_ on: Bool) {
        UIApplication.shared.isIdleTimerDisabled = on
    }

    /// The one place where `isVisible` changes, and the idle timer with it.
    private func setVisible(_ visible: Bool) {
        isVisible = visible
        keepAwake(visible)
    }

    /// Copies every field. `@Observable` (Swift 6.2) notifies the observers of a field only when its new value differs
    /// from the old one (all these fields are `Equatable`), so a view is still redrawn only for what changed.
    private func mirror(_ ui: ConversationUi) {
        owner = ui.owner
        guest = ui.guest
        ownerCaption = ui.ownerCaption
        guestCaption = ui.guestCaption
        seam = ui.seam
        speaker = ui.speaker
        pair = ui.pair
        mode = ui.mode
        handheld = ui.handheld
        canReplay = ui.canReplay
        canReplayForGuest = ui.canReplayForGuest
        fix = ui.fix
        ended = ui.ended
    }

    /// Runs `work` inside a background task that ends `grace` later (two seconds in the app), or when iOS says time is
    /// up, whichever comes first, and only once: `onHidden` hands `pause` to the socket and saves synchronously, and
    /// the socket needs a moment to write the frame.
    static func inBackgroundTask(
        _ work: () -> Void, tasks: any BackgroundTasks = SystemBackgroundTasks(), grace: Duration = .seconds(2)
    ) {
        let task = BackgroundGrace(tasks: tasks)
        task.begin()
        work()
        Task { @MainActor in
            try? await Task.sleep(for: grace)
            task.end()
        }
    }
}

/// Where background tasks come from: `UIApplication` in the app, a fake in tests.
@MainActor protocol BackgroundTasks: AnyObject {
    /// Begins a task; `expiration` is called if iOS ends the time first (possibly before `begin` has returned).
    func begin(expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    func end(_ id: UIBackgroundTaskIdentifier)
}

@MainActor final class SystemBackgroundTasks: BackgroundTasks {
    func begin(expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(withName: "Conversation hidden") {
            MainActor.assumeIsolated { expiration() }
        }
    }

    func end(_ id: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(id)
    }
}

/// One background task, ended exactly once: after the grace or at expiry, whichever comes first, also when the
/// expiration arrives before `begin` has returned its identifier.
@MainActor final class BackgroundGrace {
    private let tasks: any BackgroundTasks
    private var id: UIBackgroundTaskIdentifier?
    private var endRequested = false
    private var ended = false

    init(tasks: any BackgroundTasks) {
        self.tasks = tasks
    }

    func begin() {
        let begun = tasks.begin { [weak self] in self?.end() }
        guard begun != .invalid else {
            ended = true // nothing to end
            return
        }
        id = begun
        if endRequested { end() }
    }

    func end() {
        guard !ended else { return }
        guard let id else {
            endRequested = true // the expiration came before the identifier: end it as soon as it is known
            return
        }
        ended = true
        tasks.end(id)
    }
}
