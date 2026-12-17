import Foundation
import Testing
@testable import TercumanCore

private let arTr = LanguagePair(mine: .ar, guest: .tr)
private let arEn = LanguagePair(mine: .ar, guest: .en)

private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

@MainActor @Suite struct MemoryHistoryStoreTests {
    @Test func saveWithNoIdInsertsAndReturnsANewIdSaveWithAnIdReplacesThatConversation() throws {
        let store = MemoryHistoryStore()
        let a = try store.save(id: nil, startedAt: date(10), pair: arTr, exchanges: [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
        let b = try store.save(id: nil, startedAt: date(20), pair: arEn, exchanges: [SavedExchange(who: .guest, source: "Hi", target: "أهلا")])
        #expect(a != b)
        let replaced = try store.save(
            id: a, startedAt: date(10), pair: arTr,
            exchanges: [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba"), SavedExchange(who: .guest, source: "Evet", target: "نعم")]
        )
        #expect(replaced == a)
        #expect(try store.conversation(id: a) == SavedConversation(id: a, startedAt: date(10), mine: .ar, guest: .tr, title: "مرحبا", count: 2))
        #expect(try store.exchanges(id: a).map(\.source) == ["مرحبا", "Evet"])
        #expect(try store.list(query: "").map(\.id) == [b, a], "newest first")
    }

    @Test func aSaveUnderAnIdThatIsNotThereWritesNothingAndAnswersThatId() throws {
        let store = MemoryHistoryStore()
        #expect(try store.save(id: 7, startedAt: date(1), pair: arTr, exchanges: [SavedExchange(who: .me, source: "a", target: "b")]) == 7)
        #expect(try store.list(query: "").isEmpty)
        #expect(try store.conversation(id: 7) == nil)
        let a = try store.save(id: nil, startedAt: date(2), pair: arTr, exchanges: [SavedExchange(who: .me, source: "c", target: "d")])
        try store.delete(id: a)
        #expect(try store.save(id: a, startedAt: date(2), pair: arTr, exchanges: [SavedExchange(who: .me, source: "c", target: "d")]) == a)
        #expect(try store.conversation(id: a) == nil, "a deleted conversation is never created again")
        #expect(try store.exchanges(id: a).isEmpty)
        let b = try store.save(id: nil, startedAt: date(3), pair: arTr, exchanges: [])
        #expect(b != a, "ids are not reused")
    }

    @Test func listMatchesSourceAndTargetByTheSearchRulesDeleteAndDeleteAllRemove() throws {
        let store = MemoryHistoryStore()
        let a = try store.save(id: nil, startedAt: date(1), pair: arTr, exchanges: [SavedExchange(who: .me, source: "أهلا", target: "KİRALIK")])
        let b = try store.save(id: nil, startedAt: date(2), pair: arTr, exchanges: [SavedExchange(who: .guest, source: "Evet", target: "نعم")])
        #expect(try store.list(query: "kiralık").map(\.id) == [a], "Turkish case rules, on the target")
        #expect(try store.list(query: "اهلا").map(\.id) == [a], "alef forms, on the source")
        #expect(try store.list(query: "  ").map(\.id) == [b, a])
        #expect(try store.list(query: "yok").isEmpty)
        try store.delete(id: a)
        #expect(try store.conversation(id: a) == nil)
        #expect(try store.exchanges(id: a).isEmpty)
        #expect(try store.list(query: "").map(\.id) == [b])
        try store.deleteAll()
        #expect(try store.list(query: "").isEmpty)
    }

    @Test func theTitleIsTheFirstSourceLine() throws {
        let store = MemoryHistoryStore()
        let id = try store.save(id: nil, startedAt: date(1), pair: arTr, exchanges: [])
        #expect(try store.conversation(id: id)?.title == "")
        #expect(try store.conversation(id: id)?.count == 0)
    }
}

@Suite struct SpeechRateTests {
    @Test func theEngineTakesThreeRates() {
        #expect(Settings.rates == [0.85, 1.0, 1.15])
    }

    @Test(arguments: [(0.85, 0.85), (1.0, 1.0), (1.15, 1.15)])
    func anAcceptedRateIsKept(rate: Double, snapped: Double) {
        #expect(Settings.snappedRate(rate) == snapped)
    }

    @Test(arguments: [
        (0.9, 0.85), (0.95, 1.0), (1.07, 1.0), (1.1, 1.15), // between
        (0.5, 0.85), (0.01, 0.85), // below
        (1.25, 1.15), (3.0, 1.15), (1e300, 1.15), // above
    ])
    func anyOtherPositiveRateGoesToTheNearest(rate: Double, snapped: Double) {
        #expect(Settings.snappedRate(rate) == snapped)
    }

    @Test(arguments: [0.925, 1.075])
    func aRateHalfwayBetweenTwoGoesToNormal(rate: Double) {
        #expect(Settings.snappedRate(rate) == 1.0)
    }

    @Test(arguments: [0.0, -0.0, -1.0, -1.15, Double.nan, Double.infinity, -Double.infinity])
    func aRateThatIsNotAFinitePositiveNumberIsTheDefault(rate: Double) {
        #expect(Settings.snappedRate(rate) == Settings().rate)
    }
}

@MainActor @Suite struct MemorySettingsTests {
    @Test func updateChangesCurrentAndReportsEachChangeOnce() {
        let store = MemorySettings(Settings(guest: .en))
        var seen: [Settings] = []
        store.onChange = { seen.append($0) }
        #expect(store.current.guest == .en)
        store.update { $0.rate = 1.15 }
        store.update { $0.rate = 1.15 }
        #expect(store.current.rate == 1.15)
        #expect(seen == [Settings(rate: 1.15, guest: .en)], "an update that changes nothing is not reported")
    }

    @Test func theDefaultsAreTheBriefs() {
        let s = Settings()
        #expect(s.speak && s.voice == .manCalm && s.rate == 1.0 && s.mode == .auto && s.guest == .tr)
        #expect(!s.layoutHandheld && s.saveHistory && !s.onboarded)
    }

    @Test func settingsRoundTripThroughCodable() throws {
        let s = Settings(speak: false, voice: .womanClear, rate: 0.85, mode: .ptt, guest: .en, layoutHandheld: true, saveHistory: false, onboarded: true)
        #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)) == s)
    }
}

private let hello = ClientMsg.hello(mine: .ar, guest: .tr, mode: .auto, speak: true, voice: .manCalm, rate: 1.0)

/// A connection that opens at once and records what it is sent.
@MainActor private final class OpenTransport: Transport {
    private(set) var texts: [String] = []
    private(set) var closed = false
    private var onEvent: (@MainActor (TransportEvent) -> Void)?

    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        self.onEvent = onEvent
        onEvent(.opened)
    }

    func send(text: String) -> Bool { texts.append(text); return true }
    func send(binary: Data) -> Bool { true }
    func close() { closed = true }
    func emit(_ event: TransportEvent) { onEvent?(event) }

    var byes: Int { texts.filter { $0 == Wire.encodeClient(.bye) }.count }
}

@MainActor @Suite struct SessionSlotTests {
    /// A started, online client and its connection.
    private func online(_ scheduler: ManualScheduler) -> (SessionClient, OpenTransport) {
        let transport = OpenTransport()
        let client = SessionClient(newTransport: { transport }, hello: { hello }, pair: { arTr }, scheduler: scheduler)
        client.start()
        transport.emit(.text(#"{"type":"ready","v":1,"session":"s","maxSeconds":1800}"#))
        return (client, transport)
    }

    @Test func takingTheSlotStopsThePreviousHolderExactlyOnceAndNotTheNewOne() {
        let scheduler = ManualScheduler()
        let slot = SessionSlot()
        let (a, ta) = online(scheduler)
        let (b, tb) = online(scheduler)
        slot.take(a)
        slot.take(a)
        #expect(!ta.closed, "taking it again keeps the holder")
        slot.take(b)
        #expect(ta.byes == 1)
        #expect(ta.closed)
        slot.take(b)
        slot.release(a) // not the holder: nothing
        #expect(ta.byes == 1, "stopped once")
        #expect(tb.byes == 0)
        #expect(!tb.closed)
        slot.release(b)
        slot.take(a)
        #expect(!tb.closed, "a released client is not stopped by the next holder")
        #expect(tb.byes == 0)
    }
}
