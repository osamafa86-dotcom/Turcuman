import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// Welcome and the microphone screen drawn full screen, each compared by eye with its reference frame of
/// design/reference/ios/ (01, 02) and the Android golden of the same name.
@MainActor
struct OnboardingSnapshotTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    /// Frame 01 (Figma 14:870): always Ink below and Porcelain above, whatever the system setting.
    @Test func welcome() {
        assertViewSnapshot("welcome", of: WelcomeScreen(strings: s, onStart: {}), layout: .screen, mode: .ink)
    }

    /// A small screen (375×667) at the largest text size the app allows: Start on the screen and whole, the text above
    /// it scrolled, the Latin wordmark inside its part.
    @Test func welcomeSmallLargeType() {
        assertViewSnapshot(
            "welcome_small_large_type", of: WelcomeScreen(strings: s, onStart: {}), layout: .smallScreen, mode: .ink,
            dynamicType: .accessibility3)
    }

    /// Frame 02 (Figma 14:942): after Welcome, light system setting: the main button asks, "not now" under it.
    @Test func microphone() {
        assertViewSnapshot("microphone", of: microphone(inPlace: false), layout: .screen, mode: .porcelain)
    }

    /// In the conversation's place, dark system setting (no frame: the same layout in Ink tokens): the history and
    /// settings buttons at the top, no "not now".
    @Test func microphoneInPlaceDark() {
        assertViewSnapshot("microphone_in_place_dark", of: microphone(inPlace: true), layout: .screen, mode: .ink)
    }

    private func microphone(inPlace: Bool) -> MicPermissionScreen {
        MicPermissionScreen(
            strings: s, inPlace: inPlace, action: .allow, onMain: {}, onLater: {}, onOpenHistory: {}, onOpenSettings: {})
    }
}
