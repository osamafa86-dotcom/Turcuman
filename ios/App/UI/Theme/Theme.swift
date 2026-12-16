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
