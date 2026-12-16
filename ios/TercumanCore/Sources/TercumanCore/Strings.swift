// Interface copy from `design/strings.json` (`key -> { lang -> text }`).
import Foundation

public struct Strings: Sendable {
    private let table: [String: [String: String]]

    /// Reads the JSON text of `design/strings.json`. Throws when it is not an object of objects of strings.
    public init(json: Data) throws {
        table = try JSONDecoder().decode([String: [String: String]].self, from: json)
    }

    public var keys: Set<String> { Set(table.keys) }

    /// The text of `key` in `lang` with each `{name}` replaced by `args[name]`; `nil` when the key is missing or has
    /// no text in that language. There is no fallback to another language.
    public func lookup(_ key: String, _ lang: Lang, _ args: [String: String] = [:]) -> String? {
        guard let text = table[key]?[lang.rawValue] else { return nil }
        return args.reduce(text) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }

    /// `lookup`, or, when that is `nil`, an assertion failure naming the key and language (debug builds) and the
    /// key itself as the result (release builds).
    public func get(_ key: String, _ lang: Lang, _ args: [String: String] = [:]) -> String {
        if let text = lookup(key, lang, args) { return text }
        assertionFailure("missing string: \(key) in \(lang.rawValue)")
        return key
    }

    /// The name of `of` written in `in`; where the file has no such spelling, the language's own name.
    public func languageName(of: Lang, in lang: Lang) -> String {
        let key = "languages.name.\(of.rawValue)"
        return lookup(key, lang) ?? get(key, of)
    }
}
