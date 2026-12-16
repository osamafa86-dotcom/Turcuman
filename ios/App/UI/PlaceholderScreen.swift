import SwiftUI
import TercumanCore

/// An empty screen with a `NavBar` whose back button is named `a11y.back`, in the system setting's mode, right to left:
/// what `AppNavigation` pushes for history, a saved conversation and settings until their screens (Task 13) take its
/// place.
struct PlaceholderScreen: View {
    private let title: String
    private let strings: Strings
    private let onBack: () -> Void

    init(title: String, strings: Strings, onBack: @escaping () -> Void) {
        self.title = title
        self.strings = strings
        self.onBack = onBack
    }

    var body: some View {
        PlaceholderContent(title: title, backLabel: strings.get("a11y.back", .ar), onBack: onBack)
            .systemThemeScope()
    }
}

private struct PlaceholderContent: View {
    let title: String
    let backLabel: String
    let onBack: () -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            NavBar(title: title, backLabel: backLabel, onBack: onBack)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { palette.surfaceBase.ignoresSafeArea() }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
