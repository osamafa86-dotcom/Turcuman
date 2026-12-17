import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// Settings hosted in a window and driven through the screen reader's elements: each row writes its value through
/// the settings store (`UserDefaults`), the choices open in a sheet, and deleting all asks first.
@MainActor
@Suite(.serialized)
struct SettingsScreenTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    private func text(_ key: String) -> String { s.get(key, .ar) }

    private func button(startingWith label: String, in host: Hosted<SettingsScreen>) -> A11yElement? {
        host.elements().first { $0.isButton && $0.label.hasPrefix(label) }
    }

    @Test func eachRowWritesItsValueThroughTheSettingsStore() async throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let settings = SettingsStore(defaults: scratch.defaults)
        #expect(settings.current == Settings(), "the defaults: speak, a calm man, normal, automatic, saving")
        let host = Hosted(
            SettingsScreen(settings: settings, history: try SwiftDataHistoryStore.inMemory(), strings: s, onBack: {}))
        defer { host.close() }
        await host.settle()

        #expect(try #require(host.button(text("settings.speak")), "\(host.elements())").activate())
        #expect(settings.current.speak == false)

        let voice = try #require(button(startingWith: text("settings.voiceKind"), in: host))
        #expect(voice.label.contains(text("settings.voice.manCalm")))
        #expect(voice.activate())
        await host.settle()
        let rows = ["settings.voice.womanCalm", "settings.voice.womanClear", "settings.voice.manCalm", "settings.voice.manClear"]
        let shown = host.elements().filter { $0.isButton }.map(\.label).filter { l in rows.contains { text($0) == l } }
        #expect(shown == rows.map(text), "the four, in order: \(host.elements())")
        #expect(try #require(host.button(text("settings.voice.manCalm")), "\(host.elements())").isSelected)
        let clear = try #require(host.button(text("settings.voice.womanClear")))
        #expect(!clear.isSelected)
        #expect(clear.activate())
        await host.settle()
        #expect(settings.current.voice == .womanClear)
        #expect(try #require(host.button(text("settings.voice.manCalm")), "the list stays open").activate())
        await host.settle()
        #expect(settings.current.voice == .manCalm)
        #expect(try #require(host.button(text("settings.voice.womanClear")), "the list stays open").activate())
        await host.settle()
        #expect(settings.current.voice == .womanClear)
        // The list is closed by its close control; the row shows the voice chosen last.
        let sheet = try #require(host.tree().first { $0.isContainer && $0.identifier == "sheet" }, "\(host.tree())")
        #expect(sheet.perform(text("a11y.close")))
        await host.settle()
        #expect(host.button(text("settings.voice.manCalm")) == nil, "the sheet closed")
        #expect(try #require(button(startingWith: text("settings.voiceKind"), in: host)).label
            .contains(text("settings.voice.womanClear")))

        #expect(try #require(button(startingWith: text("settings.rate"), in: host)).activate())
        await host.settle()
        #expect(try #require(host.button(text("settings.rate.normal"))).isSelected)
        #expect(try #require(host.button(text("settings.rate.fast"))).activate())
        await host.settle()
        #expect(settings.current.rate == 1.15)
        #expect(try #require(button(startingWith: text("settings.rate"), in: host)).activate())
        await host.settle()
        #expect(try #require(host.button(text("settings.rate.slow"))).activate())
        await host.settle()
        #expect(settings.current.rate == 0.85)

        #expect(try #require(host.button(text("settings.mode.auto"))).isSelected)
        #expect(try #require(host.button(text("settings.mode.ptt"))).activate())
        await host.settle()
        #expect(settings.current.mode == .ptt)
        #expect(try #require(host.button(text("settings.mode.ptt"))).isSelected)
        #expect(try #require(host.button(text("settings.mode.auto"))).isSelected == false)

        #expect(try #require(host.button(text("settings.save"))).activate())
        #expect(settings.current.saveHistory == false)

        let reread = SettingsStore(defaults: scratch.defaults).current
        #expect(reread == Settings(speak: false, voice: .womanClear, rate: 0.85, mode: .ptt, saveHistory: false))
    }

    @Test func choosingAVoicePlaysTheSampleAndKeepsTheList() async throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let settings = SettingsStore(defaults: scratch.defaults)
        let played = PlayCount()
        let host = Hosted(
            SettingsScreen(
                settings: settings, history: try SwiftDataHistoryStore.inMemory(), strings: s, onBack: {},
                playSample: { played.count += 1 }))
        defer { host.close() }
        await host.settle()

        #expect(try #require(button(startingWith: text("settings.voiceKind"), in: host)).activate())
        await host.settle()
        #expect(played.count == 0, "opening the list plays nothing")
        let rows = ["settings.voice.womanCalm", "settings.voice.womanClear", "settings.voice.manCalm", "settings.voice.manClear"]
        for _ in 1...2 {
            #expect(try #require(host.button(text("settings.voice.womanClear")), "\(host.elements())").activate())
            await host.settle()
            #expect(settings.current.voice == .womanClear)
            let shown = host.elements().filter { $0.isButton }.map(\.label).filter { l in rows.contains { text($0) == l } }
            #expect(shown == rows.map(text), "the four rows are still shown")
            #expect(try #require(host.button(text("settings.voice.womanClear"))).isSelected)
            #expect(try #require(host.button(text("settings.voice.manCalm"))).isSelected == false)
        }
        #expect(played.count == 2, "the voice already chosen plays the sample again")
    }

    @Test func choosingARateClosesTheSheetAndPlaysNoSample() async throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let played = PlayCount()
        let host = Hosted(
            SettingsScreen(
                settings: SettingsStore(defaults: scratch.defaults), history: try SwiftDataHistoryStore.inMemory(),
                strings: s, onBack: {}, playSample: { played.count += 1 }))
        defer { host.close() }
        await host.settle()
        #expect(try #require(button(startingWith: text("settings.rate"), in: host)).activate())
        await host.settle()
        #expect(try #require(host.button(text("settings.rate.fast"))).activate())
        await host.settle()
        #expect(host.button(text("settings.rate.slow")) == nil, "the sheet closed")
        #expect(played.count == 0)
    }

    @Test func deleteAllAsksFirstAndDeletesOnlyOnConfirmation() async throws {
        let (store, _) = try ScreenSamples.frame11Store()
        let host = Hosted(SettingsScreen(settings: MemorySettings(), history: store, strings: s, onBack: {}))
        defer { host.close() }
        await host.settle()
        let deleteAll = try #require(host.button(text("settings.deleteAll")), "\(host.elements())")

        #expect(deleteAll.activate())
        await host.settle()
        #expect(host.element(text("settings.deleteAll.title")) != nil, "\(host.elements())")
        #expect(host.element(text("settings.deleteAll.body")) != nil)
        #expect(try store.list(query: "").count == 6, "asking deletes nothing")
        #expect(try #require(host.button(text("settings.deleteAll.cancel"))).activate())
        await host.settle()
        #expect(host.element(text("settings.deleteAll.title")) == nil)
        #expect(try store.list(query: "").count == 6)

        #expect(try #require(host.button(text("settings.deleteAll"))).activate())
        await host.settle()
        #expect(try #require(host.button(text("settings.deleteAll.confirm"))).activate())
        await host.settle()
        #expect(try store.list(query: "") == [])
        #expect(host.element(text("settings.deleteAll.title")) == nil)
    }

    @Test func aDeleteAllThatFailsLeavesTheQuestionOpenAndDeletesNothing() async throws {
        let store = BrokenHistoryStore(try ScreenSamples.frame11Store().store)
        store.failDeleteAll = true
        let host = Hosted(SettingsScreen(settings: MemorySettings(), history: store, strings: s, onBack: {}))
        defer { host.close() }
        await host.settle()
        #expect(try #require(host.button(text("settings.deleteAll")), "\(host.elements())").activate())
        await host.settle()
        #expect(try #require(host.button(text("settings.deleteAll.confirm"))).activate())
        await host.settle()
        #expect(host.element(text("settings.deleteAll.title")) != nil, "the question stays open")
        #expect(host.button(text("settings.deleteAll.confirm")) != nil)
        #expect(try store.list(query: "").count == 6)
    }

    @Test func theWayBackCallsBackAndTheModeIsTwoSegmentsUnderItsLabel() async throws {
        var backs = 0
        let host = Hosted(
            SettingsScreen(
                settings: MemorySettings(), history: try SwiftDataHistoryStore.inMemory(), strings: s,
                onBack: { backs += 1 }))
        defer { host.close() }
        await host.settle()
        let labels = host.elements().map(\.label)
        let mode = try #require(labels.firstIndex(of: text("settings.mode")), "\(labels)")
        #expect(Array(labels[mode...].prefix(4)) == [
            text("settings.mode"), text("settings.mode.auto"), text("settings.mode.ptt"), text("settings.mode.hint"),
        ])
        #expect(host.elements().filter(\.isHeader).map(\.label) == [
            text("settings.title"), text("settings.voice"), text("settings.listening"), text("settings.conversations"),
        ])
        #expect(try #require(host.button(text("a11y.back"))).activate())
        #expect(backs == 1)
    }
}

/// How often the sample was asked for.
@MainActor private final class PlayCount {
    var count = 0
}
