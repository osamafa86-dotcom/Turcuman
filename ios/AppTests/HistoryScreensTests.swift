import Foundation
import Observation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// The history list and a saved conversation hosted in a window and driven through the screen reader's elements;
/// the swipe gesture itself is a UI test's (it calls the same `HistoryList.delete` as the screen reader's action).
@MainActor
@Suite(.serialized)
struct HistoryScreenTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    private func screen(_ store: any HistoryStore, opened: OpenLog = OpenLog()) -> HistoryScreen {
        HistoryScreen(
            store: store, strings: s, now: { ScreenSamples.now }, timeZone: ScreenSamples.zone,
            onOpen: { opened.ids.append($0) }, onBack: { opened.backs += 1 })
    }

    private func row(_ title: String, in host: ScreenHost<HistoryScreen>) -> ScreenElement? {
        host.elements().first { $0.isButton && $0.label.contains(title) }
    }

    @Test func theRowsAreUnderTheirDayHeadersAndEachOpensItsConversation() async throws {
        let (store, ids) = try ScreenSamples.frame11Store()
        let opened = OpenLog()
        let host = ScreenHost(screen(store, opened: opened))
        defer { host.close() }
        await host.settle()
        let headers = host.elements().filter(\.isHeader).map(\.label)
        #expect(headers == [s.get("history.title", .ar), "اليوم", "أمس", "الأحد 13 ديسمبر"], "\(host.elements())")
        for (index, sample) in ScreenSamples.frame11.enumerated().prefix(4) {
            opened.ids = []
            let element = try #require(row(sample.title, in: host), "\(host.elements())")
            #expect(element.activate())
            #expect(opened.ids == [ids[index]])
        }
        let first = try #require(row(ScreenSamples.frame11[0].title, in: host))
        #expect(first.label.contains("14:20"))
        #expect(first.label.contains("التركية"))
        #expect(!first.label.contains("دقيقة"), "no length is drawn (I35)")
    }

    @Test func theScreenReadersDeleteActionDeletesTheRowAndADayWithNoRowLeftLosesItsHeader() async throws {
        let (store, ids) = try ScreenSamples.frame11Store()
        let host = ScreenHost(screen(store))
        defer { host.close() }
        await host.settle()
        let delete = s.get("a11y.delete", .ar)
        for index in [2, 3] {
            let element = try #require(row(ScreenSamples.frame11[index].title, in: host), "\(host.elements())")
            #expect(element.actionNames.filter { $0 == delete }.count == 1, "\(element.actionNames)")
            #expect(element.perform(delete))
            await host.settle()
            #expect(try store.conversation(id: ids[index]) == nil)
            #expect(row(ScreenSamples.frame11[index].title, in: host) == nil)
        }
        #expect(host.element("أمس") == nil, "yesterday has no row left")
        #expect(host.element("اليوم") != nil)
        #expect(try store.list(query: "").map(\.id) == [ids[0], ids[1], ids[4], ids[5]])
    }

    @Test func theSwipeActionsDeleteDeletesTheConversationAndListsAgain() throws {
        let (store, ids) = try ScreenSamples.frame11Store()
        let list = HistoryList(store: store, strings: s, now: { ScreenSamples.now }, timeZone: ScreenSamples.zone)
        #expect(list.sections.map(\.header) == ["اليوم", "أمس", "الأحد 13 ديسمبر"])
        list.delete(ids[4])
        list.delete(ids[5])
        #expect(list.sections.map(\.header) == ["اليوم", "أمس"])
        #expect(try store.list(query: "").count == 4)
    }

    @Test func theQueryListsOnlyTheConversationsThatMatch() throws {
        let store = try SwiftDataHistoryStore.inMemory()
        let rent = try store.save(
            id: nil, startedAt: ScreenSamples.date(14, 20), pair: savedArTr, exchanges: savedRentDialogue)
        try store.save(
            id: nil, startedAt: ScreenSamples.date(10, 5), pair: savedArTr,
            exchanges: [SavedExchange(who: .me, source: "بكم الكيلو لو سمحت؟", target: "Kilosu ne kadar?")])
        let list = HistoryList(store: store, strings: s, now: { ScreenSamples.now }, timeZone: ScreenSamples.zone)
        #expect(list.sections.flatMap(\.rows).count == 2)
        list.query = "KİRALIK"
        list.reload()
        #expect(list.sections.flatMap(\.rows).map(\.id) == [rent])
        list.query = ""
        list.reload()
        #expect(list.sections.flatMap(\.rows).count == 2)
    }

    // MARK: - A store that fails changes nothing on the screen

    @Test func aListReadThatFailsKeepsTheRowsAlreadyShown() async throws {
        let store = BrokenHistoryStore(try ScreenSamples.frame11Store().store)
        let list = HistoryList(store: store, strings: s, now: { ScreenSamples.now }, timeZone: ScreenSamples.zone)
        let host = ScreenHost(HistoryScreen(list: list, strings: s, onOpen: { _ in }, onBack: {}))
        defer { host.close() }
        await host.settle()
        #expect(row(ScreenSamples.frame11[0].title, in: host) != nil, "\(host.elements())")
        store.failList = true
        list.query = "KİRALIK"
        list.reload()
        await host.settle()
        #expect(list.sections.flatMap(\.rows).count == 6)
        for sample in ScreenSamples.frame11.prefix(4) {
            #expect(row(sample.title, in: host) != nil, "\(sample.title)")
        }
        // Nothing read yet: the screen is empty until a read works.
        let fresh = HistoryList(store: store, strings: s, now: { ScreenSamples.now }, timeZone: ScreenSamples.zone)
        #expect(fresh.sections.isEmpty)
        store.failList = false
        fresh.reload()
        #expect(fresh.sections.flatMap(\.rows).count == 6)
    }

    @Test func aDeleteThatFailsLeavesTheRow() async throws {
        let (inner, ids) = try ScreenSamples.frame11Store()
        let store = BrokenHistoryStore(inner)
        store.failDelete = true
        let host = ScreenHost(screen(store))
        defer { host.close() }
        await host.settle()
        let title = ScreenSamples.frame11[2].title
        let element = try #require(row(title, in: host), "\(host.elements())")
        #expect(element.perform(s.get("a11y.delete", .ar)))
        await host.settle()
        #expect(row(title, in: host) != nil, "the row stays")
        #expect(host.element("أمس") != nil)
        #expect(try store.conversation(id: ids[2]) != nil)
    }

    @Test func anEmptyHistoryShowsTheWayBackTheTitleAndTheSearchFieldOnly() async throws {
        let opened = OpenLog()
        let host = ScreenHost(screen(try SwiftDataHistoryStore.inMemory(), opened: opened))
        defer { host.close() }
        await host.settle()
        let labels = host.elements().map(\.label)
        #expect(labels == [s.get("a11y.back", .ar), s.get("history.title", .ar), s.get("history.search", .ar)])
        #expect(try #require(host.button(s.get("a11y.back", .ar))).activate())
        #expect(opened.backs == 1)
    }
}

/// What the history screen's closures were called with.
@MainActor private final class OpenLog {
    var ids: [Int] = []
    var backs = 0
}

/// A saved conversation hosted in a window, with its `ReplayController` over fakes.
@MainActor
@Suite(.serialized)
struct SavedConversationScreenTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    private func screen(
        _ controller: ReplayController, exchanges: [SavedExchange] = ScreenSamples.frame12, log: SavedLog
    ) -> SavedConversationScreen {
        SavedConversationScreen(
            conversation: ScreenSamples.frame12Conversation(), exchanges: exchanges, controller: controller,
            strings: s, now: { ScreenSamples.now }, timeZone: ScreenSamples.zone,
            onContinue: { log.continued.append($0) }, onBack: { log.backs += 1 },
            copy: { log.copied.append($0) }, share: { log.shared.append($0) })
    }

    private var replayLabel: String { s.get("a11y.replay", .ar) }

    @Test func theBarSaysTheDayAndTimeAndTheLineUnderItTheTwoLanguages() async throws {
        let rig = ReplayRig()
        let host = ScreenHost(screen(rig.controller(ScreenSamples.frame12), log: SavedLog()))
        defer { host.close() }
        await host.settle()
        let title = try #require(host.element("اليوم · 14:20"), "\(host.elements())")
        #expect(title.isHeader)
        #expect(host.element("العربية · التركية") != nil)
        #expect(host.button(s.get("a11y.share", .ar)) != nil)
        #expect(host.button(s.get("a11y.back", .ar)) != nil)
        // Each line says its speaker, then the Arabic text and the other language's.
        let me = s.get("a11y.speaker.me", .ar)
        let them = s.get("a11y.speaker.guest", .ar)
        #expect(host.element("\(me), مرحبا، البيت لسّا للإيجار؟, Merhaba, ev hâlâ kiralık mı?") != nil)
        #expect(
            host.element("\(them), نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر., Evet, hâlâ kiralık. Aylık yirmi beş bin lira.")
                != nil, "\(host.elements())")
    }

    @Test func aReplayTapSpeaksTheStoredTranslationInItsLanguage() async throws {
        let rig = ReplayRig()
        let host = ScreenHost(screen(rig.controller(ScreenSamples.frame12), log: SavedLog()))
        defer { host.close() }
        await host.settle()
        let buttons = host.elements().filter { $0.isButton && $0.label == replayLabel }
        try #require(buttons.count == 5, "\(host.elements())")
        #expect(buttons[0].activate())
        #expect(rig.factory.made.count == 1)
        try rig.online()
        #expect(rig.speaks == [["type": "speak", "id": "r1", "text": "Merhaba, ev hâlâ kiralık mı?", "lang": "tr"]])
        #expect(buttons[1].activate())
        #expect(rig.speaks.last == [
            "type": "speak", "id": "r2", "text": "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.", "lang": "ar",
        ])
    }

    /// A line without translation has no replay button; a translation of 2001 UTF-16 units has it disabled, one of
    /// 2000 enabled. Each long line is drawn on its own: one of them fills more than the window.
    @Test(arguments: [(2001, false), (2000, true)])
    func aLineWithoutTranslationHasNoReplayAndOneTooLongHasItDisabled(length: Int, enabled: Bool) async throws {
        let rig = ReplayRig()
        let exchanges = [
            SavedExchange(who: .me, source: "مرحبا", target: ""),
            SavedExchange(who: .me, source: "طويل", target: String(repeating: "a", count: length)),
        ]
        let host = ScreenHost(screen(rig.controller(exchanges), exchanges: exchanges, log: SavedLog()))
        defer { host.close() }
        await host.settle()
        let buttons = host.elements().filter { $0.isButton && $0.label == replayLabel }
        #expect(buttons.map(\.isEnabled) == [enabled], "\(host.elements().map(\.label.count))")
    }

    @Test func anEndedConnectionWhileAReplayWaitsShowsTheEndedCaption() async throws {
        let rig = ReplayRig()
        let host = ScreenHost(screen(rig.controller(ScreenSamples.frame12), log: SavedLog()))
        defer { host.close() }
        await host.settle()
        #expect(host.element(s.get("status.ended", .ar)) == nil)
        #expect(try #require(host.elements().first { $0.label == replayLabel }).activate())
        try #require(rig.factory.last).emit(.closed(code: 4401))
        await host.settle()
        #expect(host.element(s.get("status.ended", .ar)) != nil, "\(host.elements())")
    }

    @Test func copyAndShareGetTheStoredTextAndContinueGetsTheId() async throws {
        let rig = ReplayRig()
        let log = SavedLog()
        let host = ScreenHost(screen(rig.controller(ScreenSamples.frame12), log: log))
        defer { host.close() }
        await host.settle()
        #expect(try #require(host.button(s.get("saved.copy", .ar))).activate())
        #expect(try #require(host.button(s.get("a11y.share", .ar))).activate())
        let text = savedCopyText(ScreenSamples.frame12)
        #expect(text.hasPrefix("مرحبا، البيت لسّا للإيجار؟\nMerhaba, ev hâlâ kiralık mı?\n\n"))
        #expect(log.copied == [text])
        #expect(log.shared == [text])
        #expect(try #require(host.button(s.get("saved.continue", .ar))).activate())
        #expect(log.continued == [7])
    }

    /// Back, continue and the screen going away (a swipe back pops it without either closure) each close the replay
    /// session: `bye`, the connection closed, and a later tap opens nothing.
    @Test(arguments: [SavedExit.back, .continued, .removed])
    func everyWayOutShutsTheReplayDown(_ exit: SavedExit) async throws {
        let rig = ReplayRig()
        let shown = SavedShown()
        let log = SavedLog()
        let controller = rig.controller(ScreenSamples.frame12)
        let made = screen(controller, log: log)
        let host = ScreenHost(SavedHarness(shown: shown, screen: made))
        defer { host.close() }
        await host.settle()
        #expect(try #require(host.elements().first { $0.label == replayLabel }).activate())
        try rig.online()
        let transport = try #require(rig.factory.last)
        #expect(!transport.closed)
        switch exit {
        case .back:
            #expect(try #require(host.button(s.get("a11y.back", .ar))).activate())
            #expect(log.backs == 1)
        case .continued:
            #expect(try #require(host.button(s.get("saved.continue", .ar))).activate())
            #expect(log.continued == [7])
        case .removed:
            shown.on = false
            await host.settle()
        }
        #expect(transport.types.last == "bye")
        #expect(transport.closed)
        // Ruling I50: a replay asked after leaving opens a session again (a disappear that was no exit must not
        // silence the screen); the closed one stays closed.
        controller.replay(line: 0)
        #expect(rig.factory.made.count == 2)
        #expect(transport.types.filter { $0 == "speak" }.count == 1)
    }

    /// The screen's state goes away without the screen being told (its scene ends): the controller it followed is shut
    /// down when the mirror is discarded; a mirror SwiftUI made and dropped without showing it shuts nothing down.
    @Test func aDiscardedMirrorShutsItsControllerDown() throws {
        let rig = ReplayRig()
        let controller = rig.controller(ScreenSamples.frame12)
        do {
            _ = SavedReplay(ui: controller.ui)
        }
        controller.replay(line: 0)
        try rig.online()
        let transport = try #require(rig.factory.last)
        #expect(!transport.closed, "an unattached mirror leaves the controller alone")
        do {
            let mirror = SavedReplay(ui: controller.ui)
            mirror.attach(controller)
            controller.replay(line: 1)
            #expect(mirror.ui == controller.ui, "an attached mirror follows its controller")
            #expect(mirror.ui.waiting == 1)
        }
        #expect(transport.types.last == "bye")
        #expect(transport.closed)
    }
}

extension SavedConversationScreenTests {
    /// A copy of the screen's value made later with another controller (a navigation destination built again) does
    /// not take over: the mirror keeps the controller it was first attached to, and the other one stays inert.
    @Test func theFirstControllerAttachedStaysTheScreens() throws {
        let rig = ReplayRig()
        let first = rig.controller(ScreenSamples.frame12)
        let second = rig.controller(ScreenSamples.frame12)
        let mirror = SavedReplay(ui: first.ui)
        mirror.attach(first)
        mirror.attach(second)
        mirror.replay(line: 0)
        #expect(first.ui.waiting == 0)
        #expect(second.ui.waiting == nil)
        #expect(mirror.ui == first.ui)
        #expect(rig.factory.made.count == 1)
        mirror.shutDown()
        #expect(try #require(rig.factory.last).closed)
    }
}

enum SavedExit: CaseIterable, Sendable {
    case back, continued, removed
}

/// What the saved screen's closures were called with.
@MainActor private final class SavedLog {
    var continued: [Int] = []
    var backs = 0
    var copied: [String] = []
    var shared: [String] = []
}

/// Whether the harness shows the saved screen; set to false as the router does when it pops it.
@MainActor @Observable private final class SavedShown {
    var on = true
}

/// The saved screen as a pushed screen is: shown until the router (here `shown`) takes it away, by back, by continue
/// (as the router does) or by itself (a swipe back).
private struct SavedHarness: View {
    let shown: SavedShown
    let screen: SavedConversationScreen

    var body: some View {
        if shown.on {
            screen
        } else {
            Color.clear
        }
    }
}
