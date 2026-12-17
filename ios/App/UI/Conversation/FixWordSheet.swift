import SwiftUI
import UIKit
import TercumanCore

// Figma A2 Fix a word (15:171), sheet 15:237; iOS 06 (12:335).

/// What the owner is typing in the fix sheet: whether the field is shown, and its text. The screen keeps it, not the
/// sheet, so that it survives a switch of layout while typing (the sheet is drawn in another place then); it starts
/// again empty for each new flag (`key`).
struct FixDraft: Equatable {
    /// The utterance and flag the draft belongs to.
    var key: String?
    var typing = false
    var text = ""

    /// The key of `fix`: its utterance and flag.
    static func key(of fix: FixUi?) -> String? {
        fix.map { "\($0.id)#\($0.flag)" }
    }
}

/// The identifier, in the sheet, of the typed-word row (scrolled into view while its field has focus).
private let typedRowID = "fix.typed"

/// The fix sheet of the owner's half, in Arabic (A16, A55, A57, A58): `fix.heard` over the sentence as heard (Title/L)
/// with the doubtful word underlined, `fix.question`, the alternatives as choice chips followed by `fix.own` (laid out
/// by `ChipFlow`), `fix.caption`, and the `fix.correct` button. Until the alternatives arrive a progress row stands in
/// their place. `fix.own` shows a field for the word, which keeps at most `TextLimits.fix` units; its confirm button
/// (`a11y.fix.confirm`) is enabled once the field holds more than blanks, and so is the keyboard's return key.
///
/// `line` is the owner half's line of `fix` (its text and flags as stored); without it the sheet shows the heard word
/// alone. The sentence is drawn through `drawnText`; everything sent comes from `fix` and the typed text: `onChoose`
/// gets the alternative or the typed word, `onKeep` is `fix.correct`, `onDismiss` the scrim and the escape gesture.
/// The sheet does not close itself: the model closes it once what was chosen could be sent.
struct FixWordSheet: View {
    private let fix: FixUi
    private let line: Line?
    private let strings: Strings
    @Binding private var draft: FixDraft
    private let onChoose: (String) -> Void
    private let onKeep: () -> Void
    private let onDismiss: () -> Void
    @Environment(\.palette) private var palette
    @FocusState private var fieldFocused: Bool

    init(
        fix: FixUi, line: Line?, strings: Strings, draft: Binding<FixDraft>,
        onChoose: @escaping (String) -> Void, onKeep: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) {
        self.fix = fix
        self.line = line
        self.strings = strings
        _draft = draft
        self.onChoose = onChoose
        self.onKeep = onKeep
        self.onDismiss = onDismiss
    }

    var body: some View {
        HalfSheet(
            isPresented: Binding(get: { true }, set: { if !$0 { onDismiss() } }),
            closeLabel: strings.get("a11y.close", .ar),
            reveal: fieldFocused ? typedRowID : nil
        ) {
            VStack(alignment: .leading, spacing: Tokens.space[1]) {
                label("fix.heard")
                heardSentence
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: Tokens.space[3]) {
                label("fix.question")
                ChipFlow(spacing: Tokens.space[2]) {
                    if fix.options.isEmpty {
                        progress
                    } else {
                        ForEach(Array(fix.options.enumerated()), id: \.offset) { _, option in
                            ChoiceChip(label: option, selected: false, action: { onChoose(option) })
                        }
                    }
                    ChoiceChip(label: strings.get("fix.own", .ar), selected: draft.typing, action: { draft.typing = true })
                        .accessibilityIdentifier("fix.own")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if draft.typing {
                    typedWord
                        .id(typedRowID)
                }
                Text(strings.get("fix.caption", .ar))
                    .typeStyle(Typo.caption)
                    .foregroundStyle(palette.textTertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SecondaryButton(label: strings.get("fix.correct", .ar), fullWidth: true, action: onKeep)
        }
    }

    private func label(_ key: String) -> some View {
        Text(strings.get(key, .ar))
            .typeStyle(Typo.labelM)
            .foregroundStyle(palette.textSecondary)
    }

    /// The sentence as heard, with the flag of `fix` underlined; the heard word alone when the line is not on screen.
    private var heardSentence: some View {
        let flag = line?.flags.first { $0.n == fix.flag }
        let text: String
        let flags: [Flag]
        if let line, let flag {
            text = line.text
            flags = [flag]
        } else {
            text = fix.heard
            flags = [Flag(n: fix.flag, start: 0, end: fix.heard.utf16.count)]
        }
        return FlaggedText(text: text, flags: flags, style: Typo.titleL, color: palette.textPrimary, onFlagTap: nil)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, .rightToLeft)
    }

    /// The alternatives are on their way (`ProgressRow` with the system's words for an indeterminate progress).
    private var progress: some View {
        ProgressRow(name: SystemProgress.name)
    }

    /// The field for the owner's own word: Body/M Strong on `surface/sunken`, 12 pt corners, at most `TextLimits.fix`
    /// units, and the check button that sends it.
    private var typedWord: some View {
        HStack(spacing: Tokens.space[2]) {
            TextField(text: $draft.text, label: { EmptyView() })
                .textFieldStyle(.plain)
                .typeStyle(Typo.bodyMStrong)
                .foregroundStyle(palette.textPrimary)
                .tint(palette.textPrimary)
                .focused($fieldFocused)
                .submitLabel(.done)
                .onSubmit { confirm() }
                .onChange(of: draft.text) { _, text in
                    let kept = TextLimits.typedFix(text)
                    if kept != text { draft.text = kept }
                }
                .padding(.horizontal, Tokens.space[3])
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(RoundedRectangle(cornerRadius: Tokens.corner(.r12)).fill(palette.surfaceSunken))
                .overlay(RoundedRectangle(cornerRadius: Tokens.corner(.r12)).strokeBorder(palette.borderSubtle, lineWidth: 1))
                .accessibilityLabel(strings.get("fix.own", .ar))
                .accessibilityIdentifier("fix.field")
            IconButton(
                icon: "check", tonal: true, label: strings.get("a11y.fix.confirm", .ar),
                enabled: TextLimits.canConfirmFix(draft.text), action: confirm)
            .accessibilityIdentifier("fix.confirm")
        }
    }

    private func confirm() {
        let text = TextLimits.typedFix(draft.text)
        if TextLimits.canConfirmFix(text) { onChoose(text) }
    }
}

/// The fix sheet's row while the alternatives are on their way: three still dots in `text/tertiary` where the chips
/// will be, as tall as a chip. Figma draws no such row; it does not move, so that snapshots and tests stay still. A
/// screen reader gets `name`, the system's own words for an indeterminate progress (ruling I55, as Android's
/// `ProgressBarRangeInfo.Indeterminate`): no text of the app's. (A `ProgressView` as its accessibility representation
/// has no name on iOS 26.) Without such words (`name` empty) the row is hidden from the screen reader rather than
/// offered with no name; the question above it has already been read.
struct ProgressRow: View {
    let name: String
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().fill(palette.textTertiary).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, Tokens.space[4])
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityIdentifier("fix.progress")
        .accessibilityHidden(name.isEmpty)
    }
}

/// What VoiceOver says for an indeterminate progress, in the system's own words: the name of a spinning
/// `UIActivityIndicatorView`, read at run time; empty if UIKit gives none.
@MainActor enum SystemProgress {
    static let name: String = {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return spinner.accessibilityLabel ?? ""
    }()
}
