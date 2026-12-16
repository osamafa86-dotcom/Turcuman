// The texts of the history list and of a saved conversation (spec section 5, "History"; rulings I35, I36).
import Foundation

/// One row of the history list: Task 7's `SessionRow(title:meta:time:action:)`.
public struct HistoryRow: Equatable, Identifiable, Sendable {
    /// The saved conversation's id.
    public let id: Int
    /// Its first source line.
    public let title: String
    /// The guest language's Arabic name.
    public let meta: String
    /// The start's time of day, `HH:mm`.
    public let time: String

    public init(id: Int, title: String, meta: String, time: String) {
        self.id = id
        self.title = title
        self.meta = meta
        self.time = time
    }
}

/// The rows of one day under their header, newest first.
public struct HistorySection: Equatable, Identifiable, Sendable {
    /// `history.today`, `history.yesterday` or the date (see `historyDay`); one per day, so it identifies the section.
    public let header: String
    public let rows: [HistoryRow]

    public var id: String { header }

    public init(header: String, rows: [HistoryRow]) {
        self.header = header
        self.rows = rows
    }
}

/// The history list by day: `conversations` (newest first, as the store lists them) under one header per day, in
/// that order; a day without a conversation has no section. The day is counted in `timeZone` (the phone's).
public func historySections(
    _ conversations: [SavedConversation], now: Date, timeZone: TimeZone, strings: Strings
) -> [HistorySection] {
    let text = DateText(timeZone: timeZone)
    var days: [Date] = []
    var rows: [Date: [HistoryRow]] = [:]
    for c in conversations {
        let day = text.calendar.startOfDay(for: c.startedAt)
        if rows[day] == nil { days.append(day) }
        rows[day, default: []].append(
            HistoryRow(
                id: c.id, title: c.title, meta: strings.languageName(of: c.guest, in: .ar), time: text.time(c.startedAt)
            )
        )
    }
    return days.map { HistorySection(header: text.day($0, now: now, strings: strings), rows: rows[$0] ?? []) }
}

/// The day of `date` as the history's headers write it: `history.today`, `history.yesterday`, the weekday, day and
/// month for another day of the year of `now` (`الأحد 13 ديسمبر`), or the day, month and year (`13 ديسمبر 2025`).
/// Gregorian, the generic Arabic month names and Western digits, whatever the phone's region and calendar.
public func historyDay(_ date: Date, now: Date, timeZone: TimeZone, strings: Strings) -> String {
    DateText(timeZone: timeZone).day(date, now: now, strings: strings)
}

/// The saved conversation's title: its day as the history header writes it, ` · ` and its start time
/// (`اليوم · 14:20`).
public func savedTitle(startedAt: Date, now: Date, timeZone: TimeZone, strings: Strings) -> String {
    let text = DateText(timeZone: timeZone)
    return text.day(startedAt, now: now, strings: strings) + separator + text.time(startedAt)
}

/// The saved conversation's meta line: the two languages' Arabic names, mine first (`العربية · التركية`).
public func savedMeta(_ pair: LanguagePair, strings: Strings) -> String {
    strings.languageName(of: pair.mine, in: .ar) + separator + strings.languageName(of: pair.guest, in: .ar)
}

/// What `saved.copy` puts on the pasteboard and the share button offers: for each exchange its source line, its
/// translation line and an empty line, each ending with a newline; an exchange without translation gives its source
/// line and the empty line. The stored texts, never the drawn ones.
public func savedCopyText(_ exchanges: [SavedExchange]) -> String {
    exchanges.map { e in e.target.isEmpty ? "\(e.source)\n\n" : "\(e.source)\n\(e.target)\n\n" }.joined()
}

/// A space, a middle dot and a space.
private let separator = " \u{00B7} "

/// Dates in Arabic with Western digits on the Gregorian calendar, with explicit patterns, so that Linux and Apple
/// give the same text.
private struct DateText {
    let calendar: Calendar
    private let formatter: DateFormatter

    init(timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ar@numbers=latn")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
    }

    func day(_ date: Date, now: Date, strings: Strings) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return strings.get("history.today", .ar) }
        // The start of the day before: on a day whose midnight a clock change skipped, `today` is 01:00, and a day
        // earlier at 01:00 is not a start of day.
        if let before = calendar.date(byAdding: .day, value: -1, to: today), day == calendar.startOfDay(for: before) {
            return strings.get("history.yesterday", .ar)
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return format(date, sameYear ? "EEEE d MMMM" : "d MMMM y")
    }

    func time(_ date: Date) -> String { format(date, "HH:mm") }

    /// `date` in `pattern`, without the direction marks a platform may put in Arabic dates.
    private func format(_ date: Date, _ pattern: String) -> String {
        formatter.dateFormat = pattern
        let marks: Set<UInt32> = [0x200E, 0x200F, 0x061C]
        return String(String.UnicodeScalarView(formatter.string(from: date).unicodeScalars.filter { !marks.contains($0.value) }))
    }
}
