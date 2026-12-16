import SwiftUI

// The tops of iOS 11 History and iOS 13 Settings, and their section headers.

/// The top of a list screen: a 52 pt bar with the way back at the leading edge (the right in right-to-left), then
/// `title` in Display/Hero, 24 pt from the sides. For a screen reader the title is a header.
struct ScreenHeader: View {
    private let title: String
    private let backLabel: String
    private let onBack: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.layoutDirection) private var direction

    init(title: String, backLabel: String, onBack: @escaping () -> Void) {
        self.title = title
        self.backLabel = backLabel
        self.onBack = onBack
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                IconButton(
                    icon: direction == .rightToLeft ? "chevron-right" : "chevron-left", tonal: false, label: backLabel,
                    action: onBack)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Tokens.space[2])
            .frame(maxWidth: .infinity, minHeight: 52)
            Text(title)
                .typeStyle(Typo.displayHero)
                .foregroundStyle(palette.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Tokens.space[6])
                .accessibilityAddTraits(.isHeader)
        }
    }
}

/// The name of a group of rows: Label/M in `text/secondary` at the leading edge. For a screen reader it is a header.
struct SectionHeader: View {
    private let text: String
    @Environment(\.palette) private var palette

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .typeStyle(Typo.labelM)
            .foregroundStyle(palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}
