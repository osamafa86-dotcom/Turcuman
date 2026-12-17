import SwiftUI
import TercumanCore

// Figma iOS 07 Languages · mine (12:474, sheet 12:540) and 08 Languages · guest (12:623).

/// The languages a guest may speak in v1 (spec §1), in the order the sheets list them.
let guestLanguages: [Lang] = [.tr, .en]

/// Which language sheet is open: the owner's (in the owner half; in handheld mode the only one) or the guest's (in the
/// turned guest half). The screen's own state.
enum LanguageSheet {
    case mine, guest
}

/// The owner's language sheet, in Arabic: `languages.mine.title` with Arabic, selected; `languages.mine.guestHeading`
/// with the guest languages, each by its Arabic name with its own name beside it, the current one selected; then
/// `languages.more`. Choosing a guest language calls `onChooseGuest`; Arabic only closes the sheet (`onDismiss`, as the
/// scrim and the escape gesture).
struct MyLanguageSheet: View {
    private let pair: LanguagePair
    private let strings: Strings
    private let onChooseGuest: (Lang) -> Void
    private let onDismiss: () -> Void
    @Environment(\.palette) private var palette

    init(pair: LanguagePair, strings: Strings, onChooseGuest: @escaping (Lang) -> Void, onDismiss: @escaping () -> Void) {
        self.pair = pair
        self.strings = strings
        self.onChooseGuest = onChooseGuest
        self.onDismiss = onDismiss
    }

    var body: some View {
        HalfSheet(
            isPresented: Binding(get: { true }, set: { if !$0 { onDismiss() } }),
            closeLabel: strings.get("a11y.close", .ar)
        ) {
            VStack(alignment: .leading, spacing: 0) {
                sheetHeading(strings.get("languages.mine.title", .ar), palette)
                LanguageRow(name: strings.languageName(of: pair.mine, in: .ar), selected: true, action: onDismiss)
            }
            VStack(alignment: .leading, spacing: 0) {
                sheetHeading(strings.get("languages.mine.guestHeading", .ar), palette)
                ForEach(guestLanguages, id: \.self) { lang in
                    LanguageRow(
                        name: strings.languageName(of: lang, in: .ar), native: strings.languageName(of: lang, in: lang),
                        selected: lang == pair.guest, action: { onChooseGuest(lang) })
                }
            }
            sheetNote(strings.get("languages.more", .ar), palette)
        }
    }
}

/// The guest's language sheet, in the guest's current language (`pair.guest`): `languages.guest.title`, the guest
/// languages each by its own name, the current one selected, then `languages.more`. Choosing one calls `onChoose`. The
/// screen reader belongs to the owner: the sheet's close action is named in Arabic.
struct GuestLanguageSheet: View {
    private let pair: LanguagePair
    private let strings: Strings
    private let onChoose: (Lang) -> Void
    private let onDismiss: () -> Void
    @Environment(\.palette) private var palette

    init(pair: LanguagePair, strings: Strings, onChoose: @escaping (Lang) -> Void, onDismiss: @escaping () -> Void) {
        self.pair = pair
        self.strings = strings
        self.onChoose = onChoose
        self.onDismiss = onDismiss
    }

    var body: some View {
        HalfSheet(
            isPresented: Binding(get: { true }, set: { if !$0 { onDismiss() } }),
            closeLabel: strings.get("a11y.close", .ar)
        ) {
            VStack(alignment: .leading, spacing: 0) {
                sheetHeading(strings.get("languages.guest.title", pair.guest), palette)
                ForEach(guestLanguages, id: \.self) { lang in
                    LanguageRow(
                        name: strings.languageName(of: lang, in: lang), selected: lang == pair.guest,
                        action: { onChoose(lang) })
                }
            }
            sheetNote(strings.get("languages.more", pair.guest), palette)
        }
    }
}

/// A section's heading in a language sheet: Label/M in `text/secondary`.
@MainActor private func sheetHeading(_ text: String, _ palette: Palette) -> some View {
    Text(text)
        .typeStyle(Typo.labelM)
        .foregroundStyle(palette.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
}

/// The closing line of a language sheet: Caption in `text/tertiary`.
@MainActor private func sheetNote(_ text: String, _ palette: Palette) -> some View {
    Text(text)
        .typeStyle(Typo.caption)
        .foregroundStyle(palette.textTertiary)
        .frame(maxWidth: .infinity, alignment: .leading)
}
