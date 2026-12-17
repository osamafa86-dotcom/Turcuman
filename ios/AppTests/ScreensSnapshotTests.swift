import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// History, a saved conversation and Settings drawn full screen (402×874 pt, the status bar and the home indicator as
/// safe-area insets), right to left: each in the mode of its reference frame (`design/reference/ios/11.png`, `12.png`
/// light; `13.png` dark) and once in the other mode, where no frame exists (same layout, the other palette).
@MainActor
struct ScreensSnapshotTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    private func historyScreen() throws -> HistoryScreen {
        HistoryScreen(
            store: try ScreenSamples.frame11Store().store, strings: s, now: { ScreenSamples.now },
            timeZone: ScreenSamples.zone, onOpen: { _ in }, onBack: {})
    }

    private func savedScreen(_ controller: ReplayController) -> SavedConversationScreen {
        SavedConversationScreen(
            conversation: ScreenSamples.frame12Conversation(), exchanges: ScreenSamples.frame12, controller: controller,
            strings: s, now: { ScreenSamples.now }, timeZone: ScreenSamples.zone,
            onContinue: { _ in }, onBack: {}, copy: { _ in }, share: { _ in })
    }

    private func settingsScreen(_ open: (SettingsPanel) -> Void = { _ in }) throws -> SettingsScreen {
        let panel = SettingsPanel(settings: MemorySettings(), history: try SwiftDataHistoryStore.inMemory())
        open(panel)
        return SettingsScreen(panel: panel, strings: s, onBack: {})
    }

    /// Frame 11 (and Android A3): six conversations under today, yesterday and Sunday 13 December; each row its
    /// title, the guest language and the time, without the length the frame draws (I35).
    @Test func history() throws {
        for mode in [Mode.porcelain, .ink] {
            assertViewSnapshot("history", of: try historyScreen(), layout: .screen, mode: mode, direction: .rightToLeft)
        }
        // Large type: a row's title stays one line by design; headers, meta, times and chevrons stay whole.
        assertViewSnapshot(
            "history", of: try historyScreen(), layout: .screen, mode: .porcelain, direction: .rightToLeft,
            dynamicType: .xxxLarge)
    }

    /// Frame 12: the rent dialogue and the question about the address, begun today at 14:20; the bar's title is the
    /// day and the time, the line under it the two languages (no "و", no length: I36).
    @Test func saved() {
        let rig = ReplayRig()
        for mode in [Mode.porcelain, .ink] {
            assertViewSnapshot(
                "saved", of: savedScreen(rig.controller(ScreenSamples.frame12)), layout: .screen, mode: mode,
                direction: .rightToLeft)
        }
        // Large type: the bar's title and the two buttons stay whole; the lines scroll.
        assertViewSnapshot(
            "saved", of: savedScreen(rig.controller(ScreenSamples.frame12)), layout: .screen, mode: .porcelain,
            direction: .rightToLeft, dynamicType: .xxxLarge)
    }

    /// A replay asked for on the guest's line, sent, and lost to a dropped connection: that line's button in the
    /// guest's colour, and the offline caption above the buttons.
    @Test func savedOffline() throws {
        let rig = ReplayRig()
        let controller = rig.controller(ScreenSamples.frame12)
        controller.replay(line: 1)
        try rig.online()
        try #require(rig.factory.last).emit(.failed(httpStatus: nil))
        #expect(controller.ui.caption == .offline)
        #expect(controller.ui.waiting == 1)
        assertViewSnapshot("saved_offline", of: savedScreen(controller), layout: .screen, mode: .porcelain, direction: .rightToLeft)
    }

    /// Frame 13: the default settings (speaking on, calm, normal, automatic, saving on).
    @Test func settings() throws {
        for mode in [Mode.ink, .porcelain] {
            assertViewSnapshot("settings", of: try settingsScreen(), layout: .screen, mode: mode, direction: .rightToLeft)
        }
        assertViewSnapshot(
            "settings", of: try settingsScreen(), layout: .screen, mode: .ink, direction: .rightToLeft, dynamicType: .xxxLarge)
    }

    /// The voice's choices in their sheet (the chosen one checked), and the delete-all question.
    @Test func settingsSheets() throws {
        assertViewSnapshot(
            "settings_voice", of: try settingsScreen { $0.choosing = .voice }, layout: .screen, mode: .ink,
            direction: .rightToLeft)
        assertViewSnapshot(
            "settings_voice", of: try settingsScreen { $0.choosing = .voice }, layout: .screen, mode: .ink,
            direction: .rightToLeft, dynamicType: .xxxLarge)
        assertViewSnapshot(
            "settings_delete_all", of: try settingsScreen { $0.askDeleteAll() }, layout: .screen, mode: .ink,
            direction: .rightToLeft)
    }
}
