import Foundation
import Testing
@testable import TercumanCore

private let strings: Strings = {
    do {
        return try Strings(json: Data(contentsOf: repoRoot.appending(path: "design/strings.json")))
    } catch {
        fatalError("design/strings.json: \(error)")
    }
}()

private let istanbul = TimeZone(identifier: "Europe/Istanbul")!
private let utc = TimeZone(identifier: "UTC")!

/// The instant of a wall-clock time in `zone`, on the Gregorian calendar.
private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, in zone: TimeZone = istanbul) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// "Now" in these tests: Wednesday 2026-12-16, 15:00 in Istanbul (12:00 UTC).
private let now = at(2026, 12, 16, 15, 0)

private func saved(_ id: Int, _ startedAt: Date, guest: Lang = .tr, title: String = "مرحبا") -> SavedConversation {
    SavedConversation(id: id, startedAt: startedAt, mine: .ar, guest: guest, title: title, count: 4)
}

/// Every text a section list holds.
private func texts(_ sections: [HistorySection]) -> [String] {
    sections.flatMap { [$0.header] + $0.rows.flatMap { [$0.title, $0.meta, $0.time] } }
}

/// Direction marks and digits other than Western ones.
private func foreignScalars(_ text: String) -> [String] {
    text.unicodeScalars.filter { s in
        [0x200E, 0x200F, 0x061C].contains(s.value) || (0x0660...0x0669).contains(s.value) || (0x06F0...0x06F9).contains(s.value)
    }.map { String($0.value, radix: 16) }
}

/// The exchanges of `rent-dialogue`, as the conversation logic saves them: each translated line, in order.
private func rentDialogue() throws -> [SavedExchange] {
    let pair = LanguagePair(mine: .ar, guest: .tr)
    var state = ConversationState()
    for line in try Fixtures.lines("rent-dialogue") where line.dir == "s2c" {
        if let text = line.msg, let msg = Wire.decodeServer(text) { state = reduce(state, msg, pair: pair) }
    }
    return state.utterances.filter(\.translated).map { SavedExchange(who: $0.who, source: $0.source, target: $0.target) }
}

@Suite struct HistorySectionsTests {
    @Test func todayAndYesterdayUseTheirStrings() {
        let sections = historySections(
            [saved(2, at(2026, 12, 16, 14, 20)), saved(1, at(2026, 12, 15, 9, 15))], now: now, timeZone: istanbul,
            strings: strings
        )
        #expect(sections.map(\.header) == ["اليوم", "أمس"])
        #expect(sections.map { $0.rows.map(\.id) } == [[2], [1]])
        #expect(sections.map { $0.rows.map(\.time) } == [["14:20"], ["09:15"]])
    }

    @Test func anOlderDayOfThisYearHasItsWeekdayDayAndMonth() {
        let sections = historySections([saved(1, at(2026, 12, 13, 12, 30))], now: now, timeZone: istanbul, strings: strings)
        #expect(sections.map(\.header) == ["الأحد 13 ديسمبر"])
    }

    @Test func aDayOfAnotherYearHasItsDayMonthAndYear() {
        let sections = historySections([saved(1, at(2025, 12, 13, 12, 30))], now: now, timeZone: istanbul, strings: strings)
        #expect(sections.map(\.header) == ["13 ديسمبر 2025"])
        let january = historySections([saved(1, at(2025, 1, 5, 8, 0))], now: now, timeZone: istanbul, strings: strings)
        #expect(january.map(\.header) == ["5 يناير 2025"])
    }

    @Test func conversationsOfOneDayShareOneHeaderNewestFirst() {
        let sections = historySections(
            [saved(3, at(2026, 12, 13, 18, 5)), saved(2, at(2026, 12, 13, 9, 0)), saved(1, at(2026, 12, 12, 9, 0))],
            now: now, timeZone: istanbul, strings: strings
        )
        #expect(sections.map(\.header) == ["الأحد 13 ديسمبر", "السبت 12 ديسمبر"])
        #expect(sections.map { $0.rows.map(\.id) } == [[3, 2], [1]])
        #expect(sections[0].rows.map(\.time) == ["18:05", "09:00"])
    }

    @Test func midnightSeparatesDays() {
        let sections = historySections(
            [saved(2, at(2026, 12, 15, 0, 0)), saved(1, at(2026, 12, 14, 23, 59))], now: now, timeZone: istanbul,
            strings: strings
        )
        #expect(sections.map(\.header) == ["أمس", "الاثنين 14 ديسمبر"])
        #expect(sections.map { $0.rows.map(\.time) } == [["00:00"], ["23:59"]])
    }

    @Test func theDayIsCountedInTheGivenTimeZone() {
        // 22:30 UTC on the 15th is 01:30 on the 16th in Istanbul.
        let instant = at(2026, 12, 15, 22, 30, in: utc)
        let inIstanbul = historySections([saved(1, instant)], now: now, timeZone: istanbul, strings: strings)
        let inUTC = historySections([saved(1, instant)], now: now, timeZone: utc, strings: strings)
        #expect(inIstanbul.map(\.header) == ["اليوم"])
        #expect(inIstanbul[0].rows.map(\.time) == ["01:30"])
        #expect(inUTC.map(\.header) == ["أمس"])
        #expect(inUTC[0].rows.map(\.time) == ["22:30"])
    }

    @Test func yesterdayIsFoundAfterASpringChangeThatSkipsMidnight() {
        // Beirut moves from 00:00 to 01:00 on 2026-03-29: that day starts at 01:00.
        let beirut = TimeZone(identifier: "Asia/Beirut")!
        let now = at(2026, 3, 29, 12, 0, in: beirut)
        let sections = historySections(
            [saved(3, at(2026, 3, 29, 9, 0, in: beirut)), saved(2, at(2026, 3, 28, 0, 0, in: beirut)),
             saved(1, at(2026, 3, 27, 23, 59, in: beirut))],
            now: now, timeZone: beirut, strings: strings
        )
        #expect(sections.map(\.header) == ["اليوم", "أمس", "الجمعة 27 مارس"])
        #expect(sections.map { $0.rows.map(\.time) } == [["09:00"], ["00:00"], ["23:59"]])
    }

    @Test func yesterdayIsFoundAfterCairosSpringChange() {
        // Cairo moves from 00:00 to 01:00 on 2026-04-24.
        let cairo = TimeZone(identifier: "Africa/Cairo")!
        let now = at(2026, 4, 24, 12, 0, in: cairo)
        let sections = historySections(
            [saved(3, at(2026, 4, 24, 10, 0, in: cairo)), saved(2, at(2026, 4, 23, 18, 0, in: cairo)),
             saved(1, at(2026, 4, 22, 18, 0, in: cairo))],
            now: now, timeZone: cairo, strings: strings
        )
        #expect(sections.map(\.header) == ["اليوم", "أمس", "الأربعاء 22 أبريل"])
    }

    @Test func yesterdayIsFoundAroundAnAutumnChange() {
        // Beirut goes back from 00:00 to 23:00 on the night of 2026-10-24: that day has 25 hours.
        let beirut = TimeZone(identifier: "Asia/Beirut")!
        let conversations = [saved(2, at(2026, 10, 25, 9, 0, in: beirut)), saved(1, at(2026, 10, 24, 9, 0, in: beirut))]
        let onTheDayAfter = historySections(conversations, now: at(2026, 10, 25, 12, 0, in: beirut), timeZone: beirut, strings: strings)
        #expect(onTheDayAfter.map(\.header) == ["اليوم", "أمس"])
        let twoDaysAfter = historySections(conversations, now: at(2026, 10, 26, 12, 0, in: beirut), timeZone: beirut, strings: strings)
        #expect(twoDaysAfter.map(\.header) == ["أمس", "السبت 24 أكتوبر"])
    }

    @Test func aRowShowsTheTitleAndTheGuestLanguagesArabicName() {
        let sections = historySections(
            [saved(2, at(2026, 12, 16, 14, 20), guest: .en, title: "Hello"), saved(1, at(2026, 12, 16, 9, 15))],
            now: now, timeZone: istanbul, strings: strings
        )
        #expect(sections.count == 1)
        #expect(sections[0].rows == [
            HistoryRow(id: 2, title: "Hello", meta: "الإنجليزية", time: "14:20"),
            HistoryRow(id: 1, title: "مرحبا", meta: "التركية", time: "09:15"),
        ])
    }

    @Test func noHistoryHasNoSection() {
        #expect(historySections([], now: now, timeZone: istanbul, strings: strings).isEmpty)
    }

    @Test func digitsAreWesternAndNoDirectionMarkIsWritten() {
        let sections = historySections(
            [
                saved(5, at(2026, 12, 16, 14, 20)), saved(4, at(2026, 12, 15, 9, 15)), saved(3, at(2026, 11, 29, 23, 59)),
                saved(2, at(2025, 12, 13, 0, 0)), saved(1, at(2019, 2, 8, 10, 7)),
            ],
            now: now, timeZone: istanbul, strings: strings
        )
        let all = texts(sections) + [
            savedTitle(startedAt: at(2025, 12, 13, 0, 0), now: now, timeZone: istanbul, strings: strings),
            savedMeta(LanguagePair(mine: .ar, guest: .en), strings: strings),
        ]
        #expect(all.count == 22)
        for text in all { #expect(foreignScalars(text).isEmpty, "\(text)") }
        #expect(sections.map(\.header) == ["اليوم", "أمس", "الأحد 29 نوفمبر", "13 ديسمبر 2025", "8 فبراير 2019"])
    }
}

@Suite struct SavedConversationTextTests {
    @Test func theTitleIsTheDayTextAndTheTime() {
        #expect(savedTitle(startedAt: at(2026, 12, 16, 14, 20), now: now, timeZone: istanbul, strings: strings) == "اليوم · 14:20")
        #expect(
            savedTitle(startedAt: at(2026, 12, 13, 12, 30), now: now, timeZone: istanbul, strings: strings)
                == "الأحد 13 ديسمبر · 12:30"
        )
        #expect(savedTitle(startedAt: at(2026, 12, 15, 9, 5), now: now, timeZone: istanbul, strings: strings) == "أمس · 09:05")
        #expect(
            savedTitle(startedAt: at(2025, 12, 13, 12, 30), now: now, timeZone: istanbul, strings: strings)
                == "13 ديسمبر 2025 · 12:30"
        )
    }

    @Test func theSeparatorIsASpacedMiddleDot() {
        let title = savedTitle(startedAt: at(2026, 12, 16, 14, 20), now: now, timeZone: istanbul, strings: strings)
        #expect(title.unicodeScalars.map(\.value).contains(0x00B7))
        #expect(title == "اليوم" + " \u{00B7} " + "14:20")
    }

    @Test func theMetaLineNamesBothLanguagesMineFirst() {
        #expect(savedMeta(LanguagePair(mine: .ar, guest: .tr), strings: strings) == "العربية · التركية")
        #expect(savedMeta(LanguagePair(mine: .ar, guest: .en), strings: strings) == "العربية · الإنجليزية")
    }
}

@Suite struct SavedCopyTextTests {
    @Test func eachExchangeGivesSourceTranslationAndAnEmptyLine() throws {
        let exchanges = try rentDialogue()
        #expect(exchanges.count == 4)
        let text = savedCopyText(exchanges)
        #expect(text.hasPrefix("مرحبا، البيت لسّا للإيجار؟\nMerhaba, ev hâlâ kiralık mı?\n\n"))
        #expect(text == """
            مرحبا، البيت لسّا للإيجار؟
            Merhaba, ev hâlâ kiralık mı?

            Evet, hâlâ kiralık. Aylık yirmi beş bin lira.
            نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.

            ممكن أشوفه اليوم بعد العصر؟
            Bugün ikindiden sonra görebilir miyim?

            Tabii, beşte olur mu?
            طبعاً، هل الساعة الخامسة مناسبة لك؟


            """)
    }

    @Test func anExchangeWithoutTranslationGivesItsSourceAndTheEmptyLine() {
        let text = savedCopyText([
            SavedExchange(who: .me, source: "مرحبا", target: ""),
            SavedExchange(who: .guest, source: "Merhaba", target: "مرحبا"),
        ])
        #expect(text == "مرحبا\n\nMerhaba\nمرحبا\n\n")
    }

    @Test func theStoredTextIsCopiedAsItIs() {
        let text = savedCopyText([SavedExchange(who: .guest, source: "Numaram 0532 555 12 34", target: "رقمي 0532 555 12 34")])
        #expect(text == "Numaram 0532 555 12 34\nرقمي 0532 555 12 34\n\n")
        #expect(!text.unicodeScalars.contains { [0x2066, 0x2069, 0x00A0].contains($0.value) })
    }

    @Test func noExchangeGivesNoText() {
        #expect(savedCopyText([]) == "")
    }
}
