import Foundation
import Testing
@testable import TercumanCore

private struct NumberCase: Decodable {
    struct F: Decodable { let n: Int; let start: Int; let end: Int }
    let name: String
    let text: String
    let flags: [F]
    let display: String
    let displayFlags: [F]
    var flagList: [Flag] { flags.map { Flag(n: $0.n, start: $0.start, end: $0.end) } }
    var displayFlagList: [Flag] { displayFlags.map { Flag(n: $0.n, start: $0.start, end: $0.end) } }
}

private struct NumberFile: Decodable { let cases: [NumberCase] }

private func loadCases() throws -> [NumberCase] {
    let data = try Data(contentsOf: repoRoot.appending(path: "design/number-display.json"))
    return try JSONDecoder().decode(NumberFile.self, from: data).cases
}

private func without(_ s: String, _ scalars: [Unicode.Scalar]) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.filter { !scalars.contains($0) }))
}

@Suite struct NumberDisplayTests {
    @Test func everyCaseOfTheSharedFileGivesItsDisplayTextAndFlags() throws {
        for c in try loadCases() {
            #expect(displayText(c.text, flags: c.flagList) == DisplayText(text: c.display, flags: c.displayFlagList),
                    Comment(rawValue: "case: \(c.name)"))
        }
    }

    @Test func theSharedFileHoldsAtLeast37Cases() throws {
        let n = try loadCases().count
        #expect(n >= 37, Comment(rawValue: "only \(n) cases"))
    }

    @Test func removingTheIsolateMarksFromDisplayGivesTheOriginalText() throws {
        for c in try loadCases() {
            #expect(without(c.display, ["\u{2066}", "\u{2069}"]) == c.text, Comment(rawValue: "case: \(c.name)"))
        }
    }

    @Test func aTextWithoutAFlagsArgumentReturnsAnEmptyFlagList() {
        #expect(displayText("0532 555 12 34").flags.isEmpty)
    }

    @Test func drawnTextMakesTheSpacesInsideTheNumberNoBreak() {
        let text = "رقمي 0532 555 12 34 صحيح"
        let shown = displayText(text)
        let drawn = drawnText(text)
        #expect(drawn.text.utf16.count == shown.text.utf16.count)
        let expected = "رقمي \u{2066}0532\u{00A0}555\u{00A0}12\u{00A0}34\u{2069} صحيح"
        #expect(drawn.text == expected)
        #expect(drawn.text.unicodeScalars.filter { $0 == "\u{00A0}" }.count == 3)
        #expect(drawn.text.unicodeScalars.filter { $0 == " " }.count == 2)
    }

    @Test func drawnTextMovesAFlagAsDisplayTextDoes() throws {
        let text = "رقمي 0532 555 12 34 صحيح"
        let start = text.utf16.count - 4
        let flag = Flag(n: 1, start: start, end: text.utf16.count)
        let drawn = drawnText(text, flags: [flag])
        #expect(drawn.flags == displayText(text, flags: [flag]).flags)
        #expect(drawn.flags.count == 1)
        #expect(drawn.text.substring(drawn.flags[0]) == "صحيح")
    }

    @Test func drawnTextDiffersFromDisplayOnlyInSpacesInsideNumbers() throws {
        var skipped = 0
        for c in try loadCases() {
            if c.text.unicodeScalars.contains("\u{00A0}") { skipped += 1; continue }
            let back = String(String.UnicodeScalarView(drawnText(c.text).text.unicodeScalars.map { $0 == "\u{00A0}" ? " " : $0 }))
            #expect(back == c.display, Comment(rawValue: "case: \(c.name)"))
        }
        print("cases skipped for holding U+00A0: \(skipped)")
    }

    @Test func anEmojiBeforeANumberShiftsByTwoUnitsAndAFlagStillCoversTheLastDigits() {
        let text = "😀 0532 555 12 34"
        let end = text.utf16.count
        let flag = Flag(n: 7, start: end - 2, end: end)
        let drawn = drawnText(text, flags: [flag])
        #expect(drawn.text == "😀 \u{2066}0532\u{00A0}555\u{00A0}12\u{00A0}34\u{2069}")
        let units = Array(drawn.text.utf16)
        #expect(units[3] == 0x2066)
        #expect(units.last == 0x2069)
        #expect(drawn.flags.count == 1)
        #expect(drawn.text.substring(drawn.flags[0]) == "34")
        #expect(drawn.flags[0].end == units.count - 1)
    }
}
