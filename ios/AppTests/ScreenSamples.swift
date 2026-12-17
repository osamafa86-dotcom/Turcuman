import Foundation
import Testing
@testable import Tercuman
import TercumanCore

// What the history, saved-conversation and settings tests draw and drive: fixed days in UTC, the conversations of
// frames 11 and 12, and a `ReplayController` over the fakes of `ConversationFakes.swift`.

enum ScreenSamples {
    /// The phone's time zone in these tests.
    static let zone = TimeZone(identifier: "UTC")!

    /// 2026-12-15 (a Tuesday) at `hour`:`minute` in `zone`, moved by `days`.
    static func date(days: Int = 0, _ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = DateComponents(calendar: calendar, year: 2026, month: 12, day: 15 + days, hour: hour, minute: minute)
        return calendar.date(from: day)!
    }

    /// "Now" in these tests: 2026-12-15 at 16:00.
    static let now = date(16, 0)

    /// The conversations of frame 11, newest first: two today, two yesterday, two on Sunday 13 December.
    static let frame11: [(start: Date, guest: Lang, title: String)] = [
        (date(14, 20), .tr, "مرحبا، البيت لسّا للإيجار؟"),
        (date(10, 5), .tr, "بكم الكيلو لو سمحت؟"),
        (date(days: -1, 17, 40), .tr, "أريد موعداً عند طبيب الأسنان"),
        (date(days: -1, 9, 15), .en, "وين أقرب صيدلية؟"),
        (date(days: -2, 12, 30), .en, "أحتاج فاتورة باسم الشركة"),
        (date(days: -2, 11, 2), .tr, "هل يشمل السعر الضريبة؟"),
    ]

    /// A store holding the conversations of frame 11 (each with its title as its one source line), oldest saved first;
    /// their ids in the order of `frame11`.
    @MainActor static func frame11Store() throws -> (store: SwiftDataHistoryStore, ids: [Int]) {
        let store = try SwiftDataHistoryStore.inMemory()
        var ids: [Int] = []
        for c in frame11.reversed() {
            ids.insert(
                try store.save(
                    id: nil, startedAt: c.start, pair: LanguagePair(mine: .ar, guest: c.guest),
                    exchanges: [SavedExchange(who: .me, source: c.title, target: "…")]),
                at: 0)
        }
        return (store, ids)
    }

    /// The five exchanges of frame 12 (the rent dialogue and the owner's question about the address).
    static let frame12: [SavedExchange] = savedRentDialogue + [
        SavedExchange(who: .me, source: "تمام، وين العنوان بالضبط؟", target: "Tamam, adres tam olarak nerede?"),
    ]

    /// Frame 12's conversation, begun today at 14:20.
    static func frame12Conversation(id: Int = 7) -> SavedConversation {
        SavedConversation(
            id: id, startedAt: date(14, 20), mine: .ar, guest: .tr, title: frame12[0].source, count: frame12.count)
    }
}

/// A `ReplayController`'s world: the session factory over `FakeTransport`s, one slot, a player over a fake sink, a
/// fake route and settings in memory.
@MainActor final class ReplayRig {
    let factory = TransportFactory()
    let scheduler = ClockScheduler()
    let slot = SessionSlot()
    let route = FakeRoute()
    let settings = MemorySettings()
    let player: PCMPlayer

    init() {
        player = PCMPlayer(sink: FakeSink(), scheduler: scheduler)
    }

    func controller(_ exchanges: [SavedExchange], pair: LanguagePair = savedArTr) -> ReplayController {
        let factory = factory
        let scheduler = scheduler
        return ReplayController(
            pair: pair, exchanges: exchanges,
            newSession: { hello, pair, initial in
                SessionClient(
                    newTransport: { factory.make("00000000-0000-4000-8000-000000000000") },
                    hello: hello, pair: pair, initial: initial, scheduler: scheduler)
            },
            slot: slot, player: player, route: route, settings: settings, scheduler: scheduler)
    }

    /// The `speak` messages sent on every connection so far, as JSON objects.
    var speaks: [[String: String]] {
        factory.made.flatMap(\.texts).compactMap { text in
            guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  object["type"] as? String == "speak" else { return nil }
            return object.compactMapValues { $0 as? String }
        }
    }

    /// The newest connection opens and the engine says `ready`.
    func online() throws {
        let t = try #require(factory.last)
        t.emit(.opened)
        t.emit(.text(readyText))
    }
}

/// A history store over another whose list, delete and delete-all can be made to fail, for the screens' rules on a
/// store that fails.
@MainActor final class BrokenHistoryStore: HistoryStore {
    struct Failure: Error {}

    let inner: any HistoryStore
    var failList = false
    var failDelete = false
    var failDeleteAll = false

    init(_ inner: any HistoryStore) {
        self.inner = inner
    }

    func list(query: String) throws -> [SavedConversation] {
        if failList { throw Failure() }
        return try inner.list(query: query)
    }

    func conversation(id: Int) throws -> SavedConversation? { try inner.conversation(id: id) }

    func exchanges(id: Int) throws -> [SavedExchange] { try inner.exchanges(id: id) }

    @discardableResult
    func save(id: Int?, startedAt: Date, pair: LanguagePair, exchanges: [SavedExchange]) throws -> Int {
        try inner.save(id: id, startedAt: startedAt, pair: pair, exchanges: exchanges)
    }

    func delete(id: Int) throws {
        if failDelete { throw Failure() }
        try inner.delete(id: id)
    }

    func deleteAll() throws {
        if failDeleteAll { throw Failure() }
        try inner.deleteAll()
    }
}
