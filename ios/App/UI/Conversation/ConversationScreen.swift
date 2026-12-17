import SwiftUI
import TercumanCore

/// What the conversation screen's controls do. The screen only reports; the model and the navigation decide. Which
/// language sheet is open and which talk button is down are the screen's own state; the fix sheet is `ui.fix`.
struct ConversationActions {
    /// The seam, the handheld listen button, and either caption while the connection has ended: pause, resume or a
    /// new session (A10).
    var toggleListening: () -> Void
    var openHistory: () -> Void
    var openSettings: () -> Void
    /// The layout button: facing to handheld and back.
    var toggleLayout: () -> Void
    /// The guest's speaker button.
    var replayForGuest: () -> Void
    /// A flagged word of the owner's (owner half, or an exchange of the owner's in handheld mode): the utterance's id
    /// and the flag's `n`.
    var openFix: (_ id: String, _ flag: Int) -> Void
    /// A talk button went down or came up; each press that is taken and its release exactly once.
    var talk: (_ who: Who, _ down: Bool) -> Void
    /// An alternative, or the word the owner typed, for the open fix sheet.
    var chooseFix: (_ replacement: String) -> Void
    /// "The word is correct".
    var keepWord: () -> Void
    /// The fix sheet closes without a choice (scrim, escape gesture).
    var dismissFix: () -> Void
    var setGuestLanguage: (Lang) -> Void
    /// Speaks `text` in `lang` again (a handheld exchange's replay button).
    var replay: (_ text: String, _ lang: Lang) -> Void
}

/// The conversation screen (spec §5), drawn from values only: `ui` as the core builds it, the strings, and the actions.
/// In the facing layout the guest's Porcelain half is above, turned 180°; the owner's Ink half below; the seam lies
/// across the line between them. Both surfaces reach the screen's edges; the halves and their content keep to the safe
/// area, and the line between the halves is the vertical centre of the safe area, so the halves share its height
/// equally (A49). The seam band (112 pt) lies under the controls rows: a tap that misses the controls reaches it. In
/// push-to-talk mode each half shows its talk button at the reader's edge. When `ui.handheld`, `HandheldLayout` is
/// drawn instead: one Ink, right-to-left screen (A7).
///
/// The screen keeps which language sheet is open (`languages`), which talk button is down (`held`: one at a time) and
/// what the owner is typing in the fix sheet (`draft`, which survives a switch of layout). Each half draws its sheets
/// inside itself, turned with it (never `.sheet`): the owner's half the fix sheet when `ui.fix` is open, else the
/// owner's language sheet; the guest's half the guest's language sheet. A fix that opens closes a language sheet for
/// good, and so does a switch of layout. In handheld mode both chips open the owner's sheet (A56). The initial values
/// of the three are parameters, for the snapshots.
///
/// The status bar: `AppNavigation` asks for dark content over the facing layout (the guest's Porcelain at the top) and
/// light content over the handheld layout (A62). The halves take their palette from their own `ThemeScope`, never from
/// the colour scheme. Every text and label comes from `strings`.
struct ConversationView: View {
    private let ui: ConversationUi
    private let strings: Strings
    private let actions: ConversationActions
    @State private var languages: LanguageSheet?
    /// The layout `languages` was opened in: a sheet is drawn only in that layout, so that it never shows, even for a
    /// moment, in the other one after a switch.
    @State private var languagesInHandheld: Bool
    @State private var held: Who?
    @State private var draft: FixDraft

    init(
        ui: ConversationUi, strings: Strings, actions: ConversationActions,
        languages: LanguageSheet? = nil, held: Who? = nil, draft: FixDraft? = nil
    ) {
        self.ui = ui
        self.strings = strings
        self.actions = actions
        _languages = State(initialValue: languages)
        _languagesInHandheld = State(initialValue: ui.handheld)
        _held = State(initialValue: held)
        _draft = State(initialValue: draft ?? FixDraft(key: FixDraft.key(of: ui.fix)))
    }

    var body: some View {
        Group {
            if ui.handheld {
                HandheldLayout(
                    ui: ui, strings: strings, actions: actions, held: held, onHold: hold,
                    onOpenSheet: open, sheet: { ownerSheet })
            } else {
                facing
            }
        }
        // A fix sheet, however it opens, closes a language sheet for good: it does not come back when the fix closes.
        .onChange(of: ui.fix != nil) { _, fixOpen in
            if fixOpen { languages = nil }
        }
        .onChange(of: ui.handheld) { languages = nil }
        // A new flag (or none) starts with the chips, not with what was typed for another.
        .onChange(of: FixDraft.key(of: ui.fix)) { _, key in
            if key != draft.key { draft = FixDraft(key: key) }
        }
    }

    // MARK: - Sheets and talk buttons

    /// A talk button of `who` went down or up: one at a time, each accepted press and its release reported once.
    private func hold(_ who: Who, _ down: Bool) {
        if down {
            guard held == nil else { return }
            held = who
            actions.talk(who, true)
        } else if held == who {
            held = nil
            actions.talk(who, false)
        }
    }

    private func open(_ sheet: LanguageSheet) {
        if ui.fix != nil { actions.dismissFix() }
        languages = sheet
        languagesInHandheld = ui.handheld
    }

    /// The language sheet open in the layout on screen.
    private var openLanguages: LanguageSheet? {
        languagesInHandheld == ui.handheld ? languages : nil
    }

    private func choose(_ lang: Lang) {
        languages = nil
        if lang != ui.pair.guest { actions.setGuestLanguage(lang) }
    }

    /// The owner's sheet: the fix sheet while the model has one open, else the owner's language sheet (in handheld
    /// mode the only language sheet).
    @ViewBuilder private var ownerSheet: some View {
        if let fix = ui.fix {
            FixWordSheet(
                fix: fix, line: ui.owner.first { $0.id == fix.id }, strings: strings, draft: $draft,
                onChoose: actions.chooseFix, onKeep: actions.keepWord, onDismiss: actions.dismissFix)
        } else if openLanguages == .mine || (ui.handheld && openLanguages != nil) {
            MyLanguageSheet(pair: ui.pair, strings: strings, onChooseGuest: choose, onDismiss: { languages = nil })
        }
    }

    @ViewBuilder private var guestSheet: some View {
        if ui.fix == nil && !ui.handheld && openLanguages == .guest {
            GuestLanguageSheet(pair: ui.pair, strings: strings, onChoose: choose, onDismiss: { languages = nil })
        }
    }

    /// The talk button of `who` in the facing layout, centred at the reader's edge of its half, 12 pt under the
    /// transcript, with `ptt.hold` / `ptt.release` in the half's language under it (Figma 09).
    @ViewBuilder private func talk(_ who: Who, _ lang: Lang) -> some View {
        if ui.mode == .ptt {
            let label = strings.get(held == who ? "ptt.release" : "ptt.hold", lang)
            TalkControl(
                role: who, held: held == who, caption: label, description: label, onHold: { hold(who, $0) })
            .frame(maxWidth: .infinity)
            .padding(.top, Tokens.space[3])
        }
    }

    // MARK: - Facing

    private var facing: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let insets = geometry.safeAreaInsets
            // The line between the halves: the centre of the safe area, in which this reader is laid out.
            let centre = height / 2
            ZStack(alignment: .top) {
                // First, so that the halves' controls lie over it and take the taps that land on them.
                seam
                    .frame(width: width)
                    .position(x: width / 2, y: centre)
                VStack(spacing: 0) {
                    guestHalf(outerInset: insets.top).frame(height: centre)
                    ownerHalf(outerInset: insets.bottom).frame(height: height - centre)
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
        Seam(state: ui.seam, label: listenLabel(ui, strings), onTap: actions.toggleListening)
            .accessibilityHidden(listenIsSilent(ui))
            .accessibilityIdentifier("seam")
    }

    private var captionTap: (() -> Void)? {
        ui.ended != nil ? actions.toggleListening : nil
    }

    private func guestHalf(outerInset: CGFloat) -> some View {
        let guest = ui.pair.guest
        let name = strings.languageName(of: guest, in: guest)
        return HalfView(
            side: .guest, lines: ui.guest, caption: ui.guestCaption, captionSpeaker: ui.speaker, title: name,
            strings: strings, onCaptionTap: captionTap, onFlagTap: nil, outerInset: outerInset,
            controls: {
                LanguageChip(label: name, action: { open(.guest) })
                    .accessibilityIdentifier("chip.guest")
                Spacer(minLength: Tokens.space[2])
                IconButton(
                    icon: "speaker", tonal: false, label: strings.get("a11y.replay", guest),
                    enabled: ui.canReplayForGuest, action: actions.replayForGuest
                )
                .accessibilityIdentifier("replay.guest")
            },
            footer: { talk(.guest, guest) },
            sheet: { guestSheet }
        )
    }

    private func ownerHalf(outerInset: CGFloat) -> some View {
        let mine = ui.pair.mine
        let name = strings.languageName(of: mine, in: mine)
        return HalfView(
            side: .owner, lines: ui.owner, caption: ui.ownerCaption, captionSpeaker: ui.speaker, title: name,
            strings: strings, onCaptionTap: captionTap, onFlagTap: actions.openFix, outerInset: outerInset,
            controls: {
                LanguageChip(label: name, action: { open(.mine) })
                    .accessibilityIdentifier("chip.owner")
                Spacer(minLength: Tokens.space[2])
                // In reading order (right to left): history, the layout, settings; the icons' 44 pt targets touch.
                HStack(spacing: 0) {
                    IconButton(
                        icon: "history", tonal: false, label: strings.get("history.title", .ar),
                        action: actions.openHistory)
                    IconButton(
                        icon: "layout-facing", tonal: false, label: strings.get("a11y.layout.toHandheld", .ar),
                        action: actions.toggleLayout)
                    IconButton(
                        icon: "settings", tonal: false, label: strings.get("settings.title", .ar),
                        action: actions.openSettings)
                }
            },
            footer: { talk(.me, mine) },
            sheet: { ownerSheet }
        )
    }
}

/// What the seam and the handheld listen button say a tap does: resume while paused or while a tap starts a new
/// session, else pause.
func listenLabel(_ ui: ConversationUi, _ strings: Strings) -> String {
    let resumes = ui.ended != nil || ui.seam == .paused
    return strings.get(resumes ? "a11y.resume" : "a11y.pause", .ar)
}

/// Off and not ended (push-to-talk, reconnecting) a tap on the seam or the listen button does nothing: a screen reader
/// is not offered it then, though the model still gets every tap (A10).
func listenIsSilent(_ ui: ConversationUi) -> Bool {
    ui.seam == .off && ui.ended == nil
}

/// A talk button of `role` (Figma `Button/Talk`, 9:103) with `caption` under it in Label/M (Figma 09 Push to talk,
/// 13:634): `text/secondary` at rest, the role's text colour while `held`; 8 pt between them. `description` is what a
/// screen reader says for the button; when it is the caption itself the caption is not read a second time.
struct TalkControl: View {
    let role: Who
    let held: Bool
    let caption: String
    let description: String
    let onHold: (Bool) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: Tokens.space[2]) {
            TalkButton(role: role, held: held, label: description, onHold: onHold)
                .accessibilityIdentifier(role == .me ? "talk.me" : "talk.guest")
            Text(caption)
                .typeStyle(Typo.labelM)
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .accessibilityHidden(caption == description)
        }
    }

    private var color: Color {
        guard held else { return palette.textSecondary }
        return role == .me ? palette.meText : palette.guestText
    }
}

/// The conversation screen bound to the model: it draws `ConversationView` from the model's values and forwards the
/// controls to the model and the navigation closures. The language sheets are the screen's own; nothing outside the
/// conversation opens them.
///
/// It never calls `onVisible()` or `onHidden()`: the router (`AppRouter`) does, through the core's
/// `ConversationScreen`, when the conversation's place is shown or covered and when the scene leaves or returns. Nor does
/// it touch the idle timer: the model keeps the phone awake exactly while it is visible (one place, whatever the order in
/// which views appear and disappear).
struct ConversationRoute: View {
    private let model: ConversationModel
    private let strings: Strings
    private let openHistory: () -> Void
    private let openSettings: () -> Void

    init(
        model: ConversationModel,
        strings: Strings,
        openHistory: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) {
        self.model = model
        self.strings = strings
        self.openHistory = openHistory
        self.openSettings = openSettings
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

    /// What the screen's controls do: the model's and the navigation's actions.
    var actions: ConversationActions {
        let model = model
        return ConversationActions(
            toggleListening: { model.toggleListening() },
            openHistory: openHistory,
            openSettings: openSettings,
            toggleLayout: { model.setHandheld(!model.handheld) },
            replayForGuest: { model.replayForGuest() },
            openFix: { id, flag in model.openFix(id: id, flag: flag) },
            talk: { who, down in model.talk(who, down: down) },
            chooseFix: { model.chooseFix($0) },
            keepWord: { model.keepWord() },
            dismissFix: { model.dismissFix() },
            setGuestLanguage: { model.setGuestLanguage($0) },
            replay: { text, lang in model.replay(text: text, lang: lang) }
        )
    }
}
