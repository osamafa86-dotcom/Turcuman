import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// The components drawn, each compared by eye with its Figma component board (spec §8), the reference frames of
/// design/reference/ios/ and the Android golden of the same name.
@MainActor
struct ComponentsSnapshotTests {
    private let s: Strings

    init() throws {
        let url = try #require(Bundle.main.url(forResource: "strings", withExtension: "json"))
        s = try Strings(json: Data(contentsOf: url))
    }

    /// The five states on the band as the conversation shows them: the guest half (Porcelain) above, the owner half
    /// (Ink) below, the seam over the line between them.
    @Test func seam() {
        let view = VStack(spacing: 0) {
            ForEach(SeamState.allCases, id: \.self) { state in
                Seam(state: state, label: "pause", onTap: {})
                    .background(
                        VStack(spacing: 0) {
                            Palette.of(.porcelain).surfaceBase
                            Palette.of(.ink).surfaceBase
                        })
            }
        }
        assertViewSnapshot("seam", of: view, mode: .ink)
    }

    /// Me and guest × live, recent, old, in Arabic (right to left) and Turkish (left to right), in each mode.
    @Test func utterance() {
        for mode in Mode.allCases {
            let view = VStack(spacing: 0) {
                Half(mode, .rightToLeft) {
                    ForEach(levels, id: \.self) { level in
                        UtteranceText(line: line(.me, .ar, "مرحبا، البيت لسّا للإيجار؟", level), speakerLabel: "me")
                    }
                    ForEach(levels, id: \.self) { level in
                        UtteranceText(line: line(.guest, .ar, "نعم، ما زال للإيجار.", level), speakerLabel: "guest")
                    }
                }
                Half(mode, .leftToRight) {
                    ForEach(levels, id: \.self) { level in
                        UtteranceText(line: line(.me, .tr, "Merhaba, ev hâlâ kiralık mı?", level), speakerLabel: "me")
                    }
                    ForEach(levels, id: \.self) { level in
                        UtteranceText(line: line(.guest, .tr, "Evet, hâlâ kiralık.", level), speakerLabel: "guest")
                    }
                }
            }
            assertViewSnapshot("utterance", of: view, mode: mode)
        }
    }

    /// The flagged pair: the Arabic line on the owner half (recent, then live with taps), the Turkish line on the
    /// guest half (recent, then live, no taps).
    @Test func utteranceFlagged() {
        let arabic = "ممكن أشوفه اليوم بعد القصر؟"
        let turkish = "Bugün saraydan sonra görebilir miyim?"
        let view = VStack(spacing: 0) {
            Half(.ink, .rightToLeft) {
                UtteranceText(line: line(.me, .ar, arabic, .recent, Flag(n: 1, start: 21, end: 26)), speakerLabel: "me")
                UtteranceText(
                    line: line(.me, .ar, arabic, .live, Flag(n: 1, start: 21, end: 26)), speakerLabel: "me",
                    flagActionLabel: { "fix \($0)" }, onFlagTap: { _ in })
            }
            Half(.porcelain, .leftToRight) {
                UtteranceText(line: line(.me, .tr, turkish, .recent, Flag(n: 1, start: 6, end: 14)), speakerLabel: "me")
                UtteranceText(line: line(.me, .tr, turkish, .live, Flag(n: 1, start: 6, end: 14)), speakerLabel: "me")
            }
        }
        assertViewSnapshot("utterance_flagged", of: view, mode: .ink)
    }

    /// Review Focus 5: an Arabic line with a Latin name and digits, and a long Turkish word, at the default size and
    /// at `.xxxLarge`. The name is flagged so the underline can be checked on the right glyphs.
    @Test func utteranceMixed() {
        let mixed = "اتصل بـ Mehmet Yılmaz على 0532 555 12 34"
        let view = VStack(spacing: 0) {
            Half(.ink, .rightToLeft) {
                UtteranceText(line: line(.guest, .ar, mixed, .old), speakerLabel: "guest")
                UtteranceText(line: line(.guest, .ar, mixed, .recent, Flag(n: 1, start: 8, end: 14)), speakerLabel: "guest")
                UtteranceText(
                    line: line(.me, .ar, mixed, .live, Flag(n: 1, start: 8, end: 14)), speakerLabel: "me",
                    onFlagTap: { _ in })
            }
            Half(.porcelain, .leftToRight) {
                UtteranceText(line: line(.me, .tr, "Mehmet Yılmaz'ı 0532 555 12 34'ten arayın.", .recent), speakerLabel: "me")
                UtteranceText(
                    line: line(
                        .me, .tr, "Çekoslovakyalılaştıramadıklarımızdanmışsınız, değil mi?", .live,
                        Flag(n: 1, start: 0, end: 44)),
                    speakerLabel: "me")
            }
        }
        assertViewSnapshot("utterance_mixed", of: view, mode: .ink)
        assertViewSnapshot("utterance_mixed", of: view, mode: .ink, dynamicType: .xxxLarge)
    }

    /// Ruling A38: numbers written in groups read left to right inside an Arabic line; a range with one hyphen is
    /// left to the bidirectional algorithm; the flag of the last Arabic line sits on its word.
    @Test func utteranceNumbers() {
        let spoken = "رقمي 0532 555 12 34 صحيح"
        let view = VStack(spacing: 0) {
            Half(.ink, .rightToLeft) {
                UtteranceText(line: line(.guest, .ar, "من 5-10 دقائق", .old), speakerLabel: "guest")
                UtteranceText(line: line(.guest, .ar, "اتصل على +90 532 555 12 34 غداً", .recent), speakerLabel: "guest")
                UtteranceText(
                    line: line(.me, .ar, spoken, .live, Flag(n: 1, start: 20, end: 24)), speakerLabel: "me",
                    onFlagTap: { _ in })
            }
            Half(.porcelain, .leftToRight) {
                UtteranceText(line: line(.me, .tr, "Numaram 0532 555 12 34.", .live), speakerLabel: "me")
            }
        }
        assertViewSnapshot("utterance_numbers", of: view, mode: .ink)
    }

    /// One caption per kind for the owner, the guest and no one, then the idle hint for each, in each mode.
    @Test func status() {
        let kinds: [CaptionKind] = [.listening, .translating, .reading, .paused, .offline, .ended, .limit]
        let speakers: [Who?] = [.me, .guest, nil]
        for mode in Mode.allCases {
            let view = Half(mode, .rightToLeft) {
                ForEach(kinds, id: \.self) { kind in
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(0..<speakers.count, id: \.self) { i in
                            StatusCaptionView(
                                caption: Caption(title: s.get(kind.key, .ar), kind: kind), speaker: speakers[i],
                                onTap: tap(for: kind))
                        }
                    }
                }
                ForEach(0..<speakers.count, id: \.self) { i in
                    StatusCaptionView(
                        caption: Caption(
                            title: s.get(CaptionKind.idle.key, .ar),
                            body: s.get("idle.body", .ar, ["guestLanguage": s.languageName(of: .tr, in: .ar)]),
                            kind: .idle),
                        speaker: speakers[i]
                    )
                    .frame(maxWidth: .infinity)
                }
            }
            assertViewSnapshot("status", of: view, mode: mode)
        }
    }

    /// Every chip and button, enabled and disabled where it can be, in each mode; then at `.xxxLarge` in Ink, each
    /// control on a row of its own so that it has the width it needs: a label wraps and its control grows, never
    /// cut and never over its neighbour.
    @Test func controls() {
        for mode in Mode.allCases {
            assertViewSnapshot("controls", of: controlsSample(mode, stacked: false), mode: mode)
        }
        assertViewSnapshot("controls", of: controlsSample(.ink, stacked: true), mode: .ink, dynamicType: .xxxLarge)
    }

    private func controlsSample(_ mode: Mode, stacked: Bool) -> some View {
        let row = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        return Half(mode, .rightToLeft) {
            row {
                LanguageChip(label: s.languageName(of: .ar, in: .ar), action: {})
                LanguageChip(label: s.languageName(of: .tr, in: .tr), action: {})
                    .environment(\.layoutDirection, .leftToRight)
            }
            row {
                ChoiceChip(label: "العصر", selected: false, action: {})
                ChoiceChip(label: "الظهر", selected: true, action: {})
                ChoiceChip(label: s.get("fix.own", .ar), selected: false, action: {})
            }
            HStack(spacing: 8) {
                IconButton(icon: "history", tonal: false, label: s.get("history.title", .ar), action: {})
                IconButton(icon: "speaker", tonal: true, label: s.get("a11y.replay", .ar), action: {})
                IconButton(icon: "speaker", tonal: false, label: s.get("a11y.replay", .ar), enabled: false, action: {})
                IconButton(icon: "speaker", tonal: true, label: s.get("a11y.replay", .ar), enabled: false, action: {})
            }
            ForEach([true, false], id: \.self) { enabled in
                row {
                    PrimaryButton(label: s.get("welcome.start", .ar), enabled: enabled, action: {})
                    SecondaryButton(label: s.get("fix.correct", .ar), enabled: enabled, action: {})
                    QuietButton(label: s.get("mic.later", .ar), enabled: enabled, action: {})
                }
            }
            SecondaryButton(label: s.get("settings.save", .ar), fullWidth: true, action: {})
        }
    }

    /// The talk button at rest and held for both roles, and the listen button in its five states, in each mode.
    @Test func talkListen() {
        for mode in Mode.allCases {
            let view = Half(mode, .rightToLeft) {
                HStack(spacing: 0) {
                    TalkButton(role: .me, held: false, label: "talk", onHold: { _ in })
                    TalkButton(role: .me, held: true, label: "talk", onHold: { _ in })
                    TalkButton(role: .guest, held: false, label: "talk", onHold: { _ in })
                }
                HStack(spacing: 0) {
                    TalkButton(role: .guest, held: true, label: "talk", onHold: { _ in })
                }
                HStack(spacing: 8) {
                    ForEach([SeamState.idle, .me, .guest], id: \.self) { state in
                        ListenButton(state: state, label: "listen", onTap: {})
                    }
                }
                HStack(spacing: 8) {
                    ForEach([SeamState.paused, .off], id: \.self) { state in
                        ListenButton(state: state, label: "listen", onTap: {})
                    }
                }
            }
            assertViewSnapshot("talk_listen", of: view, mode: mode)
        }
    }

    /// Every row, the search field empty and filled, and the bar of an inner screen with and without a trailing
    /// control, in each mode; then at `.xxxLarge` in Ink, where only a session's title and the search field stay on
    /// one line.
    @Test func rows() {
        for mode in Mode.allCases {
            assertViewSnapshot("rows", of: rowsSample(mode), mode: mode)
        }
        assertViewSnapshot("rows", of: rowsSample(.ink), mode: .ink, dynamicType: .xxxLarge)
    }

    private func rowsSample(_ mode: Mode) -> some View {
        Half(mode, .rightToLeft, padding: 0) {
            NavBar(title: s.get("settings.title", .ar), backLabel: s.get("a11y.back", .ar), onBack: {})
            NavBar(title: s.get("history.title", .ar), backLabel: s.get("a11y.back", .ar), onBack: {}) {
                IconButton(icon: "trash", tonal: false, label: s.get("a11y.delete", .ar), action: {})
            }
            VStack(spacing: 8) {
                SearchField(text: .constant(""), placeholder: s.get("history.search", .ar))
                SearchField(text: .constant("البيت"), placeholder: s.get("history.search", .ar))
                VStack(spacing: 0) {
                    SessionRow(title: "مرحبا، البيت لسّا للإيجار؟", meta: "التركية · 12 دقيقة", time: "14:20", action: {})
                    SettingRow(label: s.get("settings.speak", .ar), accessory: .toggle(true), action: {})
                    SettingRow(label: s.get("settings.save", .ar), accessory: .toggle(false), action: {})
                    SettingRow(
                        label: s.get("settings.rate", .ar), accessory: .value(s.get("settings.rate.normal", .ar)),
                        action: {})
                    SettingRow(label: s.get("settings.deleteAll", .ar), danger: true, action: {})
                    LanguageRow(
                        name: s.languageName(of: .tr, in: .ar), native: s.languageName(of: .tr, in: .tr),
                        selected: true, action: {})
                    LanguageRow(
                        name: s.languageName(of: .en, in: .ar), native: s.languageName(of: .en, in: .en),
                        selected: false, action: {})
                    Group {
                        LanguageRow(name: s.languageName(of: .tr, in: .tr), selected: true, action: {})
                        LanguageRow(name: s.languageName(of: .en, in: .en), selected: false, action: {})
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
            .padding(.horizontal, 24)
        }
    }

    /// 06 Fix a word: the sheet over the content of a 440 pt half, in each mode.
    @Test func halfSheet() {
        for mode in Mode.allCases {
            let view = SheetSample(mode: mode, tall: false, anchor: .top, strings: s)
            assertViewSnapshot("half_sheet", of: view, mode: mode)
        }
    }

    /// Content taller than the half scrolls under the handle: at its start, and scrolled to its end.
    @Test func halfSheetTall() {
        assertViewSnapshot("half_sheet_tall", of: SheetSample(mode: .ink, tall: true, anchor: .top, strings: s), mode: .ink)
        assertViewSnapshot(
            "half_sheet_tall_end", of: SheetSample(mode: .ink, tall: true, anchor: .bottom, strings: s), mode: .ink)
    }

    /// Live and past, me and guest, with a flag and with a grouped number, replay enabled, disabled and absent, in
    /// each mode.
    @Test func exchange() {
        let replay = s.get("a11y.replay", .ar)
        for mode in Mode.allCases {
            let view = Half(mode, .rightToLeft) {
                ExchangeBlock(
                    role: .me, text: "ممكن أشوفه اليوم بعد القصر؟", flags: [Flag(n: 1, start: 21, end: 26)],
                    otherLanguage: "Bugün saraydan sonra görebilir miyim?", otherFlags: [Flag(n: 1, start: 6, end: 14)],
                    live: false, replayLabel: replay, onReplay: {}, onFlagTap: { _ in })
                ExchangeBlock(
                    role: .guest, text: "طبعاً، هل الساعة الخامسة مناسبة لك؟", otherLanguage: "Tabii, beşte olur mu?",
                    live: true, replayLabel: replay, onReplay: {})
                ExchangeBlock(
                    role: .guest, text: "رقمي 0532 555 12 34", otherLanguage: "Numaram 0532 555 12 34.",
                    live: false, replayLabel: replay, onReplay: nil)
                ExchangeBlock(
                    role: .me, text: "مرحبا، البيت لسّا للإيجار؟", otherLanguage: "Merhaba, ev hâlâ kiralık mı?",
                    live: false, replayLabel: replay, replayEnabled: false, onReplay: {})
                ExchangeBlock(
                    role: .me, text: "اتصل على +90 532 555 12 34 غداً", otherLanguage: "",
                    live: false, replayLabel: replay, onReplay: {})
            }
            assertViewSnapshot("exchange", of: view, mode: mode)
        }
    }

    private var levels: [Level] { [.live, .recent, .old] }

    /// The ended caption is the one a caller makes a button.
    private func tap(for kind: CaptionKind) -> (() -> Void)? {
        kind == .ended ? {} : nil
    }

    private func line(_ who: Who, _ lang: Lang, _ text: String, _ level: Level, _ flags: Flag...) -> Line {
        Line(id: "u", role: who, lang: lang, text: text, flags: flags, level: level, failed: false)
    }
}

/// A half of the screen in `mode`, laid out in `direction`, `padding` from its edges, its children 16 pt apart.
private struct Half<Content: View>: View {
    let mode: Mode
    let direction: LayoutDirection
    let padding: CGFloat
    let content: Content

    init(_ mode: Mode, _ direction: LayoutDirection, padding: CGFloat = 24, @ViewBuilder content: () -> Content) {
        self.mode = mode
        self.direction = direction
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        ThemeScope(mode) {
            VStack(alignment: .leading, spacing: 16) {
                content
            }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.of(mode).surfaceBase)
            .environment(\.layoutDirection, direction)
        }
    }
}

/// The owner half of 06 Fix a word, 440 pt high: the language chip, and the sheet over it with the flagged line,
/// the other words and the confirm button. `tall` adds rows until the content is taller than the half.
private struct SheetSample: View {
    let mode: Mode
    let tall: Bool
    let anchor: UnitPoint
    let strings: Strings

    var body: some View {
        ThemeScope(mode) {
            ZStack(alignment: .topLeading) {
                Palette.of(mode).surfaceBase
                LanguageChip(label: strings.languageName(of: .ar, in: .ar), action: {})
                    .padding(16)
                HalfSheet(isPresented: .constant(true), closeLabel: strings.get("a11y.close", .ar), scrollAnchor: anchor) {
                    UtteranceText(
                        line: Line(
                            id: "u", role: .me, lang: .ar, text: "ممكن أشوفه اليوم بعد القصر؟",
                            flags: [Flag(n: 1, start: 21, end: 26)], level: .recent, failed: false),
                        speakerLabel: "me")
                    HStack(spacing: 8) {
                        ChoiceChip(label: "العصر", selected: false, action: {})
                        ChoiceChip(label: "الظهر", selected: false, action: {})
                        ChoiceChip(label: strings.get("fix.own", .ar), selected: false, action: {})
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if tall {
                        ForEach(1...6, id: \.self) { i in
                            LanguageRow(name: "\(i)", selected: i == 1, action: {})
                        }
                    }
                    SecondaryButton(label: strings.get("fix.correct", .ar), fullWidth: true, action: {})
                }
                .padding(.top, 76)
            }
            .frame(height: 440)
            .environment(\.layoutDirection, .rightToLeft)
        }
    }
}
