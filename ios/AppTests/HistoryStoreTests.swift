import Foundation
import SwiftData
import TercumanCore
import Testing
@testable import Tercuman

/// The rent dialogue of `protocol/fixtures/rent-dialogue.jsonl` as the conversation saves it.
let savedRentDialogue: [SavedExchange] = [
    SavedExchange(who: .me, source: "مرحبا، البيت لسّا للإيجار؟", target: "Merhaba, ev hâlâ kiralık mı?"),
    SavedExchange(
        who: .guest, source: "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.",
        target: "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
    SavedExchange(who: .me, source: "ممكن أشوفه اليوم بعد العصر؟", target: "Bugün ikindiden sonra görebilir miyim?"),
    SavedExchange(who: .guest, source: "Tabii, beşte olur mu?", target: "طبعاً، هل الساعة الخامسة مناسبة لك؟"),
]

let savedArTr = LanguagePair(mine: .ar, guest: .tr)

/// The SwiftData store over an in-memory container (and one on disk, for the backup exclusion): the brief's cases,
/// the search rules of spec §5 and the protocol's contract that a save under an unknown id writes nothing.
@MainActor
struct HistoryStoreTests {
    private let store: SwiftDataHistoryStore
    private let day = Date(timeIntervalSince1970: 1_797_000_000)

    init() throws {
        store = try SwiftDataHistoryStore.inMemory()
    }

    @discardableResult
    private func save(_ exchanges: [SavedExchange], at offset: TimeInterval = 0, pair: LanguagePair = savedArTr)
        throws -> Int
    {
        try store.save(id: nil, startedAt: day.addingTimeInterval(offset), pair: pair, exchanges: exchanges)
    }

    private func one(_ source: String, _ target: String, who: Who = .me) -> [SavedExchange] {
        [SavedExchange(who: who, source: source, target: target)]
    }

    private func ids(_ query: String) throws -> [Int] {
        try store.list(query: query).map(\.id)
    }

    @Test func theRentDialogueIsListedWithItsFirstSourceLineAndFourExchanges() throws {
        let id = try save(savedRentDialogue)
        let listed = try store.list(query: "")
        #expect(listed == [
            SavedConversation(
                id: id, startedAt: day, mine: .ar, guest: .tr, title: "مرحبا، البيت لسّا للإيجار؟", count: 4),
        ])
        #expect(try store.conversation(id: id) == listed.first)
        #expect(try store.exchanges(id: id) == savedRentDialogue)
    }

    @Test func savingAgainWithTheSameIdReplacesTheConversationInPlace() throws {
        let id = try save(Array(savedRentDialogue.prefix(2)))
        let later = day.addingTimeInterval(60)
        let pair = LanguagePair(mine: .ar, guest: .en)
        #expect(try store.save(id: id, startedAt: later, pair: pair, exchanges: savedRentDialogue) == id)
        let listed = try store.list(query: "")
        #expect(listed.map(\.id) == [id])
        #expect(listed.first?.count == 4)
        #expect(listed.first?.guest == .en)
        #expect(listed.first?.startedAt == later)
        #expect(try store.exchanges(id: id) == savedRentDialogue)
        #expect(try records(ExchangeRecord.self) == 4, "the two exchanges saved first are gone")
    }

    @Test func aSaveUnderAnIdTheStoreDoesNotHaveWritesNothing() throws {
        #expect(try store.save(id: 99, startedAt: day, pair: savedArTr, exchanges: savedRentDialogue) == 99)
        #expect(try store.list(query: "") == [])
        #expect(try store.conversation(id: 99) == nil)
        #expect(try records(ExchangeRecord.self) == 0)

        let id = try save(savedRentDialogue)
        try store.delete(id: id)
        #expect(try store.save(id: id, startedAt: day, pair: savedArTr, exchanges: savedRentDialogue) == id)
        #expect(try store.list(query: "") == [], "a deleted conversation is not created again by a late save")
    }

    @Test func theListIsNewestFirst() throws {
        let older = try save(one("أول", "Birinci"), at: 0)
        let newer = try save(one("ثاني", "İkinci"), at: 3600)
        let oldest = try save(one("قديم", "Eski"), at: -3600)
        #expect(try ids("") == [newer, older, oldest])
        #expect(try ids("   ") == [newer, older, oldest], "a blank query lists everything")
    }

    @Test func idsKeepCountingUpAfterADeleteAndAfterDeletingAll() throws {
        let first = try save(one("أ", "A"))
        let second = try save(one("ب", "B"))
        #expect(second == first + 1)
        try store.delete(id: second)
        let third = try save(one("ت", "C"))
        #expect(third == second + 1)
        try store.deleteAll()
        #expect(try save(one("ث", "D")) == third + 1)
    }

    @Test func deletingOneRemovesItAndItsExchanges() throws {
        let keep = try save(savedRentDialogue, at: 0)
        let gone = try save(one("وين أقرب صيدلية؟", "Where is the nearest pharmacy?"), at: 60, pair: .init(mine: .ar, guest: .en))
        try store.delete(id: gone)
        #expect(try ids("") == [keep])
        #expect(try store.conversation(id: gone) == nil)
        #expect(try store.exchanges(id: gone) == [])
        #expect(try records(ExchangeRecord.self) == 4)
        try store.delete(id: 12345)  // an unknown id is no error
        #expect(try ids("") == [keep])
    }

    @Test func deletingAllRemovesEveryConversationAndExchange() throws {
        try save(savedRentDialogue, at: 0)
        try save(one("وين أقرب صيدلية؟", "Where is the nearest pharmacy?"), at: 60)
        try store.deleteAll()
        #expect(try store.list(query: "") == [])
        #expect(try records(ConversationRecord.self) == 0)
        #expect(try records(ExchangeRecord.self) == 0)
    }

    // MARK: - Search (spec §5, I8)

    @Test func searchFindsArabicWithoutTheAlefsHamzaAndTurkishInEitherCase() throws {
        let rent = try save(savedRentDialogue, at: 0)
        let other = try save(one("بكم الكيلو لو سمحت؟", "Kilosu ne kadar?"), at: 60)
        #expect(try ids("ايجار") == [rent], "ايجار finds للإيجار")
        #expect(try ids("KİRALIK") == [rent])
        #expect(try ids("kiralik") == [rent])
        #expect(try ids("كيلو") == [other])
        #expect(try ids("لا يوجد") == [])
    }

    @Test func searchFindsAnEnglishIsWithALowerCaseQuery() throws {
        let english = try save(
            one("هل البيت لسّا للإيجار؟", "Is the house still for rent?"), pair: LanguagePair(mine: .ar, guest: .en))
        #expect(try ids("is") == [english])
    }

    @Test func aPercentSignIsAPlainCharacter() throws {
        let percent = try save(one("خصم 100% على الكل", "Her şeyde %100 indirim"), at: 0)
        try save(one("السعر 1000 ليرة", "Fiyat 1000 lira"), at: 60)
        try save(one("مية بالمية", "100 lira"), at: 120)
        #expect(try ids("100%") == [percent])
    }

    @Test func aGroupedNumberIsFoundByTheQueryTypedWithPlainSpaces() throws {
        let phone = try save(one("رقمي 0532 555 12 34", "Numaram 0532 555 12 34"), at: 0)
        try save(one("رقمي 0532 555 99 99", "Numaram 0532 555 99 99"), at: 60)
        #expect(try ids("0532 555 12 34") == [phone])
    }

    /// The store compares the query with the stored keys through `matches`, which keys its text again: that is the
    /// same comparison as on the raw text only because a key's key is the key.
    @Test func aSearchKeyIsItsOwnKey() {
        for text in savedRentDialogue.flatMap({ [$0.source, $0.target] }) + [
            "للإيجار", "أإآٱ", "KİRALIK", "Is", "ـــمرحبا", "سَلامٌ", "0532 555 12 34", "100%", "ؤئ",
        ] {
            #expect(searchKey(searchKey(text)) == searchKey(text), "\(text)")
        }
    }

    // MARK: - On the device only

    @Test func theStoreOnDiskIsExcludedFromBackupsAndKeepsWhatWasSaved() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "history-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let id: Int
        let newest: Int
        do {
            let onDisk = try SwiftDataHistoryStore.onDevice(folder: folder)
            id = try onDisk.save(id: nil, startedAt: day, pair: savedArTr, exchanges: savedRentDialogue)
            newest = try onDisk.save(
                id: nil, startedAt: day.addingTimeInterval(60), pair: savedArTr,
                exchanges: [SavedExchange(who: .me, source: "شكرا", target: "Teşekkürler")])
            try onDisk.delete(id: newest)
        }
        let file = SwiftDataHistoryStore.storeURL(in: folder)
        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        for url in [folder, file] {
            // A fresh URL, so no cached resource value answers.
            let fresh = URL(fileURLWithPath: url.path(percentEncoded: false))
            #expect(try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true, "\(url)")
        }
        let reopened = try SwiftDataHistoryStore.onDevice(folder: folder)
        #expect(try reopened.exchanges(id: id) == savedRentDialogue)
        #expect(try reopened.list(query: "").map(\.id) == [id])
        // Ids keep counting across a relaunch, past the newest one even though it was deleted.
        let next = try reopened.save(id: nil, startedAt: day, pair: savedArTr, exchanges: savedRentDialogue)
        #expect(next > newest)
        #expect(newest > id)
    }

    // MARK: -

    private func records<T: PersistentModel>(_ type: T.Type) throws -> Int {
        try store.recordCount(type)
    }
}

/// A34 end to end: a conversation deleted from the SwiftData store while the conversation screen is hidden (the
/// history or settings screen is on top) is cleared when the conversation screen is shown again, and not saved back;
/// what is said next is saved as a new conversation. The proof on screen is the wiring step's.
@MainActor
struct DeletedConversationTests {
    @Test(arguments: [false, true])
    func aConversationDeletedFromTheHistoryLeavesTheConversationScreen(deleteAll: Bool) throws {
        let store = try SwiftDataHistoryStore.inMemory()
        let scheduler = ClockScheduler()
        let factory = TransportFactory()
        let controller = ConversationController(
            newSession: { hello, pair, initial in
                SessionClient(
                    newTransport: { factory.make("00000000-0000-4000-8000-000000000000") },
                    hello: hello, pair: pair, initial: initial, scheduler: scheduler)
            },
            slot: SessionSlot(), mic: FakeMic(), player: PCMPlayer(sink: FakeSink(), scheduler: scheduler),
            route: FakeRoute(), settings: MemorySettings(), history: store, strings: try AppContainer.bundledStrings(),
            clock: { Date() })
        func serve(_ texts: String...) throws {
            let t = try #require(factory.last)
            for text in texts { t.emit(.text(text)) }
        }
        controller.onVisible()
        try #require(factory.last).emit(.opened)
        try serve(readyText, heardText("u1", "مرحبا"), translationText("u1", "Merhaba"))
        controller.onHidden()
        let saved = try store.list(query: "")
        #expect(saved.map(\.title) == ["مرحبا"])
        let id = try #require(saved.first).id

        if deleteAll { try store.deleteAll() } else { try store.delete(id: id) }
        controller.onVisible()
        #expect(controller.ui.owner == [], "the deleted conversation is cleared from the screen")
        #expect(try store.list(query: "") == [], "and not saved again")

        #expect(factory.made.count == 2)
        try #require(factory.last).emit(.opened)
        try serve(readyText, heardText("u1", "شكرا"), translationText("u1", "Teşekkürler"))
        let next = try #require(try store.list(query: "").first)
        #expect(next.id > id)
        #expect(try store.exchanges(id: next.id) == [SavedExchange(who: .me, source: "شكرا", target: "Teşekkürler")])
    }
}

private func heardText(_ id: String, _ text: String) -> String {
    #"{"type":"final","id":"\#(id)","who":"me","lang":"ar","text":"\#(text)","flags":[]}"#
}

private func translationText(_ id: String, _ text: String) -> String {
    #"{"type":"translated","id":"\#(id)","lang":"tr","text":"\#(text)","flags":[]}"#
}
