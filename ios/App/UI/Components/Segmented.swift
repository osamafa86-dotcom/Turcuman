import SwiftUI

// Figma `Segmented` (6:68), as frame 13 draws it for the listening mode.

/// One choice of a `Segmented` control: its value and the label shown for it.
struct SegmentedOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String

    var id: Value { value }
}

/// Two or more choices side by side in a `surface/sunken` track with 12 pt corners; the chosen one is raised on a
/// `surface/raised` segment with 8 pt corners, its label in `text/primary`, the others' in `text/secondary`, Label/L,
/// centred. Each segment is as wide as the others and at least 44 pt high, the whole height of the track being its
/// touch target (the raised segment sits 4 pt inside it); a label that does not fit wraps and the track grows. The
/// first option is at the leading edge (the right in right-to-left). For a screen reader each segment is a button
/// named by its label, with the selected trait on the chosen one.
struct Segmented<Value: Hashable>: View {
    private let options: [SegmentedOption<Value>]
    private let selection: Value
    private let onSelect: (Value) -> Void
    @Environment(\.palette) private var palette

    init(options: [SegmentedOption<Value>], selection: Value, onSelect: @escaping (Value) -> Void) {
        self.options = options
        self.selection = selection
        self.onSelect = onSelect
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                segment(option, selected: option.value == selection)
            }
        }
        // Every segment as high as the tallest one's label needs.
        .fixedSize(horizontal: false, vertical: true)
        // 2 pt here and 2 pt inside each segment: 4 pt from the track's edge to a raised segment and between two.
        .padding(.horizontal, Tokens.space[0])
        .background(RoundedRectangle(cornerRadius: Tokens.corner(.r12)).fill(palette.surfaceSunken))
    }

    private func segment(_ option: SegmentedOption<Value>, selected: Bool) -> some View {
        Button(action: { onSelect(option.value) }, label: {
            Text(option.label)
                .typeStyle(Typo.labelL)
                .foregroundStyle(selected ? palette.textPrimary : palette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Tokens.space[2])
                .padding(.vertical, Tokens.space[1])
                .frame(maxWidth: .infinity, minHeight: 36, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: Tokens.corner(.r8)).fill(selected ? palette.surfaceRaised : .clear))
                .padding(.vertical, Tokens.space[1])
                .padding(.horizontal, Tokens.space[0])
                .contentShape(Rectangle())
        })
        .buttonStyle(StillButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
