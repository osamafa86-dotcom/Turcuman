// Saved conversations (spec section 5, "History").
import Foundation

/// One saved conversation as the history list shows it; `title` is its first source line.
public struct SavedConversation: Equatable, Sendable {
    public let id: Int
    public let startedAt: Date
    public let mine: Lang
    public let guest: Lang
    public let title: String
    public let count: Int

    public init(id: Int, startedAt: Date, mine: Lang, guest: Lang, title: String, count: Int) {
        self.id = id
        self.startedAt = startedAt
        self.mine = mine
        self.guest = guest
        self.title = title
        self.count = count
    }
}

/// One utterance of a saved conversation: who said it, what was heard and its translation.
public struct SavedExchange: Equatable, Sendable {
    public let who: Who
    public let source: String
    public let target: String

    public init(who: Who, source: String, target: String) {
        self.who = who
        self.source = source
        self.target = target
    }
}

/// Saved conversations. Synchronous: a call has finished when it returns. The app keeps them on the phone with
/// SwiftData (`SwiftDataHistoryStore`); `MemoryHistoryStore` serves the tests, the debug UI-test launches, and the
/// app when the phone's store cannot be opened.
@MainActor public protocol HistoryStore: AnyObject {
    /// Newest first; a blank query lists everything, otherwise conversations whose source or target text matches.
    func list(query: String) throws -> [SavedConversation]
    func conversation(id: Int) throws -> SavedConversation?
    func exchanges(id: Int) throws -> [SavedExchange]
    /// Inserts a new conversation (when `id` is nil) and returns its new id, or replaces conversation `id` and returns
    /// `id`. When the store has no conversation `id` (it was deleted), nothing is written and `id` is returned: a
    /// deleted conversation is never created again, and ids are never reused.
    @discardableResult
    func save(id: Int?, startedAt: Date, pair: LanguagePair, exchanges: [SavedExchange]) throws -> Int
    func delete(id: Int) throws
    func deleteAll() throws
}

/// A `HistoryStore` that lives as long as the process. Search uses the spec's rules (`matches`).
@MainActor public final class MemoryHistoryStore: HistoryStore {
    private var entries: [Int: (conversation: SavedConversation, exchanges: [SavedExchange])] = [:]
    private var nextId = 1

    public init() {}

    public func list(query: String) throws -> [SavedConversation] {
        let all = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return entries.values
            .filter { e in all || e.exchanges.contains { matches(query, in: $0.source) || matches(query, in: $0.target) } }
            .map(\.conversation)
            .sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
    }

    public func conversation(id: Int) throws -> SavedConversation? { entries[id]?.conversation }

    public func exchanges(id: Int) throws -> [SavedExchange] { entries[id]?.exchanges ?? [] }

    @discardableResult
    public func save(id: Int?, startedAt: Date, pair: LanguagePair, exchanges: [SavedExchange]) throws -> Int {
        if let id, entries[id] == nil { return id }
        let key = id ?? nextId
        nextId = max(nextId, key + 1)
        let conversation = SavedConversation(
            id: key, startedAt: startedAt, mine: pair.mine, guest: pair.guest,
            title: exchanges.first?.source ?? "", count: exchanges.count
        )
        entries[key] = (conversation, exchanges)
        return key
    }

    public func delete(id: Int) throws { entries[id] = nil }

    public func deleteAll() throws { entries = [:] }
}
