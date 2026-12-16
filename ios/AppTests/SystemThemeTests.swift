import SwiftUI
import Testing
import UIKit
@testable import Tercuman

/// `systemThemeScope()` hosted in a window of the app's scene whose appearance is set the way the system sets it
/// (`overrideUserInterfaceStyle`), so the colour scheme it reads is the one UIKit gives, not one the test injects.
@MainActor
struct SystemThemeTests {
    @Test func aLightSystemAppearanceGivesPorcelain() async throws {
        let seen = try await themeSeen(under: .light)
        #expect(seen.mode == .porcelain)
        #expect(seen.surfaceBase == Palette.of(.porcelain).surfaceBase)
        #expect(seen.colorScheme == .light)
    }

    @Test func aDarkSystemAppearanceGivesInk() async throws {
        let seen = try await themeSeen(under: .dark)
        #expect(seen.mode == .ink)
        #expect(seen.surfaceBase == Palette.of(.ink).surfaceBase)
        #expect(seen.colorScheme == .dark)
    }

    /// What a view inside `systemThemeScope()` reads from its environment, in a window with the system appearance
    /// `style`.
    private func themeSeen(under style: UIUserInterfaceStyle) async throws -> SeenTheme {
        let seen = SeenTheme()
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "the hosted tests run in the app, which has a window scene")
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: ThemeProbe(seen: seen).systemThemeScope())
        window.isHidden = false
        defer { window.isHidden = true }
        var waited = 0
        while seen.mode == nil && waited < 100 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
            waited += 1
        }
        try #require(seen.mode != nil, "the probe was never drawn")
        return seen
    }
}

@MainActor
private final class SeenTheme {
    var mode: Mode?
    var surfaceBase: Color?
    var colorScheme: ColorScheme?
}

private struct ThemeProbe: View {
    let seen: SeenTheme
    @Environment(\.mode) private var mode
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Color.clear
            .frame(width: 10, height: 10)
            .onAppear {
                seen.mode = mode
                seen.surfaceBase = palette.surfaceBase
                seen.colorScheme = colorScheme
            }
    }
}
