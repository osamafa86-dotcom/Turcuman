import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// Figma `Segmented` (6:68): drawn in both modes with either choice, and at `.xxxLarge`; for a screen reader each
/// segment is a button with the selected trait on the chosen one, and choosing one reports its value.
@MainActor
@Suite(.serialized)
struct SegmentedTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    private func control(_ selection: ListenMode, onSelect: @escaping (ListenMode) -> Void = { _ in }) -> Segmented<ListenMode> {
        Segmented(
            options: [
                SegmentedOption(value: .auto, label: s.get("settings.mode.auto", .ar)),
                SegmentedOption(value: .ptt, label: s.get("settings.mode.ptt", .ar)),
            ],
            selection: selection, onSelect: onSelect)
    }

    private func sample() -> some View {
        VStack(spacing: 16) {
            control(.auto)
            control(.ptt)
        }
        .padding(24)
    }

    @Test func segmented() {
        for mode in Mode.allCases {
            assertViewSnapshot("segmented", of: sample(), mode: mode, direction: .rightToLeft)
        }
        assertViewSnapshot("segmented", of: sample(), mode: .ink, direction: .rightToLeft, dynamicType: .xxxLarge)
    }

    @Test func eachSegmentIsAButtonAndTheChosenOneIsSelected() async throws {
        var chosen: [ListenMode] = []
        let host = ScreenHost(
            ThemeScope(.ink) {
                control(.auto, onSelect: { chosen.append($0) }).environment(\.layoutDirection, .rightToLeft)
            })
        defer { host.close() }
        await host.settle()
        let auto = try #require(host.button(s.get("settings.mode.auto", .ar)), "\(host.elements())")
        let ptt = try #require(host.button(s.get("settings.mode.ptt", .ar)))
        #expect(auto.isSelected)
        #expect(!ptt.isSelected)
        #expect(auto.frame.height >= 44 && ptt.frame.height >= 44, "44 pt targets: \(auto.frame), \(ptt.frame)")
        #expect(auto.frame.minX > ptt.frame.minX, "the first choice is at the leading edge, the right")
        #expect(ptt.activate())
        #expect(chosen == [.ptt])
    }
}
