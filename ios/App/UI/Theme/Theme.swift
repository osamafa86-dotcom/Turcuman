import SwiftUI

private struct PaletteKey: EnvironmentKey {
    static var defaultValue: Palette { .of(.porcelain) }
}

private struct ModeKey: EnvironmentKey {
    static var defaultValue: Mode { .porcelain }
}

extension EnvironmentValues {
    /// The palette of the nearest `ThemeScope`.
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }

    /// The mode of the nearest `ThemeScope`.
    var mode: Mode {
        get { self[ModeKey.self] }
        set { self[ModeKey.self] = newValue }
    }
}

/// Gives `content` the mode and palette of `mode`. Inside the conversation each half sets its own mode (owner Ink,
/// guest Porcelain); a screen outside it passes the mode of the system setting. Controls the system draws follow
/// the same mode through the colour scheme.
struct ThemeScope<Content: View>: View {
    private let mode: Mode
    private let content: Content

    init(_ mode: Mode, @ViewBuilder content: () -> Content) {
        self.mode = mode
        self.content = content()
    }

    var body: some View {
        content
            .environment(\.mode, mode)
            .environment(\.palette, .of(mode))
            .environment(\.colorScheme, mode == .ink ? .dark : .light)
    }
}

extension Mode {
    /// The mode of a screen outside the conversation for the system's colour scheme: light is Porcelain, dark is Ink.
    init(systemColorScheme: ColorScheme) {
        self = systemColorScheme == .dark ? .ink : .porcelain
    }
}

extension View {
    /// The theme of a screen outside the conversation: a `ThemeScope` in the mode of the system appearance, which
    /// follows the appearance as it changes. Apply it at the root of the screen, where `colorScheme` is still the
    /// system's: inside another `ThemeScope` it would follow that scope's mode instead.
    func systemThemeScope() -> some View {
        modifier(SystemThemeScope())
    }
}

private struct SystemThemeScope: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        ThemeScope(Mode(systemColorScheme: colorScheme)) { content }
    }
}
