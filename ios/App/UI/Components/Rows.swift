import SwiftUI

// Figma `Row/Session` (9:147), `Row/Setting` (9:163), `Row/Language` (9:184), `Row/Language Native` (11:156),
// `Field/Search` (9:192), `Nav/Bar` (9:211).

/// The chevron that points to the trailing edge (a row that opens something).
private func forwardChevron(_ direction: LayoutDirection) -> String {
    direction == .rightToLeft ? "chevron-left" : "chevron-right"
}

/// A row of a list: `content` 16 pt from the top and bottom, `minHeight` or more, a 1 pt `border/subtle` line
/// along its bottom edge.
private struct RowFrame<Content: View>: View {
    private let gap: CGFloat
    private let minHeight: CGFloat
    private let content: () -> Content
    @Environment(\.palette) private var palette

    init(gap: CGFloat, minHeight: CGFloat = 0, @ViewBuilder content: @escaping () -> Content) {
        self.gap = gap
        self.minHeight = minHeight
        self.content = content
    }

    var body: some View {
        HStack(spacing: gap) {
            content()
        }
        .padding(.vertical, Tokens.space[4])
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.borderSubtle).frame(height: 1)
        }
        .contentShape(Rectangle())
    }
}

/// One saved conversation: its `title` (first line) and `meta` (language, length), then its `time` and a chevron.
struct SessionRow: View {
    private let title: String
    private let meta: String
    private let time: String
    private let action: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.layoutDirection) private var direction

    init(title: String, meta: String, time: String, action: @escaping () -> Void) {
        self.title = title
        self.meta = meta
        self.time = time
        self.action = action
    }

    var body: some View {
        Button(action: { action() }, label: {
            RowFrame(gap: Tokens.space[3]) {
                VStack(alignment: .leading, spacing: Tokens.space[0]) {
                    Text(title)
                        .typeStyle(Typo.bodyMStrong)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(1)
                    Text(meta)
                        .typeStyle(Typo.caption)
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(time)
                    .typeStyle(Typo.caption)
                    .foregroundStyle(palette.textTertiary)
                Icon(forwardChevron(direction), size: 16)
                    .foregroundStyle(palette.textSecondary)
            }
        })
        .buttonStyle(StillButtonStyle())
    }
}

/// What a setting row shows at its trailing edge.
enum SettingAccessory {
    /// Nothing: a plain action (a destructive one with `danger`).
    case none
    /// The current choice and a chevron: the row opens the choices.
    case value(String)
    /// A switch: the whole row toggles; for a screen reader it is a toggle, on when the value is true.
    case toggle(Bool)
}

/// One line of Settings, 60 pt or more: `label` in Body/M (`me/text` with `danger`), then the accessory.
struct SettingRow: View {
    private let label: String
    private let accessory: SettingAccessory
    private let danger: Bool
    private let action: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.layoutDirection) private var direction

    init(label: String, accessory: SettingAccessory = .none, danger: Bool = false, action: @escaping () -> Void) {
        self.label = label
        self.accessory = accessory
        self.danger = danger
        self.action = action
    }

    var body: some View {
        Button(action: { action() }, label: {
            RowFrame(gap: Tokens.space[2], minHeight: 60) {
                Text(label)
                    .typeStyle(Typo.bodyM)
                    .foregroundStyle(danger ? palette.meText : palette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                switch accessory {
                case .none:
                    EmptyView()
                case .value(let value):
                    Text(value)
                        .typeStyle(Typo.bodyM)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                    Icon(forwardChevron(direction), size: 16)
                        .foregroundStyle(palette.textSecondary)
                case .toggle(let isOn):
                    ThemeSwitch(isOn: isOn)
                }
            }
        })
        .buttonStyle(StillButtonStyle())
        .accessibilityAddTraits(traits)
    }

    private var traits: AccessibilityTraits {
        if case .toggle(let isOn) = accessory {
            return isOn ? [.isToggle, .isSelected] : [.isToggle]
        }
        return []
    }
}

/// A language in a list: its `name`, then its own name `native` in `text/secondary` when given (the owner's list);
/// a check at the trailing edge when `selected`. Without `native` it is `Row/Language Native` (the guest's list,
/// each language under its own name).
struct LanguageRow: View {
    private let name: String
    private let native: String?
    private let selected: Bool
    private let action: () -> Void
    @Environment(\.palette) private var palette

    init(name: String, native: String? = nil, selected: Bool, action: @escaping () -> Void) {
        self.name = name
        self.native = native
        self.selected = selected
        self.action = action
    }

    var body: some View {
        Button(action: { action() }, label: {
            RowFrame(gap: Tokens.space[2], minHeight: 60) {
                Text(name)
                    .typeStyle(Typo.bodyMStrong)
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                if let native {
                    Text(native)
                        .typeStyle(Typo.bodyM)
                        .foregroundStyle(palette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if selected {
                    Icon("check", size: 20)
                        .foregroundStyle(palette.textPrimary)
                }
            }
        })
        .buttonStyle(StillButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The search box of History: 46 pt or more, `surface/sunken`, 12 pt corners; the search icon at the leading edge,
/// then the text in Body/M, or `placeholder` in `text/tertiary` while it is empty. A screen reader reads the
/// placeholder once, as the field's label.
struct SearchField: View {
    @Binding private var text: String
    private let placeholder: String
    @Environment(\.palette) private var palette

    init(text: Binding<String>, placeholder: String) {
        _text = text
        self.placeholder = placeholder
    }

    var body: some View {
        HStack(spacing: Tokens.space[2]) {
            Icon("search", size: 20)
                .foregroundStyle(palette.textSecondary)
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .typeStyle(Typo.bodyM)
                        .foregroundStyle(palette.textTertiary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
                TextField(text: $text, label: { EmptyView() })
                    .textFieldStyle(.plain)
                    .typeStyle(Typo.bodyM)
                    .foregroundStyle(palette.textPrimary)
                    .tint(palette.textPrimary)
                    .accessibilityLabel(placeholder)
            }
        }
        .padding(.horizontal, Tokens.space[3])
        .frame(maxWidth: .infinity, minHeight: 46)
        .background(RoundedRectangle(cornerRadius: Tokens.radius["12"] ?? 12).fill(palette.surfaceSunken))
    }
}

/// The top bar of an inner screen, 52 pt or more: the way back at the leading edge (the right in right-to-left),
/// the `title` centred in Title/M, and an optional `trailing` control (a 44 pt slot) at the trailing edge.
struct NavBar<Trailing: View>: View {
    private let title: String
    private let backLabel: String
    private let onBack: () -> Void
    private let trailing: Trailing
    @Environment(\.palette) private var palette
    @Environment(\.layoutDirection) private var direction

    init(title: String, backLabel: String, onBack: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.backLabel = backLabel
        self.onBack = onBack
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Tokens.space[1]) {
            IconButton(
                icon: direction == .rightToLeft ? "chevron-right" : "chevron-left", tonal: false, label: backLabel,
                action: onBack)
            Text(title)
                .typeStyle(Typo.titleM)
                .foregroundStyle(palette.textPrimary)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            // The slot keeps its width when it is empty, so the title stays centred.
            Color.clear
                .frame(width: 44, height: 44)
                .overlay { trailing }
        }
        .padding(.horizontal, Tokens.space[2])
        .frame(maxWidth: .infinity, minHeight: 52)
    }
}

extension NavBar where Trailing == EmptyView {
    init(title: String, backLabel: String, onBack: @escaping () -> Void) {
        self.init(title: title, backLabel: backLabel, onBack: onBack, trailing: { EmptyView() })
    }
}
