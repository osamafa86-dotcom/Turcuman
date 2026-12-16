import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// What the components do that is not drawing: the flagged string, the flag links, the accessibility of a line,
/// the talk button's hold, the caption's look.
@MainActor
struct UtteranceTextTests {
    private let palette = Palette.of(.ink)

    private typealias Underline = AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute
    private typealias Foreground = AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute
    private typealias FlagURL = AttributeScopes.FoundationAttributes.LinkAttribute

    @Test func underlineAndColourSitOnExactlyTheFlaggedCharacters() {
        let text = "ممكن أشوفه اليوم بعد القصر؟"
        let attributed = flaggedAttributedString(line(text, Flag(n: 1, start: 21, end: 26)), palette: palette)
        #expect(flaggedRuns(attributed) == ["القصر"])
        #expect(coloured(attributed) == ["القصر"])
    }

    @Test func underlineFollowsTheMovedFlagInTheNumbersLine() {
        let text = "رقمي 0532 555 12 34 صحيح"
        let attributed = flaggedAttributedString(line(text, Flag(n: 1, start: 20, end: 24)), palette: palette)
        // The drawn text is longer than the line (the number is wrapped), so the flag has moved.
        #expect(attributed.characters.count > text.count)
        #expect(flaggedRuns(attributed) == ["صحيح"])
        #expect(coloured(attributed) == ["صحيح"])
    }

    @Test func aFlagOutsideTheTextIsIgnored() {
        let flags = [
            Flag(n: 1, start: 3, end: 40), Flag(n: 2, start: -1, end: 2), Flag(n: 3, start: 4, end: 2),
            Flag(n: 4, start: 2, end: 2),
        ]
        let text = "مرحبا"
        let bad = Line(id: "u", role: .me, lang: .ar, text: text, flags: flags, level: .live, failed: false)
        let attributed = flaggedAttributedString(bad, palette: palette)
        #expect(flaggedRuns(attributed).isEmpty)
        #expect(String(attributed.characters) == text)
        #expect(flagActions(line: bad, label: { $0 }, onFlagTap: { _ in }).isEmpty)
    }

    @Test func theLinkOfAFlagCallsOnFlagTapAndNoOtherURLDoes() throws {
        let calls = Calls()
        let attributed = flaggedAttributedString(
            "ممكن أشوفه اليوم بعد القصر؟", flags: [Flag(n: 7, start: 21, end: 26)], palette: palette, links: true)
        let links = attributed.runs.compactMap { $0[FlagURL.self] }
        #expect(links.count == 1)
        let link = try #require(links.first)
        #expect(FlagLink.handle(link, onFlagTap: { calls.values.append($0) }))
        #expect(calls.values == [7])
        let other = try #require(URL(string: "https://example.com/7"))
        #expect(!FlagLink.handle(other, onFlagTap: { calls.values.append($0) }))
        #expect(calls.values == [7])
        // Without links the flagged run carries none.
        let plain = flaggedAttributedString(line("ممكن أشوفه اليوم بعد القصر؟", Flag(n: 7, start: 21, end: 26)), palette: palette)
        #expect(plain.runs.allSatisfy { $0[FlagURL.self] == nil })
    }

    @Test func theAccessibilityLabelHoldsTheLineAsWritten() {
        let text = "اتصل على +90 532 555 12 34 غداً"
        let label = utteranceAccessibilityLabel(line: line(text), speakerLabel: "الضيف")
        #expect(label.hasPrefix("الضيف"))
        #expect(label.hasSuffix(text))
        #expect(!label.unicodeScalars.contains(where: { drawingMarks.contains($0) }))
    }

    @Test func theExchangeLabelHoldsBothTextsAsWrittenOrTheDescription() {
        let text = "رقمي 0532 555 12 34"
        let other = "Numaram 0532 555 12 34."
        let label = exchangeAccessibilityLabel(text: text, otherLanguage: other, description: nil)
        #expect(label.hasPrefix(text))
        #expect(label.hasSuffix(other))
        #expect(!label.unicodeScalars.contains(where: { drawingMarks.contains($0) }))
        #expect(exchangeAccessibilityLabel(text: text, otherLanguage: "", description: nil) == text)
        #expect(exchangeAccessibilityLabel(text: text, otherLanguage: other, description: "one") == "one")
    }

    @Test func theCustomActionOfAFlagCarriesTheWordAndCallsOnFlagTap() throws {
        let calls = Calls()
        // The flag sits after a grouped number, so a word cut from the drawn text would be shifted.
        let text = "رقمي 0532 555 12 34 صحيح"
        let actions = flagActions(
            line: line(text, Flag(n: 3, start: 20, end: 24)), label: { "fix \($0)" },
            onFlagTap: { calls.values.append($0) })
        let action = try #require(actions.first)
        #expect(actions.count == 1)
        #expect(action.label == "fix صحيح")
        action.perform()
        #expect(calls.values == [3])
    }

    @Test func theHoldBeginsOnceAndEndsOnce() {
        let sequences: [[TouchEvent]] = [
            [.down, .up],
            [.down, .cancelled],
            [.down, .moved, .moved, .up],
            [.down, .down, .moved, .up, .up, .cancelled],
        ]
        for events in sequences {
            var tracker = HoldTracker()
            let changes = events.compactMap { tracker.handle($0) }
            #expect(changes == [true, false], "\(events)")
            #expect(!tracker.isHeld)
        }
    }

    @Test func captionLookComesFromTheKind() {
        #expect(CaptionLook.of(.listening, speaker: .me) == CaptionLook(speaker: .me, icon: "mic"))
        #expect(CaptionLook.of(.translating, speaker: .guest) == CaptionLook(speaker: .guest, icon: nil))
        #expect(CaptionLook.of(.reading, speaker: .guest) == CaptionLook(speaker: .guest, icon: "speaker"))
        #expect(CaptionLook.of(.paused, speaker: .me) == CaptionLook(speaker: nil, icon: "pause"))
        for kind in [CaptionKind.offline, .ended, .limit] {
            #expect(CaptionLook.of(kind, speaker: .me) == CaptionLook(speaker: nil, icon: "wifi-off"))
        }
        #expect(CaptionLook.of(.idle, speaker: .me) == CaptionLook(speaker: nil, icon: nil))
        #expect(CaptionLook.of(nil, speaker: .guest) == CaptionLook(speaker: nil, icon: nil))
    }

    @Test func textDirectionIsThatOfTheFirstLetter() {
        #expect(textDirection(of: "Tabii, beşte olur mu?") == .leftToRight)
        #expect(textDirection(of: "0532 مرحبا") == .rightToLeft)
        #expect(textDirection(of: "12 34") == nil)
    }

    /// The texts of the runs that carry the underline.
    private func flaggedRuns(_ attributed: AttributedString) -> [String] {
        attributed.runs.compactMap { run in
            run[Underline.self] == nil ? nil : String(attributed[run.range].characters)
        }
    }

    /// The texts of the runs in `flag/text`.
    private func coloured(_ attributed: AttributedString) -> [String] {
        attributed.runs.compactMap { run in
            run[Foreground.self] == palette.flagText ? String(attributed[run.range].characters) : nil
        }
    }

    /// The marks `drawnText` adds; none of them belongs in what a screen reader is given.
    private var drawingMarks: Set<Unicode.Scalar> { ["\u{2066}", "\u{2069}", "\u{00A0}"] }

    private func line(_ text: String, _ flags: Flag...) -> Line {
        Line(id: "u", role: .me, lang: .ar, text: text, flags: flags, level: .live, failed: false)
    }
}

/// The values a callback received.
@MainActor
private final class Calls {
    var values: [Int] = []
}
