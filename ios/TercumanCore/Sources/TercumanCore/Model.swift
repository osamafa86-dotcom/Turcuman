// The conversation model: languages, utterances and the reducer's snapshot (spec section 5).
import Foundation

public enum Lang: String, Codable, Sendable { case ar, tr, en }
public enum Who: String, Codable, Sendable { case me, guest }
public enum Phase: String, Codable, Sendable { case idle, hearing, translating, speaking, paused }
public enum Connection: String, Codable, Sendable { case connecting, online, reconnecting, offline }
public enum ListenMode: String, Codable, Sendable { case auto, ptt }
public enum Voice: String, Codable, Sendable, CaseIterable {
    case womanCalm = "woman-calm", womanClear = "woman-clear", manCalm = "man-calm", manClear = "man-clear"

    /// A kept name: one of the four, or `calm` (= `.manCalm`) or `clear` (= `.womanClear`) as builds 1-4 kept them.
    public init?(name: String) {
        switch name {
        case "calm": self = .manCalm
        case "clear": self = .womanClear
        default: self.init(rawValue: name)
        }
    }
}
public enum PlaybackState: String, Codable, Sendable { case started, ended }
public enum DropReason: String, Codable, Sendable { case echo, noise }

/// `start`/`end` are UTF-16 code-unit offsets, `end` exclusive; equal `n` links a source word to its translation.
public struct Flag: Codable, Equatable, Sendable {
    public let n: Int
    public let start: Int
    public let end: Int

    public init(n: Int, start: Int, end: Int) {
        self.n = n
        self.start = start
        self.end = end
    }
}

public struct LanguagePair: Equatable, Sendable {
    public let mine: Lang
    public let guest: Lang

    public init(mine: Lang, guest: Lang) {
        self.mine = mine
        self.guest = guest
    }
}

extension String {
    /// The slice between two UTF-16 code-unit offsets, as flags count them. `nil` when the range is
    /// negative or beyond the end. An edge between a letter and its combining mark is kept as it is.
    /// A `Range<Int>` cannot be reversed, so a caller holding unchecked numbers uses `substring(_ flag:)`.
    public func substring(utf16 range: Range<Int>) -> Substring? {
        let view = utf16
        guard range.lowerBound >= 0, range.upperBound <= view.count else { return nil }
        let lo = view.index(view.startIndex, offsetBy: range.lowerBound)
        let hi = view.index(view.startIndex, offsetBy: range.upperBound)
        return Substring(view[lo..<hi])
    }

    /// The text a flag marks. Never builds a range from the flag's numbers unchecked: `nil` when `start` is
    /// negative, `end` is before `start`, or `end` is past the text's UTF-16 length; an empty flag gives "".
    public func substring(_ flag: Flag) -> Substring? {
        guard flag.start >= 0, flag.end >= flag.start else { return nil }
        return substring(utf16: flag.start..<flag.end)
    }
}
