import Foundation
import Observation
import SwiftUI
import TercumanCore
import Testing
import UIKit
@testable import Tercuman

/// The conversation screen's sheets, talk buttons and handheld layout hosted in a window, read and driven through
/// their accessibility elements (what VoiceOver gets), as the Android `SheetsTest`. Real touches are the UI tests'.
@MainActor
@Suite(.serialized)
struct SheetsTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    private var own: String { s.get("fix.own", .ar) }
    private var confirm: String { s.get("a11y.fix.confirm", .ar) }
    private var mineTitle: String { s.get("languages.mine.title", .ar) }
    private func guestTitle(_ lang: Lang = .tr) -> String { s.get("languages.guest.title", lang) }

    private var rentDialogue: ConversationUi {
        get throws {
            ConversationSamples.ui(
                try ConversationSamples.replayed("rent-dialogue"), seam: .idle, canReplayForGuest: true, strings: s)
        }
    }

    private func host(_ box: ScreenBox, _ log: ActionLog, size: CGSize = CGSize(width: 402, height: 874),
                      dynamicType: DynamicTypeSize = .large) async -> Hosted<some View> {
        let hosted = Hosted(
            BoxedScreen(box: box, strings: s, actions: .recording(into: log)).environment(\.dynamicTypeSize, dynamicType),
            size: size)
        await hosted.settle()
        return hosted
    }

    // MARK: - The fix sheet

    @Test func choosingAnAlternativeCallsChooseFixAndTheCorrectButtonKeepWord() async throws {
        let log = ActionLog()
        let hosted = await host(ScreenBox(try ConversationSamples.fixUi(strings: s)), log)
        defer { hosted.close() }
        // The sheet is in the owner half and shows the sentence as heard.
        let heard = try #require(hosted.elements().first { $0.label == s.get("fix.heard", .ar) }, "\(hosted.tree())")
        #expect(heard.frame.minY > hosted.size.height / 2, "\(heard.frame)")
        #expect(hosted.elements().contains { $0.label == "ممكن أشوفه اليوم بعد القصر؟" }, "\(hosted.tree())")

        #expect(try #require(hosted.button("العصر"), "\(hosted.tree())").activate())
        #expect(log.calls == ["chooseFix العصر"])
        #expect(try #require(hosted.button(s.get("fix.correct", .ar))).activate())
        #expect(log.calls == ["chooseFix العصر", "keepWord"])
    }

    /// Every element a screen reader is offered inside a sheet has a name: the sheet's surface, which takes the taps
    /// between its controls, is not one of them. A tap on that surface still leaves the sheet open (UI test 1).
    @Test(arguments: [true, false])
    func everyElementOfTheSheetHasAName(optionsArrived: Bool) async throws {
        let hosted = await host(
            ScreenBox(try ConversationSamples.fixUi(options: optionsArrived, strings: s)), ActionLog())
        defer { hosted.close() }
        let sheet = try #require(hosted.tree().first { $0.isContainer && $0.identifier == "sheet" }, "\(hosted.tree())")
        let inside = sheet.descendants.filter { !$0.isContainer }
        #expect(inside.count >= 5, "\(sheet)")
        #expect(inside.allSatisfy { !$0.label.isEmpty }, "\(inside.map { "\($0.label)|\($0.traits.rawValue)" })")
    }

    /// The progress row is named with the words it is given (the system's); given none, it is hidden from the screen
    /// reader rather than offered with no name.
    @Test func theProgressRowIsHiddenWhenTheSystemGivesNoWords() async throws {
        let named = Hosted(ThemeScope(.ink) { ProgressRow(name: "words of the system") })
        await named.settle()
        #expect(named.elements().map(\.label) == ["words of the system"], "\(named.tree())")
        #expect(named.elements().first?.identifier == "fix.progress")
        named.close()

        let unnamed = Hosted(ThemeScope(.ink) { ProgressRow(name: "") })
        defer { unnamed.close() }
        await unnamed.settle()
        #expect(unnamed.elements().isEmpty, "\(unnamed.tree())")
    }

    @Test func typeItMyselfShowsAFieldWhoseConfirmSendsTheTypedWordAndRefusesABlankOne() async throws {
        let log = ActionLog()
        let hosted = await host(ScreenBox(try ConversationSamples.fixUi(strings: s)), log)
        defer { hosted.close() }
        #expect(hosted.button(confirm) == nil)
        #expect(try #require(hosted.button(own)).activate())
        await hosted.settle()
        #expect(hosted.elements().contains { $0.label == own && !$0.isButton }, "no field in \(hosted.tree())")
        let field = try #require(textFields(in: hosted.host.view).first)

        // Empty, then blanks: the confirm button is disabled and sends nothing.
        #expect(try #require(hosted.button(confirm)).isEnabled == false)
        _ = hosted.button(confirm)?.activate()
        try await type("   ", into: field, hosted)
        #expect(try #require(hosted.button(confirm)).isEnabled == false)
        _ = hosted.button(confirm)?.activate()
        #expect(log.calls.isEmpty)

        try await type("العصر", into: field, hosted)
        #expect(try #require(hosted.button(confirm)).isEnabled)
        #expect(try #require(hosted.button(confirm)).activate())
        #expect(log.calls == ["chooseFix العصر"])
    }

    @Test func theFieldTakesAtMost200Characters() async throws {
        let log = ActionLog()
        let hosted = await host(ScreenBox(try ConversationSamples.fixUi(strings: s)), log)
        defer { hosted.close() }
        #expect(try #require(hosted.button(own)).activate())
        await hosted.settle()
        let field = try #require(textFields(in: hosted.host.view).first)
        try await type(String(repeating: "ب", count: 250), into: field, hosted)
        #expect(field.text == String(repeating: "ب", count: 200))
        #expect(try #require(hosted.button(confirm)).activate())
        #expect(log.calls == ["chooseFix \(String(repeating: "ب", count: 200))"])
    }

    @Test func theSheetShowsAProgressRowUntilTheTwoOptionsArrive() async throws {
        let box = ScreenBox(try ConversationSamples.fixUi(options: false, strings: s))
        let hosted = await host(box, ActionLog())
        defer { hosted.close() }
        // For a screen reader the row says what the system says for an indeterminate progress (ruling I55): the name
        // of a spinning `UIActivityIndicatorView`, no text of the app's (not the question, which was just read), and it
        // is not marked as updating, since it is still.
        let progress = try #require(hosted.elements().first { $0.identifier == "fix.progress" }, "\(hosted.tree())")
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        let system = spinner.accessibilityLabel ?? ""
        spinner.stopAnimating()
        #expect(!system.isEmpty, "the system names a spinning indicator")
        #expect(progress.label == system, "row: '\(progress.label)', system: '\(system)'")
        #expect(progress.label != s.get("fix.question", .ar))
        #expect(!progress.traits.contains(.updatesFrequently))
        #expect(hosted.elements().contains { $0.label == "ممكن أشوفه اليوم بعد القصر؟" })
        #expect(hosted.button("العصر") == nil)
        #expect(hosted.button("الظهر") == nil)
        #expect(hosted.button(own) != nil)

        box.ui = try ConversationSamples.fixUi(strings: s)
        await hosted.settle()
        #expect(!hosted.elements().contains { $0.identifier == "fix.progress" })
        #expect(hosted.button("العصر") != nil)
        #expect(hosted.button("الظهر") != nil)
    }

    /// The typed word survives a switch of layout while typing (the sheet is then drawn in the handheld screen).
    @Test func theTypedWordSurvivesASwitchOfLayout() async throws {
        let log = ActionLog()
        let box = ScreenBox(try ConversationSamples.fixUi(strings: s))
        let hosted = await host(box, log)
        defer { hosted.close() }
        #expect(try #require(hosted.button(own)).activate())
        await hosted.settle()
        try await type("العصر", into: try #require(textFields(in: hosted.host.view).first), hosted)
        box.ui.handheld = true
        await hosted.settle()
        let field = try #require(textFields(in: hosted.host.view).first, "\(hosted.tree())")
        #expect(field.text == "العصر")
        #expect(try #require(hosted.button(confirm)).activate())
        #expect(log.calls == ["chooseFix العصر"])
    }

    /// A57: at Dynamic Type `.xxxLarge`, and on a short screen, the sheet scrolls under its handle to the field, its
    /// confirm button and `fix.correct`, each of which can be brought into view.
    @Test(arguments: [0, 1])
    func theFieldItsConfirmAndTheCorrectButtonCanEachBeReached(variant: Int) async throws {
        // 0: the reference phone at the largest text size the conversation allows before accessibility sizes;
        // 1: 402×560 pt, about what a half keeps on a phone once the keyboard takes its share.
        let size = variant == 0 ? CGSize(width: 402, height: 874) : CGSize(width: 402, height: 560)
        let dynamicType: DynamicTypeSize = variant == 0 ? .xxxLarge : .large
        let hosted = await host(ScreenBox(try ConversationSamples.fixUi(strings: s)), ActionLog(), size: size, dynamicType: dynamicType)
        defer { hosted.close() }
        #expect(try #require(hosted.button(own), "\(hosted.tree())").activate())
        await hosted.settle()
        let field = try #require(textFields(in: hosted.host.view).first)
        let scroll = try #require(enclosingScrollView(of: field), "the field is not in the sheet's scroll view")
        #expect(scroll.contentSize.height > scroll.bounds.height + 1, "the sheet fits: \(scroll.contentSize) in \(scroll.bounds)")
        let targets: [(String, (A11yElement) -> Bool)] = [
            ("field", { $0.label == own && !$0.isButton }),
            ("confirm", { $0.isButton && $0.label == confirm }),
            ("correct", { $0.isButton && $0.label == s.get("fix.correct", .ar) }),
        ]
        for (name, matches) in targets {
            let before = try #require(hosted.elements().first(where: matches), "no \(name)")
            scroll.scrollRectToVisible(scroll.convert(before.frame, from: nil), animated: false)
            await hosted.settle()
            let after = try #require(hosted.elements().first(where: matches)).frame
            let visible = scroll.convert(scroll.bounds, to: nil).insetBy(dx: -1, dy: -1)
            #expect(visible.contains(after), "\(name) at \(after), the sheet shows \(visible)")
            #expect(after.minY >= hosted.size.height / 2 && after.maxY <= hosted.size.height, "\(name) at \(after)")
        }
    }

    // MARK: - The language sheets

    @Test func choosingAGuestLanguageSetsItAndClosesTheSheetAndTheSelectedOneOnlyClosesIt() async throws {
        let log = ActionLog()
        let hosted = await host(ScreenBox(try rentDialogue), log)
        defer { hosted.close() }
        // The owner's sheet, in the owner half: Arabic is selected and only closes it.
        #expect(try #require(hosted.tree().half(.owner)?.button("العربية")).activate())
        await hosted.settle()
        let title = try #require(hosted.elements().first { $0.label == mineTitle }, "\(hosted.tree())")
        #expect(title.frame.minY > hosted.size.height / 2)
        #expect(hosted.elements().contains { $0.label == s.get("languages.more", .ar) })
        let rows = hosted.elements().filter { $0.isButton && $0.traits.contains(.selected) }.map(\.label)
        #expect(rows.contains("العربية"), "\(rows)")
        #expect(rows.contains { $0.contains("التركية") }, "\(rows)")
        let arabic = try #require(hosted.elements().first { $0.isButton && $0.label == "العربية" && $0.traits.contains(.selected) })
        #expect(arabic.activate())
        await hosted.settle()
        #expect(!hosted.elements().contains { $0.label == mineTitle })
        #expect(log.calls.isEmpty)

        #expect(try #require(hosted.tree().half(.owner)?.button("العربية")).activate())
        await hosted.settle()
        let english = try #require(hosted.elements().first { $0.isButton && $0.label.contains("الإنجليزية") }, "\(hosted.tree())")
        #expect(english.activate())
        await hosted.settle()
        #expect(log.calls == ["setGuestLanguage en"])
        #expect(!hosted.elements().contains { $0.label == mineTitle })

        // The guest's sheet, in Turkish, inside the guest half: Türkçe is selected and only closes it.
        #expect(try #require(hosted.tree().half(.guest)?.button("Türkçe")).activate())
        await hosted.settle()
        let guest = try #require(hosted.elements().first { $0.label == guestTitle() }, "\(hosted.tree())")
        #expect(guest.frame.maxY < hosted.size.height / 2)
        #expect(hosted.elements().contains { $0.label == s.get("languages.more", .tr) })
        let turkish = try #require(hosted.elements().first { $0.isButton && $0.label == "Türkçe" && $0.traits.contains(.selected) })
        #expect(turkish.activate())
        await hosted.settle()
        #expect(!hosted.elements().contains { $0.label == guestTitle() })
        #expect(log.calls == ["setGuestLanguage en"])

        #expect(try #require(hosted.tree().half(.guest)?.button("Türkçe")).activate())
        await hosted.settle()
        #expect(try #require(hosted.button("English"), "\(hosted.tree())").activate())
        await hosted.settle()
        #expect(log.calls == ["setGuestLanguage en", "setGuestLanguage en"])
        #expect(!hosted.elements().contains { $0.label == guestTitle() })
    }

    @Test func withEnglishAsTheGuestLanguageTheGuestsSheetIsInEnglish() async throws {
        var ui = ConversationSamples.ui(ConversationState(connection: .online), seam: .idle, strings: s)
        ui.pair = LanguagePair(mine: .ar, guest: .en)
        let hosted = await host(ScreenBox(ui), ActionLog())
        defer { hosted.close() }
        #expect(try #require(hosted.button("English"), "\(hosted.tree())").activate())
        await hosted.settle()
        #expect(hosted.elements().contains { $0.label == "The language you speak" }, "\(hosted.tree())")
        #expect(hosted.elements().contains { $0.label == "More languages are coming soon." })
    }

    @Test func aFixThatOpensClosesALanguageSheetForGood() async throws {
        var withoutFix = try ConversationSamples.fixUi(strings: s)
        withoutFix.fix = nil
        let box = ScreenBox(withoutFix)
        let hosted = await host(box, ActionLog())
        defer { hosted.close() }
        #expect(try #require(hosted.tree().half(.guest)?.button("Türkçe")).activate())
        await hosted.settle()
        #expect(hosted.elements().contains { $0.label == guestTitle() })

        box.ui = try ConversationSamples.fixUi(strings: s)
        await hosted.settle()
        #expect(hosted.elements().contains { $0.label == s.get("fix.heard", .ar) }, "\(hosted.tree())")
        #expect(!hosted.elements().contains { $0.label == guestTitle() })

        // The fix sheet closes: no language sheet comes back.
        box.ui = withoutFix
        await hosted.settle()
        #expect(!hosted.elements().contains { $0.label == guestTitle() || $0.label == mineTitle }, "\(hosted.tree())")
    }

    @Test func aSwitchOfLayoutClosesALanguageSheet() async throws {
        for (side, chip, title) in [(Side.owner, "العربية", mineTitle), (.guest, "Türkçe", guestTitle())] {
            let box = ScreenBox(try rentDialogue)
            let hosted = await host(box, ActionLog())
            defer { hosted.close() }
            #expect(try #require(hosted.tree().half(side)?.button(chip)).activate())
            await hosted.settle()
            #expect(hosted.elements().contains { $0.label == title })
            box.ui.handheld = true
            await hosted.settle()
            #expect(!hosted.elements().contains { $0.label == title || $0.label == mineTitle }, "\(hosted.tree())")
        }
    }

    /// The escape gesture (two fingers drawing a Z) closes a sheet, as the scrim does.
    @Test func theEscapeGestureClosesASheet() async throws {
        let log = ActionLog()
        let hosted = await host(ScreenBox(try rentDialogue), log)
        defer { hosted.close() }
        #expect(try #require(hosted.tree().half(.guest)?.button("Türkçe")).activate())
        await hosted.settle()
        let sheet = try #require(hosted.tree().first { $0.isContainer && $0.identifier == "sheet" }, "\(hosted.tree())")
        #expect(sheet.object.accessibilityPerformEscape())
        await hosted.settle()
        #expect(!hosted.elements().contains { $0.label == guestTitle() })
        hosted.close()

        let fix = await host(ScreenBox(try ConversationSamples.fixUi(strings: s)), log)
        defer { fix.close() }
        let fixSheet = try #require(fix.tree().first { $0.isContainer && $0.identifier == "sheet" }, "\(fix.tree())")
        #expect(fixSheet.object.accessibilityPerformEscape())
        #expect(log.calls == ["dismissFix"])
    }

    // MARK: - Push-to-talk

    private var pttUi: ConversationUi {
        get {
            var ui = ConversationSamples.ui(ConversationState(connection: .online), seam: .off, strings: s)
            ui.mode = .ptt
            return ui
        }
    }

    @Test func theGuestsTalkButtonHoldsAndReleasesOnceAndOnlyOneButtonIsDownAtATime() async throws {
        let log = ActionLog()
        let hosted = await host(ScreenBox(pttUi), log)
        defer { hosted.close() }
        let guest = try #require(hosted.tree().half(.guest)?.button(s.get("ptt.hold", .tr)), "\(hosted.tree())")
        #expect(guest.frame.maxY < hosted.size.height / 2)
        #expect(guest.activate())
        await hosted.settle()
        #expect(log.calls == ["talk guest true"])
        // While held the button says "release", in the guest's language; the owner's cannot go down meanwhile.
        let held = try #require(hosted.tree().half(.guest)?.button(s.get("ptt.release", .tr)), "\(hosted.tree())")
        #expect(try #require(hosted.tree().half(.owner)?.button(s.get("ptt.hold", .ar))).activate())
        await hosted.settle()
        #expect(log.calls == ["talk guest true"])
        #expect(held.activate())
        await hosted.settle()
        #expect(log.calls == ["talk guest true", "talk guest false"])
        #expect(hosted.tree().half(.guest)?.button(s.get("ptt.hold", .tr)) != nil)

        #expect(try #require(hosted.tree().half(.owner)?.button(s.get("ptt.hold", .ar))).activate())
        await hosted.settle()
        #expect(try #require(hosted.tree().half(.owner)?.button(s.get("ptt.release", .ar))).activate())
        #expect(log.calls == ["talk guest true", "talk guest false", "talk me true", "talk me false"])
    }

    /// A hold begun by the screen reader ends once when the button leaves the screen (push-to-talk turned off), as a
    /// finger's does: back on screen the button reads "hold" again, and exactly one release was sent.
    @Test func aScreenReadersHoldEndsOnceWhenTheButtonLeavesTheScreen() async throws {
        let box = ScreenBox(pttUi)
        let log = ActionLog()
        let hosted = await host(box, log)
        defer { hosted.close() }
        let hold = s.get("ptt.hold", .tr)
        #expect(try #require(hosted.tree().half(.guest)?.button(hold), "\(hosted.tree())").activate())
        await hosted.settle()
        #expect(log.calls == ["talk guest true"])
        #expect(hosted.tree().half(.guest)?.button(s.get("ptt.release", .tr)) != nil, "\(hosted.tree())")

        box.ui.mode = .auto
        await hosted.settle()
        #expect(hosted.tree().half(.guest)?.button(hold) == nil, "the button is gone: \(hosted.tree())")
        box.ui.mode = .ptt
        await hosted.settle()
        #expect(hosted.tree().half(.guest)?.button(hold) != nil, "\(hosted.tree())")
        #expect(hosted.tree().half(.guest)?.button(s.get("ptt.release", .tr)) == nil)
        #expect(log.calls == ["talk guest true", "talk guest false"])
        // The other button is free again: a press of the owner's is taken.
        #expect(try #require(hosted.tree().half(.owner)?.button(s.get("ptt.hold", .ar))).activate())
        #expect(log.calls == ["talk guest true", "talk guest false", "talk me true"])
    }

    /// A46: in push-to-talk mode a press is how a paused session resumes, so the buttons stay usable while paused.
    @Test func theTalkButtonsStayUsableWhilePaused() async throws {
        var ui = ConversationSamples.ui(ConversationState(connection: .online, phase: .paused), seam: .off, strings: s)
        ui.mode = .ptt
        let log = ActionLog()
        let hosted = await host(ScreenBox(ui), log)
        defer { hosted.close() }
        let button = try #require(hosted.tree().half(.owner)?.button(s.get("ptt.hold", .ar)), "\(hosted.tree())")
        #expect(button.isEnabled)
        #expect(button.activate())
        #expect(log.calls == ["talk me true"])
    }

    // MARK: - Handheld

    @Test func handheldTheListenButtonTheLayoutButtonAndTheChips() async throws {
        let log = ActionLog()
        var ui = try rentDialogue
        ui.handheld = true
        let hosted = await host(ScreenBox(ui), log)
        defer { hosted.close() }
        #expect(try #require(hosted.button(s.get("a11y.pause", .ar)), "\(hosted.tree())").activate())
        #expect(try #require(hosted.button(s.get("a11y.layout.toFacing", .ar))).activate())
        #expect(try #require(hosted.button(s.get("history.title", .ar))).activate())
        #expect(try #require(hosted.button(s.get("settings.title", .ar))).activate())
        #expect(log.calls == ["toggleListening", "toggleLayout", "openHistory", "openSettings"])

        // A56: both chips open the owner's sheet; the guest's own sheet is never drawn here.
        for chip in ["Türkçe", "العربية"] {
            #expect(try #require(hosted.button(chip), "\(hosted.tree())").activate())
            await hosted.settle()
            #expect(hosted.elements().contains { $0.label == mineTitle }, "\(chip): \(hosted.tree())")
            #expect(!hosted.elements().contains { $0.label == guestTitle(.tr) || $0.label == guestTitle(.en) })
            let english = try #require(hosted.elements().first { $0.isButton && $0.label.contains("الإنجليزية") })
            #expect(english.activate())
            await hosted.settle()
            #expect(!hosted.elements().contains { $0.label == mineTitle })
        }
        #expect(log.calls.suffix(2) == ["setGuestLanguage en", "setGuestLanguage en"])
    }

    @Test func handheldAnExchangeIsOneElementWhoseFixActionOpensTheFixAndItsReplaySpeaksTheTranslation() async throws {
        let flagged = ConversationSamples.said(
            "u5", .me, "العصر؟ تمام", "İkindi mi? Tamam", sourceFlags: [Flag(n: 1, start: 0, end: 5)])
        var state = try ConversationSamples.replayed("rent-dialogue")
        state.utterances.append(flagged)
        var ui = ConversationSamples.ui(state, seam: .idle, canReplayForGuest: true, strings: s)
        ui.handheld = true
        let log = ActionLog()
        let box = ScreenBox(ui)
        let hosted = await host(box, log)
        defer { hosted.close() }

        let me = s.get("a11y.speaker.me", .ar)
        let exchange = try #require(
            hosted.elements().first { $0.label == "\(me), \(flagged.source), \(flagged.target)" }, "\(hosted.tree())")
        #expect(!exchange.isButton)
        let actions = exchange.customActions
        #expect(actions.map(\.name) == ["\(s.get("a11y.fix", .ar)) العصر"])
        #expect(try #require(actions.first).perform())
        #expect(log.calls == ["openFix u5 1"])
        // The guest's exchanges have no fix action.
        let them = s.get("a11y.speaker.guest", .ar)
        let theirs = try #require(hosted.elements().first { $0.label.hasPrefix("\(them), ") })
        #expect(theirs.customActions.isEmpty)

        // The replay button is its own element: the newest exchange's speaks the Turkish of the owner's sentence.
        let replays = hosted.elements().filter { $0.isButton && $0.label == s.get("a11y.replay", .ar) }
        #expect(replays.count == 5)
        let newest = try #require(replays.min { abs($0.frame.midY - exchange.frame.minY) < abs($1.frame.midY - exchange.frame.minY) })
        #expect(newest.isEnabled)
        #expect(newest.activate())
        #expect(log.replays.count == 1)
        #expect(log.replays.first?.text == flagged.target)
        #expect(log.replays.first?.lang == .tr)

        // Replay is disabled while replay is not possible.
        box.ui.canReplay = false
        await hosted.settle()
        #expect(hosted.elements().filter { $0.isButton && $0.label == s.get("a11y.replay", .ar) }.allSatisfy { !$0.isEnabled })
    }

    @Test func handheldReplayIsDisabledForATranslationOver2000CharactersAndEnabledAt2000() async throws {
        func ui(_ n: Int) -> ConversationUi {
            let state = ConversationState(
                connection: .online,
                utterances: [ConversationSamples.said("u1", .me, "مرحبا", String(repeating: "a", count: n))])
            var ui = ConversationSamples.ui(state, seam: .idle, canReplayForGuest: true, strings: s)
            ui.handheld = true
            return ui
        }
        let log = ActionLog()
        let box = ScreenBox(ui(2001))
        let hosted = await host(box, log)
        defer { hosted.close() }
        let replay = s.get("a11y.replay", .ar)
        #expect(try #require(hosted.button(replay), "\(hosted.tree())").isEnabled == false)
        box.ui = ui(2000)
        await hosted.settle()
        let button = try #require(hosted.button(replay))
        #expect(button.isEnabled)
        #expect(button.activate())
        #expect(log.replays.map { $0.text } == [String(repeating: "a", count: 2000)])
        #expect(log.replays.map { $0.lang } == [.tr])
    }

    /// A38: what leaves the screen (a replay, what a screen reader reads) is the text as stored, never the drawn one
    /// with its isolates and no-break spaces.
    @Test func replayOfALineHoldingAGroupedNumberCarriesTheTextAsStored() async throws {
        let numbered = ConversationSamples.said("u1", .guest, "Numaram 0532 555 12 34.", "رقمي 0532 555 12 34.")
        var ui = ConversationSamples.ui(
            ConversationState(connection: .online, utterances: [numbered]), seam: .idle, canReplayForGuest: true,
            strings: s)
        ui.handheld = true
        let log = ActionLog()
        let hosted = await host(ScreenBox(ui), log)
        defer { hosted.close() }
        #expect(try #require(hosted.button(s.get("a11y.replay", .ar)), "\(hosted.tree())").activate())
        let replayed = try #require(log.replays.first)
        #expect(replayed.text == numbered.target)
        #expect(replayed.lang == .ar)
        let marks: [Character] = ["\u{2066}", "\u{2069}", "\u{00A0}"]
        #expect(!replayed.text.contains { marks.contains($0) })
        for element in hosted.elements() {
            #expect(!element.label.contains { marks.contains($0) }, "\(element.label)")
        }
    }

    @Test func handheldPushToTalkEachButtonSendsItsOwnWhoAndAnEndedConnectionRestartsFromTheCaption() async throws {
        var ui = pttUi
        ui.handheld = true
        let log = ActionLog()
        let box = ScreenBox(ui)
        let hosted = await host(box, log)
        defer { hosted.close() }
        let me = try #require(hosted.button(s.get("a11y.speaker.me", .ar)), "\(hosted.tree())")
        let guest = try #require(hosted.button(s.get("a11y.speaker.guest", .ar)))
        // The owner's button at the leading edge (the right).
        #expect(me.frame.minX > guest.frame.maxX, "owner \(me.frame), guest \(guest.frame)")
        #expect(hosted.elements().filter { $0.label == s.get("ptt.hold", .ar) }.count == 2)
        #expect(me.activate())
        await hosted.settle()
        #expect(try #require(hosted.button(s.get("a11y.speaker.me", .ar))).activate())
        await hosted.settle()
        #expect(try #require(hosted.button(s.get("a11y.speaker.guest", .ar))).activate())
        await hosted.settle()
        #expect(try #require(hosted.button(s.get("a11y.speaker.guest", .ar))).activate())
        #expect(log.calls == ["talk me true", "talk me false", "talk guest true", "talk guest false"])

        var ended = ConversationSamples.ui(ConversationState(connection: .offline), seam: .off, ended: .other, strings: s)
        ended.mode = .ptt
        ended.handheld = true
        box.ui = ended
        await hosted.settle()
        #expect(try #require(hosted.button(s.get("status.ended", .ar)), "\(hosted.tree())").activate())
        #expect(log.calls.last == "toggleListening")
    }

    /// The handheld list keeps the halves' scroll rule: a reader who scrolled back is not moved while the newest
    /// exchange grows; a new exchange brings the list back to it.
    @Test func handheldTheListFollowsTheScrollRule() async throws {
        var state = ConversationSamples.twelveState
        var ui = ConversationSamples.ui(state, seam: .guest, strings: s)
        ui.handheld = true
        let box = ScreenBox(ui)
        let hosted = await host(box, ActionLog())
        defer { hosted.close() }
        let scrolls = scrollViews(in: hosted.host.view)
        let list = try #require(scrolls.first, "no list")
        #expect(scrolls.count == 1)
        #expect(list.contentOffset.y > -list.adjustedContentInset.top + 50, "\(list.contentOffset) of \(list.contentSize)")
        list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: false)
        await hosted.settle()
        let before = list.contentOffset.y

        state.utterances[11].source += " Burada ne kadar zamandır yaşıyorsunuz?"
        state.utterances[11].target += " منذ متى تسكن هنا؟"
        box.ui = ConversationSamples.ui(state, seam: .guest, strings: s)
        box.ui.handheld = true
        await hosted.settle()
        #expect(list.contentOffset.y == before, "\(list.contentOffset)")

        state.utterances.append(ConversationSamples.said("u13", .me, "شكراً جزيلاً.", "Çok teşekkürler."))
        box.ui = ConversationSamples.ui(state, seam: .me, strings: s)
        box.ui.handheld = true
        await hosted.settle()
        let me = s.get("a11y.speaker.me", .ar)
        let newest = try #require(hosted.elements().first { $0.label == "\(me), شكراً جزيلاً., Çok teşekkürler." }, "\(hosted.tree())")
        let visible = list.convert(list.bounds, to: nil).insetBy(dx: -1, dy: -1)
        #expect(visible.contains(newest.frame), "newest at \(newest.frame), the list shows \(visible)")
    }

    // MARK: - Helpers

    /// Types `text` into `field` as the keyboard would, replacing what it holds.
    private func type<V: View>(_ text: String, into field: UITextField, _ hosted: Hosted<V>) async throws {
        _ = field.becomeFirstResponder()
        await hosted.settle()
        if let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument) {
            field.replace(all, withText: "")
        }
        field.insertText(text)
        await hosted.settle()
        _ = field.resignFirstResponder()
        await hosted.settle()
    }

    private func textFields(in view: UIView) -> [UITextField] {
        view.subviews.flatMap { sub in (sub as? UITextField).map { [$0] } ?? textFields(in: sub) }
    }

    private func scrollViews(in view: UIView) -> [UIScrollView] {
        view.subviews.flatMap { sub in (sub as? UIScrollView).map { [$0] } ?? scrollViews(in: sub) }
    }

    private func enclosingScrollView(of view: UIView) -> UIScrollView? {
        var current = view.superview
        while let candidate = current {
            if let scroll = candidate as? UIScrollView { return scroll }
            current = candidate.superview
        }
        return nil
    }
}

/// The value the screen draws, changed by a test.
@MainActor @Observable final class ScreenBox {
    var ui: ConversationUi

    init(_ ui: ConversationUi) {
        self.ui = ui
    }
}

/// `ConversationView` over the box's value: the same view (and its state) across changes of the value.
private struct BoxedScreen: View {
    let box: ScreenBox
    let strings: Strings
    let actions: ConversationActions

    var body: some View {
        ConversationView(ui: box.ui, strings: strings, actions: actions)
    }
}
