// iOS 12 Saved conversation: its lines, replay, copy, share and continue (spec section 5, "History"; I36, I37).
import Foundation
import Observation
import SwiftUI
import TercumanCore

/// What the saved-conversation screen draws of its replay, for SwiftUI, and where its taps go: the first
/// `ReplayController` it is attached to (when the screen first appears) is the screen's for good; it copies that
/// controller's `ui` whenever the controller reports a change and forwards the screen's calls to it. A controller
/// handed to a later copy of the screen's value is never attached and stays inert (it opens nothing until called).
/// When the mirror is discarded (the screen's state goes with its scene, or the screen goes away without being told)
/// it shuts its controller down, so no session is left open and no audio route held. Made without side effects:
/// SwiftUI may make and drop several before keeping one.
@MainActor @Observable final class SavedReplay {
    private(set) var ui: ReplayUi
    private let attachment = ReplayAttachment()

    init(ui: ReplayUi) {
        self.ui = ui
    }

    deinit {
        let attachment = attachment
        if Thread.isMainThread {
            MainActor.assumeIsolated { attachment.controller?.shutDown() }
        } else {
            Task { @MainActor in attachment.controller?.shutDown() }
        }
    }

    /// Follows `controller` from now on, unless a controller is attached already.
    func attach(_ controller: ReplayController) {
        guard attachment.controller == nil else { return }
        attachment.controller = controller
        ui = controller.ui
        controller.onChange = { [weak self] ui in self?.ui = ui }
    }

    func replay(line: Int) {
        attachment.controller?.replay(line: line)
    }

    /// The screen is left: the replay session closes now (`bye`; the slot, the player and the route let go).
    func shutDown() {
        attachment.controller?.shutDown()
    }
}

/// The controller a `SavedReplay` follows.
@MainActor private final class ReplayAttachment {
    var controller: ReplayController?
}

/// iOS 12 Saved conversation, pushed over the hidden conversation screen. The bar: the way back, the title (the day
/// as History writes it, ` · `, the start's time) and the share button; under it the two languages' names; then the
/// lines (`ExchangeBlock`: the speaker's marker, the Arabic text above the other language's, whoever spoke), each with
/// a replay button when it has a translation (disabled over 2000 characters; drawn in the speaker's colour while its
/// replay is asked for or playing). At the bottom the replay's status caption when there is one, then `saved.continue`
/// and `saved.copy`. Copy and share hand `savedCopyText` of the stored exchanges to `copy` and `share`. Every way out
/// (back, continue, the screen going away by a swipe or with its scene) shuts the replay down. In the mode of the
/// system appearance, right to left.
struct SavedConversationScreen: View {
    @State private var replay: SavedReplay
    private let controller: ReplayController
    private let conversation: SavedConversation
    private let exchanges: [SavedExchange]
    private let strings: Strings
    private let now: @MainActor () -> Date
    private let timeZone: TimeZone
    private let onContinue: (Int) -> Void
    private let onBack: () -> Void
    private let copy: (String) -> Void
    private let share: (String) -> Void

    /// `controller` is built by the caller for this conversation's pair and `exchanges` (read from the store), with
    /// the app's session factory, slot, player, route and settings. `onContinue` gets the conversation's id. `copy`
    /// and `share` get the text to put on the pasteboard and to offer the share sheet (`SystemText` in the app).
    init(
        conversation: SavedConversation, exchanges: [SavedExchange], controller: ReplayController, strings: Strings,
        now: @escaping @MainActor () -> Date = { Date() }, timeZone: TimeZone = .current,
        onContinue: @escaping (Int) -> Void, onBack: @escaping () -> Void,
        copy: @escaping (String) -> Void, share: @escaping (String) -> Void
    ) {
        _replay = State(initialValue: SavedReplay(ui: controller.ui))
        self.controller = controller
        self.conversation = conversation
        self.exchanges = exchanges
        self.strings = strings
        self.now = now
        self.timeZone = timeZone
        self.onContinue = onContinue
        self.onBack = onBack
        self.copy = copy
        self.share = share
    }

    var body: some View {
        SavedContent(
            ui: replay.ui,
            title: savedTitle(startedAt: conversation.startedAt, now: now(), timeZone: timeZone, strings: strings),
            meta: savedMeta(LanguagePair(mine: conversation.mine, guest: conversation.guest), strings: strings),
            text: savedCopyText(exchanges),
            strings: strings,
            onReplay: { replay.replay(line: $0) },
            onContinue: {
                replay.shutDown()
                onContinue(conversation.id)
            },
            onBack: {
                replay.shutDown()
                onBack()
            },
            copy: copy,
            share: share
        )
        .onAppear { replay.attach(controller) }
        .onDisappear { replay.shutDown() }
        .environment(\.layoutDirection, .rightToLeft)
        .systemThemeScope()
    }
}

/// The screen inside its theme.
private struct SavedContent: View {
    let ui: ReplayUi
    let title: String
    let meta: String
    let text: String
    let strings: Strings
    let onReplay: (Int) -> Void
    let onContinue: () -> Void
    let onBack: () -> Void
    let copy: (String) -> Void
    let share: (String) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            NavBar(title: title, backLabel: strings.get("a11y.back", .ar), onBack: onBack) {
                IconButton(icon: "share", tonal: false, label: strings.get("a11y.share", .ar), action: { share(text) })
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Tokens.space[5]) {
                    Text(meta)
                        .typeStyle(Typo.caption)
                        .foregroundStyle(palette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(Array(ui.lines.enumerated()), id: \.offset) { index, line in
                        lineView(line, at: index, ui: ui)
                    }
                }
                .padding(.horizontal, Tokens.space[6])
                .padding(.top, Tokens.space[3])
                .padding(.bottom, Tokens.space[5])
            }
            VStack(spacing: Tokens.space[3]) {
                if let kind = ui.caption {
                    StatusCaptionView(caption: Caption(title: strings.get(kind.key, .ar), kind: kind), speaker: nil)
                }
                HStack(spacing: Tokens.space[3]) {
                    PrimaryButton(label: strings.get("saved.continue", .ar), fullWidth: true, action: onContinue)
                    SecondaryButton(label: strings.get("saved.copy", .ar), fullWidth: true, action: { copy(text) })
                }
            }
            .padding(.horizontal, Tokens.space[6])
            .padding(.top, Tokens.space[3])
            .padding(.bottom, Tokens.space[3])
        }
        .background(palette.surfaceBase.ignoresSafeArea())
    }

    private func lineView(_ line: SavedLineUi, at index: Int, ui: ReplayUi) -> some View {
        let speaker = strings.get(line.who == .me ? "a11y.speaker.me" : "a11y.speaker.guest", .ar)
        return ExchangeBlock(
            role: line.who,
            text: line.arabic,
            otherLanguage: line.other,
            live: false,
            replayLabel: strings.get("a11y.replay", .ar),
            replayEnabled: line.replay == .enabled,
            replayActive: ui.waiting == index || ui.playing == index,
            onReplay: line.replay == .hidden ? nil : { onReplay(index) },
            accessibilityDescription: "\(speaker), "
                + exchangeAccessibilityLabel(text: line.arabic, otherLanguage: line.other, description: nil)
        )
    }
}
