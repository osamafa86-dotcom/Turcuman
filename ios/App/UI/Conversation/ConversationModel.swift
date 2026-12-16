// What the conversation screen draws and what it can do, for SwiftUI (spec section 5).
import Foundation
import Observation
import TercumanCore
import UIKit

/// A mirror of the core's `ConversationController` for SwiftUI: it holds one controller, copies each field of the
/// controller's `ui` into an observable property whenever the controller reports a change (a field is written only
/// when its value changed, so a view is redrawn only for what it reads), and forwards the controller's methods one to
/// one. It decides nothing.
///
/// `onHidden()` runs inside a background task, so that `pause` and the save are out before iOS suspends the app. The
/// router (`AppRouter`) tells the conversation when it is visible or hidden through `ConversationScreen`; screens do
/// not call `onVisible` / `onHidden` themselves. When the model is discarded, the controller is shut down (the
/// session stopped, the slot, microphone, player and route let go).
@MainActor @Observable final class ConversationModel: ConversationScreen {
    private(set) var owner: [Line]
    private(set) var guest: [Line]
    private(set) var ownerCaption: Caption?
    private(set) var guestCaption: Caption?
    /// The core's seam state (the app's `Seam` component has an enum of the same name and cases).
    private(set) var seam: TercumanCore.SeamState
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

    private let controller: ConversationController
    /// Runs `onHidden`'s work: inside a background task in the app, as given in tests.
    private let aroundHidden: @MainActor (_ work: () -> Void) -> Void

    init(
        controller: ConversationController,
        aroundHidden: @escaping @MainActor (_ work: () -> Void) -> Void = ConversationModel.inBackgroundTask
    ) {
        self.controller = controller
        self.aroundHidden = aroundHidden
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

    func onVisible() { controller.onVisible() }

    func onHidden() {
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

    private func mirror(_ ui: ConversationUi) {
        if owner != ui.owner { owner = ui.owner }
        if guest != ui.guest { guest = ui.guest }
        if ownerCaption != ui.ownerCaption { ownerCaption = ui.ownerCaption }
        if guestCaption != ui.guestCaption { guestCaption = ui.guestCaption }
        if seam != ui.seam { seam = ui.seam }
        if speaker != ui.speaker { speaker = ui.speaker }
        if pair != ui.pair { pair = ui.pair }
        if mode != ui.mode { mode = ui.mode }
        if handheld != ui.handheld { handheld = ui.handheld }
        if canReplay != ui.canReplay { canReplay = ui.canReplay }
        if canReplayForGuest != ui.canReplayForGuest { canReplayForGuest = ui.canReplayForGuest }
        if fix != ui.fix { fix = ui.fix }
        if ended != ui.ended { ended = ui.ended }
    }

    /// Runs `work` inside a background task that ends two seconds later (or when iOS says time is up): `onHidden`
    /// hands `pause` to the socket and saves synchronously, and the socket needs a moment to write the frame.
    static func inBackgroundTask(_ work: () -> Void) {
        let grace = BackgroundGrace()
        grace.id = UIApplication.shared.beginBackgroundTask(withName: "Conversation hidden") {
            MainActor.assumeIsolated { grace.end() }
        }
        work()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            grace.end()
        }
    }
}

/// One background task, ended once.
@MainActor private final class BackgroundGrace {
    var id: UIBackgroundTaskIdentifier = .invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
