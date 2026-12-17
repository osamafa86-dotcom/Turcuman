import Foundation
import Testing
import TercumanCore

@Suite struct SearchKeyTests {
    static let texts = [
        "Merhaba, ev hâlâ kiralık mı?",
        "Is it far?",
        "this",
        "مرحبا، البيت لسّا للإيجار؟",
        "\u{0645}\u{064E}\u{0631}\u{0652}\u{062D}\u{064E}\u{0628}\u{0640}\u{0640}\u{0640}\u{0627}\u{064B}",
        "مرحبا",
        "%100 indirim, 100% off",
        "100 lira",
        "abc",
        "Numaram 0532 555 12 34.",
        "İstanbul",
        "ISPARTA",
        "",
    ]

    @Test(arguments: ["kiralik", "KİRALIK", "KIRALIK", "kiralık"])
    func turkishQueriesFindKiralik(query: String) {
        #expect(matches(query, in: "Merhaba, ev hâlâ kiralık mı?"))
    }

    @Test func dottedAndDotlessIAreOne() {
        #expect(matches("is", in: "Is it far?"))
        #expect(matches("IS", in: "this"))
    }

    @Test(arguments: ["ايجار", "إيجار", "أيجار"])
    func arabicAlefFormsFindIjar(query: String) {
        #expect(matches(query, in: "مرحبا، البيت لسّا للإيجار؟"))
    }

    @Test func diacriticsAndTatweelAreIgnoredBothWays() {
        let marked = "\u{0645}\u{064E}\u{0631}\u{0652}\u{062D}\u{064E}\u{0628}\u{0640}\u{0640}\u{0640}\u{0627}\u{064B}"
        #expect(matches("مرحبا", in: marked))
        #expect(matches(marked, in: "مرحبا"))
    }

    @Test(arguments: ["\u{064B}", "\u{0652}", "\u{0670}", "\u{0640}"])
    func marksAreRemoved(mark: String) {
        let key = searchKey("a" + mark + "b")
        #expect(key == "ab")
        #expect(!key.unicodeScalars.contains { $0 == mark.unicodeScalars.first! })
    }

    @Test(arguments: ["", "   ", "\t"])
    func blankQueryFindsEverything(query: String) {
        #expect(matches(query, in: "anything"))
        #expect(matches(query, in: ""))
    }

    @Test func queryCharactersHaveNoSpecialMeaning() {
        #expect(matches("100%", in: "%100 indirim, 100% off"))
        #expect(!matches("100%", in: "100 lira"))
        #expect(!matches("a_c", in: "abc"))
    }

    @Test func spacedDigitsAreFound() {
        #expect(matches("0532 555 12 34", in: "Numaram 0532 555 12 34."))
    }

    @Test(arguments: SearchKeyTests.texts)
    func searchKeyIsIdempotent(text: String) {
        #expect(searchKey(searchKey(text)) == searchKey(text))
    }

    @Test func turkishDottedCapitalAndDotlessCapital() {
        let key = searchKey("İstanbul")
        #expect(key == "istanbul")
        #expect(!key.unicodeScalars.contains { $0.value == 0x0307 })
        #expect(searchKey("ISPARTA") == "isparta")
    }

    @Test(arguments: ["\u{0640}", "\u{064E}", "\u{0307}", " \u{0640} "])
    func aQueryWithAnEmptyKeyFindsEverything(query: String) {
        #expect(matches(query, in: "abc"))
        #expect(matches(query, in: ""))
    }

    @Test func composedAndDecomposedLettersAreOne() {
        #expect(matches("\u{015F}", in: "s\u{0327}eker"))
        #expect(matches("s\u{0327}", in: "\u{015F}eker"))
        #expect(Array(searchKey("a\u{0302}").unicodeScalars) == Array(searchKey("\u{00E2}").unicodeScalars))
        for text in ["s\u{0327}eker", "a\u{0302}", "\u{0627}\u{0653}"] {
            #expect(searchKey(searchKey(text)) == searchKey(text))
        }
    }

    @Test func iVariantsEndAsPlainI() {
        #expect(searchKey("I\u{0307}") == "i")
        #expect(searchKey("\u{0131}") == "i")
    }

    @Test func unrelatedTextsAreNotFound() {
        #expect(!matches("ايجار", in: "مرحبا"))
        #expect(!matches("dag", in: "da\u{011F}"))
    }
}
