// Saved conversations in SwiftData, on this phone only (spec section 5, "History"; A8).
import Foundation
import os
import SwiftData
import TercumanCore

/// One saved conversation. `number` is the id the app knows it by (`SavedConversation.id`); the store counts them
/// itself, since SwiftData has no counting ids.
@Model final class ConversationRecord {
    var number: Int
    var startedAt: Date
    /// `Lang.rawValue` of the owner's and the guest's language.
    var mine: String
    var guest: String
    /// The first source line.
    var title: String
    /// The number of exchanges.
    var count: Int
    @Relationship(deleteRule: .cascade, inverse: \ExchangeRecord.conversation)
    var exchanges: [ExchangeRecord] = []

    init(number: Int, startedAt: Date, mine: String, guest: String, title: String, count: Int) {
        self.number = number
        self.startedAt = startedAt
        self.mine = mine
        self.guest = guest
        self.title = title
        self.count = count
    }
}

/// One utterance of a saved conversation, with the search keys of its two texts (`searchKey`).
@Model final class ExchangeRecord {
    /// Its place in the conversation, from 0.
    var order: Int
    /// `Who.rawValue`.
    var who: String
    var source: String
    var target: String
    var sourceKey: String
    var targetKey: String
    var conversation: ConversationRecord?

    init(order: Int, who: String, source: String, target: String) {
        self.order = order
        self.who = who
        self.source = source
        self.target = target
        sourceKey = searchKey(source)
        targetKey = searchKey(target)
    }
}

/// The last id the store gave out: ids keep counting up after a conversation is deleted, so none is used twice.
@Model final class HistoryCounter {
    var last: Int

    init(last: Int) {
        self.last = last
    }
}

/// A stored value that no case of the app's enums has (the file was written by something else).
struct HistoryRecordError: Error, Equatable {
    let value: String
}

/// The core's `HistoryStore` over SwiftData: on this phone only (no CloudKit, no iCloud entitlement, the files
/// excluded from device backups), newest first, searched by the spec's rules (`matches`) against the search keys
/// stored beside each text. Every call is synchronous and has finished when it returns; a fetch or save that fails is
/// thrown. Saving with an id the store does not have writes nothing.
@MainActor final class SwiftDataHistoryStore: HistoryStore {
    private let context: ModelContext

    /// The store over `container`, whose schema is `schema`.
    init(container: ModelContainer) {
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    /// The models the store keeps.
    static var schema: Schema {
        Schema([ConversationRecord.self, ExchangeRecord.self, HistoryCounter.self])
    }

    /// `Application Support/History/`: the folder of the store's files on the phone.
    static var defaultFolder: URL {
        URL.applicationSupportDirectory.appending(path: "History", directoryHint: .isDirectory)
    }

    /// The store's file inside `folder`; SQLite keeps its journal files beside it.
    static func storeURL(in folder: URL) -> URL {
        folder.appending(path: "history.store", directoryHint: .notDirectory)
    }

    /// The store on this phone, in `folder`: no CloudKit, and the folder and the store's file are excluded from device
    /// backups (the folder's exclusion covers SQLite's journal files beside the store).
    static func onDevice(folder: URL = defaultFolder) throws -> SwiftDataHistoryStore {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try excludeFromBackup(folder)
        let url = storeURL(in: folder)
        let configuration = ModelConfiguration(
            "History", schema: schema, url: url, allowsSave: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            try excludeFromBackup(url)
        }
        return SwiftDataHistoryStore(container: container)
    }

    /// A store that lives as long as the returned object (tests, previews).
    static func inMemory() throws -> SwiftDataHistoryStore {
        let configuration = ModelConfiguration(
            UUID().uuidString, schema: schema, isStoredInMemoryOnly: true, allowsSave: true, cloudKitDatabase: .none)
        return SwiftDataHistoryStore(container: try ModelContainer(for: schema, configurations: [configuration]))
    }

    private static func excludeFromBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    // MARK: - HistoryStore

    func list(query: String) throws -> [SavedConversation] {
        let all = try context.fetch(FetchDescriptor<ConversationRecord>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse), SortDescriptor(\.number, order: .reverse)]))
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try all.map(Self.saved)
        }
        // The keys are `searchKey` of the texts, and `searchKey` of a key is the key itself, so `matches` compares
        // the query's key with the stored one.
        let found = Set(try context.fetch(FetchDescriptor<ExchangeRecord>())
            .filter { matches(query, in: $0.sourceKey) || matches(query, in: $0.targetKey) }
            .compactMap { $0.conversation?.number })
        return try all.filter { found.contains($0.number) }.map(Self.saved)
    }

    func conversation(id: Int) throws -> SavedConversation? {
        try fetchRecord(id).map(Self.saved)
    }

    func exchanges(id: Int) throws -> [SavedExchange] {
        guard let record = try fetchRecord(id) else { return [] }
        return try record.exchanges.sorted { $0.order < $1.order }.map { e in
            guard let who = Who(rawValue: e.who) else { throw HistoryRecordError(value: e.who) }
            return SavedExchange(who: who, source: e.source, target: e.target)
        }
    }

    @discardableResult
    func save(id: Int?, startedAt: Date, pair: LanguagePair, exchanges: [SavedExchange]) throws -> Int {
        let record: ConversationRecord
        if let id {
            guard let existing = try fetchRecord(id) else { return id }  // deleted: never created again
            record = existing
            for old in record.exchanges { context.delete(old) }
            record.exchanges = []
            record.startedAt = startedAt
            record.mine = pair.mine.rawValue
            record.guest = pair.guest.rawValue
            record.title = exchanges.first?.source ?? ""
            record.count = exchanges.count
        } else {
            let counter = try counter()
            counter.last += 1
            record = ConversationRecord(
                number: counter.last, startedAt: startedAt, mine: pair.mine.rawValue, guest: pair.guest.rawValue,
                title: exchanges.first?.source ?? "", count: exchanges.count)
            context.insert(record)
        }
        for (order, e) in exchanges.enumerated() {
            let exchange = ExchangeRecord(order: order, who: e.who.rawValue, source: e.source, target: e.target)
            context.insert(exchange)
            exchange.conversation = record
        }
        try context.save()
        return record.number
    }

    func delete(id: Int) throws {
        guard let record = try fetchRecord(id) else { return }
        remove(record)
        try context.save()
    }

    func deleteAll() throws {
        for record in try context.fetch(FetchDescriptor<ConversationRecord>()) {
            remove(record)
        }
        try context.save()
    }

    /// How many records of `type` the store holds (for the tests: exchanges are not left behind).
    func recordCount<T: PersistentModel>(_ type: T.Type) throws -> Int {
        try context.fetchCount(FetchDescriptor<T>())
    }

    // MARK: - Records

    private func fetchRecord(_ id: Int) throws -> ConversationRecord? {
        var descriptor = FetchDescriptor<ConversationRecord>(predicate: #Predicate { $0.number == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    /// The conversation and its exchanges (the cascade rule says the same; deleting them here does not depend on it).
    private func remove(_ record: ConversationRecord) {
        for exchange in record.exchanges { context.delete(exchange) }
        context.delete(record)
    }

    /// The one counter, made at the first save.
    private func counter() throws -> HistoryCounter {
        if let counter = try context.fetch(FetchDescriptor<HistoryCounter>()).first { return counter }
        let counter = HistoryCounter(last: 0)
        context.insert(counter)
        return counter
    }

    private nonisolated static func saved(_ r: ConversationRecord) throws -> SavedConversation {
        guard let mine = Lang(rawValue: r.mine) else { throw HistoryRecordError(value: r.mine) }
        guard let guest = Lang(rawValue: r.guest) else { throw HistoryRecordError(value: r.guest) }
        return SavedConversation(
            id: r.number, startedAt: r.startedAt, mine: mine, guest: guest, title: r.title, count: r.count)
    }
}

/// A history store's failure seen by a screen: in debug builds it is logged with the operation, the error's type,
/// domain and code, never with its description or any text of a conversation. Release builds log nothing.
enum StoreFailure {
    #if DEBUG
    private static let logger = Logger(subsystem: "org.emdatra.tercuman", category: "history")
    #endif

    static func log(_ operation: String, _ error: any Error) {
        #if DEBUG
        let type = String(reflecting: Swift.type(of: error))
        let ns = error as NSError
        logger.error(
            "\(operation, privacy: .public) failed: \(type, privacy: .public) \(ns.domain, privacy: .public) \(ns.code, privacy: .public)"
        )
        #endif
    }
}
