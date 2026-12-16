import SwiftUI

// Figma `Chip/Language` (6:25) and `Chip/Choice` (9:135).

/// The language of a half, which opens the language list: `label` in Label/L and a 16 pt chevron at its trailing
/// edge, on `surface/raised` with a `border/subtle` outline, 40 pt high (the outline adds to the size, as in
/// Figma: 1 + 8 + 22 + 8 + 1). The touch target reaches 2 pt above and below it, to 44.
struct LanguageChip: View {
    private let label: String
    private let action: () -> Void
    @Environment(\.palette) private var palette

    init(label: String, action: @escaping () -> Void) {
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: { action() }, label: {
            // 6 pt between the label and the chevron (Figma).
            HStack(spacing: 6) {
                Text(label)
                    .typeStyle(Typo.labelL)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Icon("chevron-down", size: 16)
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(.horizontal, Tokens.space[3])
            .padding(.vertical, Tokens.space[2])
            .outlinedCapsule(fill: palette.surfaceRaised, outline: palette.borderSubtle)
            .padding(.vertical, Tokens.space[0])
            .contentShape(Rectangle())
        })
        .buttonStyle(StillButtonStyle())
    }
}

/// One of a few alternatives (other words the app may have heard): Body/M Strong; `surface/raised` with a
/// `border/subtle` outline (44 pt), or `surface/inverse` when selected (42 pt, with 1 pt of touch target around).
struct ChoiceChip: View {
    private let label: String
    private let selected: Bool
    private let action: () -> Void
    @Environment(\.palette) private var palette

    init(label: String, selected: Bool, action: @escaping () -> Void) {
        self.label = label
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: { action() }, label: { face.contentShape(Rectangle()) })
            .buttonStyle(StillButtonStyle())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var face: some View {
        let text = Text(label)
            .typeStyle(Typo.bodyMStrong)
            .lineLimit(1)
            .padding(.horizontal, Tokens.space[4])
            .padding(.vertical, Tokens.space[2])
        if selected {
            text
                .foregroundStyle(palette.textOnInverse)
                .background(Capsule().fill(palette.surfaceInverse))
                .padding(1)
        } else {
            text
                .foregroundStyle(palette.textPrimary)
                .outlinedCapsule(fill: palette.surfaceRaised, outline: palette.borderSubtle)
        }
    }
}

extension View {
    /// The view on a `fill` capsule inside a 1 pt `outline` that adds to its size, as Figma draws an outside
    /// stroke. Drawn as two fills: a stroked capsule leaves hairlines at its straight edges in the renderer.
    func outlinedCapsule(fill: Color, outline: Color) -> some View {
        background(Capsule().fill(fill))
            .padding(1)
            .background(Capsule().fill(outline))
    }
}
