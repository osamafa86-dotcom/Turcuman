import Foundation
import Testing
@testable import TercumanCore

@Suite struct StringsTests {
    let raw: Data
    let design: [String: [String: String]]
    let strings: Strings

    init() throws {
        raw = try Data(contentsOf: repoRoot.appending(path: "design/strings.json"))
        design = try JSONDecoder().decode([String: [String: String]].self, from: raw)
        strings = try Strings(json: raw)
    }

    @Test func loadingTheDesignFileGivesItsKeys() {
        #expect(strings.keys.count == 74)
        #expect(strings.keys == Set(design.keys))
    }

    @Test func everyTextOfTheDesignFileIsReturnedUnchanged() throws {
        for (key, langs) in design {
            for (code, text) in langs where !text.contains("{guestLanguage}") {
                let lang = try #require(Lang(rawValue: code))
                #expect(strings.get(key, lang) == text, "\(key).\(code)")
                #expect(strings.lookup(key, lang) == text, "\(key).\(code)")
            }
        }
    }

    @Test func argumentsAreFilledIn() {
        let args = ["guestLanguage": "التركية"]
        #expect(strings.get("idle.body", .ar, args) == "أترجم كلامك إلى التركية فور سماعه.")
        #expect(strings.lookup("idle.body", .ar, args) == "أترجم كلامك إلى التركية فور سماعه.")
    }

    @Test func lookupIsNilForAMissingKeyAndForAMissingLanguage() {
        #expect(strings.lookup("no.such.key", .ar) == nil)
        #expect(strings.lookup("languages.mine.title", .tr) == nil)
        #expect(strings.lookup("languages.guest.title", .ar) == nil)
    }

    @Test func malformedJSONThrows() {
        #expect(throws: (any Error).self) { try Strings(json: Data("[1]".utf8)) }
        #expect(throws: (any Error).self) { try Strings(json: Data("nope".utf8)) }
    }

    @Test(arguments: [
        (Lang.ar, Lang.ar, "العربية"), (.ar, .tr, "العربية"), (.ar, .en, "العربية"),
        (.tr, .ar, "التركية"), (.tr, .tr, "Türkçe"), (.tr, .en, "Türkçe"),
        (.en, .ar, "الإنجليزية"), (.en, .tr, "English"), (.en, .en, "English"),
    ])
    func languageNamesAllNinePairs(of: Lang, in lang: Lang, name: String) {
        #expect(strings.languageName(of: of, in: lang) == name)
    }
}
