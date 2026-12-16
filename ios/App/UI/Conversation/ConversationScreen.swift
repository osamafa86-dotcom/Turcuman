import SwiftUI
import TercumanCore

/// What the conversation screen's controls do. The screen only reports; the model and the navigation decide.
struct ConversationActions {
    /// The seam, and either caption while the connection has ended: pause, resume or a new session (A10).
    var toggleListening: () -> Void
    var openHistory: () -> Void
    var openSettings: () -> Void
    /// The owner's language chip.
    var openMyLanguage: () -> Void
    /// The guest's language chip.
    var openGuestLanguage: () -> Void
    /// The layout button: facing to handheld (Task 11 draws handheld). Nil: the button is not drawn.
    var toggleLayout: (() -> Void)?
    /// The guest's speaker button.
    var replayForGuest: () -> Void
    /// A flagged word on the owner half: the line's id and the flag's `n`. Nil: a flag is underlined but cannot be
    /// tapped and has no custom action.
    var openFix: ((_ id: String, _ flag: Int) -> Void)?
}

/// The conversation screen in the facing layout (spec §5), drawn from values only: `ui` as the core builds it, the
/// strings, and the actions. The guest's Porcelain half is above, turned 180°; the owner's Ink half below; the seam
/// lies across the line between them. Both surfaces reach the screen's edges; the halves and their content keep to
/// the safe area, and the line between the halves is the vertical centre of the safe area, so the halves share its
/// height equally (A49). The seam band (112 pt) lies under the controls rows: a tap that misses the controls reaches
/// it.
///
/// The status bar sits over the guest's Porcelain half whatever the system setting, so dark status-bar content is
/// asked for while the screen is shown (A62): by `AppNavigation`, which applies the light colour scheme only while
/// nothing is pushed over the conversation, so that pushed screens follow the system setting. The halves take their
/// palette from their own `ThemeScope`, never from the colour scheme. Every text and label comes from `strings`.
///
/// Later tasks: the language sheets, the fix sheet, the talk buttons and the handheld layout (Task 11); until then
/// the chips, a flag tap and the layout button only call their actions, push-to-talk draws no talk button, and
/// `ui.handheld` is not drawn.
struct ConversationView: View {
    private let ui: ConversationUi
    private let strings: Strings
    private let actions: ConversationActions

    init(ui: ConversationUi, strings: Strings, actions: ConversationActions) {
        self.ui = ui
        self.strings = strings
        self.actions = actions
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            // The line between the halves: the centre of the safe area, in which this reader is laid out.
            let centre = height / 2
            ZStack(alignment: .top) {
                // First, so that the halves' controls lie over it and take the taps that land on them.
                seam
                    .frame(width: width)
                    .position(x: width / 2, y: centre)
                VStack(spacing: 0) {
                    guestHalf.frame(height: centre)
                    ownerHalf.frame(height: height - centre)
                }
            }
            .frame(width: width, height: height)
        }
        .background {
            // The surfaces reach the screen's edges: each half of the safe area, the guest's extended under the
            // status bar and the owner's under the home indicator.
            VStack(spacing: 0) {
                Palette.of(.porcelain).surfaceBase.ignoresSafeArea(.container, edges: .top)
                Palette.of(.ink).surfaceBase.ignoresSafeArea(.container, edges: .bottom)
            }
            .accessibilityHidden(true)
        }
    }

    private var seam: some View {
        // Off and not ended (push-to-talk, reconnecting) a tap does nothing: a screen reader does not announce the
        // seam then, though the model still gets every tap (A10).
        let silent = ui.seam == .off && ui.ended == nil
        let resumes = ui.ended != nil || ui.seam == .paused
        return Seam(
            state: ui.seam,
            label: strings.get(resumes ? "a11y.resume" : "a11y.pause", .ar),
            onTap: actions.toggleListening
        )
        .accessibilityHidden(silent)
        .accessibilityIdentifier("seam")
    }

    private var captionTap: (() -> Void)? {
        ui.ended != nil ? actions.toggleListening : nil
    }

    private var guestHalf: some View {
        let guest = ui.pair.guest
        let name = strings.languageName(of: guest, in: guest)
        return HalfView(
            side: .guest, lines: ui.guest, caption: ui.guestCaption, captionSpeaker: ui.speaker, title: name,
            strings: strings, onCaptionTap: captionTap, onFlagTap: nil
        ) {
            LanguageChip(label: name, action: actions.openGuestLanguage)
                .accessibilityIdentifier("chip.guest")
            Spacer(minLength: Tokens.space[2])
            IconButton(
                icon: "speaker", tonal: false, label: strings.get("a11y.replay", guest),
                enabled: ui.canReplayForGuest, action: actions.replayForGuest
            )
            .accessibilityIdentifier("replay.guest")
        }
    }

    private var ownerHalf: some View {
        let mine = ui.pair.mine
        let name = strings.languageName(of: mine, in: mine)
        return HalfView(
            side: .owner, lines: ui.owner, caption: ui.ownerCaption, captionSpeaker: ui.speaker, title: name,
            strings: strings, onCaptionTap: captionTap, onFlagTap: actions.openFix
        ) {
            LanguageChip(label: name, action: actions.openMyLanguage)
                .accessibilityIdentifier("chip.owner")
            Spacer(minLength: Tokens.space[2])
            // In reading order (right to left): history, the layout, settings; the icons' 44 pt targets touch.
            HStack(spacing: 0) {
                IconButton(
                    icon: "history", tonal: false, label: strings.get("history.title", .ar), action: actions.openHistory)
                if let toggleLayout = actions.toggleLayout {
                    IconButton(
                        icon: "layout-facing", tonal: false, label: strings.get("a11y.layout.toHandheld", .ar),
                        action: toggleLayout)
                }
                IconButton(
                    icon: "settings", tonal: false, label: strings.get("settings.title", .ar), action: actions.openSettings)
            }
        }
    }
}

/// The conversation screen bound to the model: it draws `ConversationView` from the model's values and forwards the
/// controls to the model and the navigation closures.
///
/// It never calls `onVisible()` or `onHidden()`: the router (`AppRouter`) does, through the core's
/// `ConversationScreen`, when the conversation's place is shown or covered and when the scene leaves or returns. Nor does
/// it touch the idle timer: the model keeps the phone awake exactly while it is visible (one place, whatever the order in
/// which views appear and disappear).
///
/// `beforeTask11`: the language sheets, the fix sheet and the handheld layout are not built yet (Task 11), so with it
/// the three controls that would open them do nothing: the layout button is not drawn, a flagged word is underlined
/// but cannot be tapped, and the language chips do nothing (`openMyLanguage` and `openGuestLanguage` are not called).
/// Task 11 removes this option.
struct ConversationRoute: View {
    private let model: ConversationModel
    private let strings: Strings
    private let openHistory: () -> Void
    private let openSettings: () -> Void
    private let openMyLanguage: () -> Void
    private let openGuestLanguage: () -> Void
    private let beforeTask11: Bool

    init(
        model: ConversationModel,
        strings: Strings,
        openHistory: @escaping () -> Void,
        openSettings: @escaping () -> Void,
        openMyLanguage: @escaping () -> Void,
        openGuestLanguage: @escaping () -> Void,
        beforeTask11: Bool
    ) {
        self.model = model
        self.strings = strings
        self.openHistory = openHistory
        self.openSettings = openSettings
        self.openMyLanguage = openMyLanguage
        self.openGuestLanguage = openGuestLanguage
        self.beforeTask11 = beforeTask11
    }

    var body: some View {
        ConversationView(ui: ui, strings: strings, actions: actions)
    }

    /// The model's values as the one value the screen draws.
    private var ui: ConversationUi {
        ConversationUi(
            owner: model.owner, guest: model.guest, ownerCaption: model.ownerCaption, guestCaption: model.guestCaption,
            seam: model.seam, speaker: model.speaker, pair: model.pair, mode: model.mode, handheld: model.handheld,
            canReplayForGuest: model.canReplayForGuest, fix: model.fix, ended: model.ended, canReplay: model.canReplay
        )
    }

    /// What the screen's controls do: the model's and the navigation's actions, as `beforeTask11` allows.
    var actions: ConversationActions {
        let model = model
        return ConversationActions(
            toggleListening: { model.toggleListening() },
            openHistory: openHistory,
            openSettings: openSettings,
            openMyLanguage: beforeTask11 ? {} : openMyLanguage,
            openGuestLanguage: beforeTask11 ? {} : openGuestLanguage,
            toggleLayout: beforeTask11 ? nil : { model.setHandheld(!model.handheld) },
            replayForGuest: { model.replayForGuest() },
            openFix: beforeTask11 ? nil : { id, flag in model.openFix(id: id, flag: flag) }
        )
    }
}
