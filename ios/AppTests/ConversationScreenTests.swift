import Foundation
import Observation
import SwiftUI
import TercumanCore
import Testing
import UIKit
@testable import Tercuman

/// The conversation screen hosted in a window, read and driven through its accessibility elements (what VoiceOver
/// gets): which action each control calls, what each element says, where the newest line is. Real touches at screen
/// positions are the UI tests' (`TercumanUITests`).
@MainActor
@Suite(.serialized)
struct ConversationScreenTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    /// Who speaks a line, as a screen reader says it (Arabic on both halves).
    private var speakers: [String] { [s.get("a11y.speaker.me", .ar), s.get("a11y.speaker.guest", .ar)] }

    private var rentDialogue: ConversationUi {
        get throws {
            ConversationSamples.ui(
                try ConversationSamples.replayed("rent-dialogue"), seam: .idle, canReplayForGuest: true, strings: s)
        }
    }

    // MARK: - Controls

    @Test func theOwnersButtonsAndChipCallTheirActions() async throws {
        let log = ActionLog()
        let hosted = Hosted(ConversationView(ui: try rentDialogue, strings: s, actions: .recording(into: log)))
        defer { hosted.close() }
        await hosted.settle()
        let tree = hosted.tree()
        let owner = try #require(tree.half(.owner), "\(tree)")
        for (label, call) in [
            (s.get("history.title", .ar), "openHistory"),
            (s.get("a11y.layout.toHandheld", .ar), "toggleLayout"),
            (s.get("settings.title", .ar), "openSettings"),
            ("العربية", "openMyLanguage"),
        ] {
            log.calls = []
            let button = try #require(owner.button(label), "no \(label) in \(owner)")
            #expect(button.activate())
            #expect(log.calls == [call], "\(label)")
        }
    }

    @Test func theGuestsSpeakerReplaysAndIsDisabledWhenThereIsNothingToReplay() async throws {
        for enabled in [true, false] {
            let log = ActionLog()
            var ui = try rentDialogue
            ui.canReplayForGuest = enabled
            let hosted = Hosted(ConversationView(ui: ui, strings: s, actions: .recording(into: log)))
            defer { hosted.close() }
            await hosted.settle()
            let guest = try #require(hosted.tree().half(.guest))
            let speaker = try #require(guest.button(s.get("a11y.replay", .tr)), "\(guest)")
            #expect(speaker.isEnabled == enabled)
            _ = speaker.activate()
            #expect(log.calls == (enabled ? ["replayForGuest"] : []))
            log.calls = []
            #expect(try #require(guest.button("Türkçe")).activate())
            #expect(log.calls == ["openGuestLanguage"])
        }
    }

    @Test func withAnEndedConnectionEachCaptionAndTheSeamStartAgainOnce() async throws {
        var state = try ConversationSamples.replayed("rent-dialogue")
        state.connection = .offline
        let ui = ConversationSamples.ui(state, seam: .off, ended: .other, strings: s)
        let log = ActionLog()
        let hosted = Hosted(ConversationView(ui: ui, strings: s, actions: .recording(into: log)))
        defer { hosted.close() }
        await hosted.settle()
        let tree = hosted.tree()
        let owner = try #require(tree.half(.owner))
        let guest = try #require(tree.half(.guest))
        let ended = [
            try #require(owner.button(s.get("status.ended", .ar)), "\(owner)"),
            try #require(guest.button(s.get("status.ended", .tr)), "\(guest)"),
            try #require(tree.first { $0.label == s.get("a11y.resume", .ar) && $0.isButton }, "\(tree)"),
        ]
        for element in ended {
            log.calls = []
            #expect(element.activate())
            #expect(log.calls == ["toggleListening"], "\(element.label)")
        }
    }

    @Test func theSeamSaysWhatATapDoesAndIsSilentWhenATapDoesNothing() async throws {
        let base = try rentDialogue
        let cases: [(SeamState, EndReason?, String?)] = [
            (.idle, nil, s.get("a11y.pause", .ar)),
            (.me, nil, s.get("a11y.pause", .ar)),
            (.paused, nil, s.get("a11y.resume", .ar)),
            (.off, .limit, s.get("a11y.resume", .ar)),
            (.off, nil, nil),
        ]
        for (seam, ended, label) in cases {
            var ui = base
            ui.seam = seam
            ui.ended = ended
            let log = ActionLog()
            let hosted = Hosted(ConversationView(ui: ui, strings: s, actions: .recording(into: log)))
            defer { hosted.close() }
            await hosted.settle()
            let either = [s.get("a11y.pause", .ar), s.get("a11y.resume", .ar)]
            let seams = hosted.tree().filter { !$0.isContainer && either.contains($0.label) }
            if let label {
                let element = try #require(seams.first, "\(seam)")
                #expect(element.label == label)
                #expect(element.activate())
                #expect(log.calls == ["toggleListening"])
            } else {
                #expect(seams.isEmpty, "\(seam)")
            }
        }
    }

    // MARK: - Lines

    @Test func eachHalfIsAContainerNamedByItsLanguageAndEachLineReadsItsSpeakerFirst() async throws {
        let hosted = Hosted(ConversationView(ui: try rentDialogue, strings: s, actions: .inert))
        defer { hosted.close() }
        await hosted.settle()
        let tree = hosted.tree()
        let owner = try #require(tree.half(.owner), "\(tree)")
        let guest = try #require(tree.half(.guest), "\(tree)")
        #expect(owner.label == "العربية")
        #expect(guest.label == "Türkçe")
        let me = s.get("a11y.speaker.me", .ar)
        let them = s.get("a11y.speaker.guest", .ar)
        // u1 is the owner's, u4 the guest's: on the owner half the Arabic as said and as translated; on the guest
        // half the Turkish; the speaker in Arabic on both.
        #expect(owner.line(saying: "مرحبا، البيت لسّا للإيجار؟")?.label == "\(me), مرحبا، البيت لسّا للإيجار؟")
        #expect(owner.line(saying: "طبعاً، هل الساعة الخامسة مناسبة لك؟")?.label == "\(them), طبعاً، هل الساعة الخامسة مناسبة لك؟")
        #expect(guest.line(saying: "Merhaba, ev hâlâ kiralık mı?")?.label == "\(me), Merhaba, ev hâlâ kiralık mı?")
        #expect(guest.line(saying: "Tabii, beşte olur mu?")?.label == "\(them), Tabii, beşte olur mu?")
        #expect(owner.lines(speakers).count == 4)
        #expect(guest.lines(speakers).count == 4)
    }

    @Test func aFlagOnTheOwnerHalfIsACustomActionThatOpensTheFixAndTheGuestHalfHasNone() async throws {
        let state = ConversationState(
            connection: .online,
            utterances: [
                ConversationSamples.said(
                    "u1", .me, "ممكن أشوفه اليوم بعد القصر؟", "Bugün saraydan sonra görebilir miyim?",
                    sourceFlags: [Flag(n: 2, start: 21, end: 26)], targetFlags: [Flag(n: 2, start: 6, end: 14)])
            ])
        let log = ActionLog()
        let ui = ConversationSamples.ui(state, seam: .idle, strings: s)
        let hosted = Hosted(ConversationView(ui: ui, strings: s, actions: .recording(into: log)))
        defer { hosted.close() }
        await hosted.settle()
        let tree = hosted.tree()
        let owner = try #require(tree.half(.owner)?.line(saying: "ممكن أشوفه اليوم بعد القصر؟"), "\(tree)")
        let guest = try #require(tree.half(.guest)?.line(saying: "Bugün saraydan sonra görebilir miyim?"), "\(tree)")
        let actions = owner.customActions
        #expect(actions.map(\.name) == ["\(s.get("a11y.fix", .ar)) القصر"])
        let action = try #require(actions.first)
        #expect(action.perform())
        #expect(log.calls == ["openFix u1 2"])
        #expect(guest.customActions.isEmpty)
    }

    @Test func theNewestLineIsAtTheOuterEdgeOnBothHalvesAndStaysThereWhenALineIsAdded() async throws {
        let box = UiBox(ConversationSamples.ui(ConversationSamples.twelveState, seam: .guest, strings: s))
        let hosted = Hosted(BoxedConversation(box: box, strings: s))
        defer { hosted.close() }
        await hosted.settle()
        try expectNewestAtTheOuterEdges(
            hosted, mine: "يبدو أنك لست من هنا، أليس كذلك؟",
            theirs: "Çekoslovakyalılaştıramadıklarımızdanmışsınız, değil mi?")

        var state = ConversationSamples.twelveState
        state.utterances.append(ConversationSamples.said("u13", .me, "شكراً جزيلاً.", "Çok teşekkürler."))
        box.ui = ConversationSamples.ui(state, seam: .me, strings: s)
        await hosted.settle()
        try expectNewestAtTheOuterEdges(hosted, mine: "شكراً جزيلاً.", theirs: "Çok teşekkürler.")
    }

    /// The newest line of each half is wholly in view, at the reader's edge: on the owner half the lowest line, above
    /// the home indicator; on the turned guest half the highest, under the status bar.
    private func expectNewestAtTheOuterEdges<V: View>(_ hosted: Hosted<V>, mine newestMine: String, theirs newestTheirs: String) throws {
        let tree = hosted.tree()
        let insets = hosted.safeArea
        let height = hosted.size.height
        let centre = insets.top + (height - insets.top - insets.bottom) / 2
        let owner = try #require(tree.half(.owner))
        let guest = try #require(tree.half(.guest))

        let mine = try #require(owner.line(saying: newestMine), "\(owner)").frame
        let ownerLines = owner.lines(speakers)
        #expect(ownerLines.count >= 2)
        #expect(ownerLines.allSatisfy { $0.frame.maxY <= mine.maxY + 0.5 }, "\(ownerLines.map(\.frame))")
        #expect(mine.minY > centre)
        #expect(mine.maxY <= height - insets.bottom - 15, "\(mine)")
        #expect(mine.maxY >= height - insets.bottom - 40, "\(mine)")

        let theirs = try #require(guest.line(saying: newestTheirs), "\(guest)").frame
        let guestLines = guest.lines(speakers)
        #expect(guestLines.count >= 2)
        #expect(guestLines.allSatisfy { $0.frame.minY >= theirs.minY - 0.5 }, "\(guestLines.map(\.frame))")
        #expect(theirs.maxY < centre)
        #expect(theirs.minY >= insets.top + 15, "\(theirs)")
        #expect(theirs.minY <= insets.top + 40, "\(theirs)")
    }

    /// A reader who scrolled back is not pulled to the newest line while it grows (a partial), on either half; only a
    /// new line brings the transcript back (the test above).
    @Test func theLiveLineGrowingScrollsNothing() async throws {
        var state = ConversationSamples.twelveState
        let box = UiBox(ConversationSamples.ui(state, seam: .guest, strings: s))
        let hosted = Hosted(BoxedConversation(box: box, strings: s))
        defer { hosted.close() }
        await hosted.settle()
        let scrolls = scrollViews(in: hosted.host.view)
        try #require(scrolls.count == 2, "one transcript per half, found \(scrolls.count)")
        for scroll in scrolls {
            // The transcript overflows and starts at the newest line, so the top is somewhere else.
            #expect(scroll.contentOffset.y > top(of: scroll) + 50, "\(scroll.contentOffset) of \(scroll.contentSize)")
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top(of: scroll)), animated: false)
        }
        await hosted.settle()
        let before = scrolls.map { $0.contentOffset.y }
        let oldest = try #require(hosted.tree().half(.owner)?.line(saying: "مرحبا، البيت لسّا للإيجار؟"), "\(hosted.tree())").frame

        // The guest's newest sentence (Live) grows on both halves, as a partial would.
        state.utterances[11].source += " Burada ne kadar zamandır yaşıyorsunuz?"
        state.utterances[11].target += " منذ متى تسكن هنا؟"
        box.ui = ConversationSamples.ui(state, seam: .guest, strings: s)
        await hosted.settle()

        #expect(scrolls.map { $0.contentOffset.y } == before, "\(scrolls.map { $0.contentOffset })")
        let after = try #require(hosted.tree().half(.owner)?.line(saying: "مرحبا، البيت لسّا للإيجار؟")).frame
        #expect(abs(after.minY - oldest.minY) < 1, "the oldest line moved from \(oldest) to \(after)")
    }

    /// A reader at the newest line keeps it wholly in view while it grows, partial by partial, by more than a line of
    /// text on both halves.
    @Test func atTheNewestLineTheGrowingLiveLineStaysWhollyAtTheOuterEdge() async throws {
        var state = ConversationSamples.twelveState
        let box = UiBox(ConversationSamples.ui(state, seam: .guest, strings: s))
        let hosted = Hosted(BoxedConversation(box: box, strings: s))
        defer { hosted.close() }
        await hosted.settle()
        let turkish = ["Burada", "ne kadar", "zamandır", "yaşıyorsunuz,", "ve işiniz", "tam olarak", "nerede?", "Merak ettim."]
        let arabic = ["منذ", "متى", "تسكن", "هنا،", "وأين", "تعمل", "الآن بالضبط؟", "أسأل فقط."]
        for step in 0..<turkish.count {
            state.utterances[11].source += " " + turkish[step]
            state.utterances[11].target += " " + arabic[step]
            box.ui = ConversationSamples.ui(state, seam: .guest, strings: s)
            // As partials come: faster than a full settle.
            hosted.host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        await hosted.settle()
        try expectNewestAtTheOuterEdges(
            hosted, mine: state.utterances[11].target, theirs: state.utterances[11].source)
    }

    /// A reader who had scrolled back, then an empty half, then many lines at once (a conversation continued from
    /// history): the transcript opens at the newest line on both halves.
    @Test func linesComingBackAfterAnEmptyHalfOpenAtTheNewest() async throws {
        let box = UiBox(ConversationSamples.ui(ConversationSamples.twelveState, seam: .guest, strings: s))
        let hosted = Hosted(BoxedConversation(box: box, strings: s))
        defer { hosted.close() }
        await hosted.settle()
        for scroll in scrollViews(in: hosted.host.view) {
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: top(of: scroll)), animated: false)
        }
        await hosted.settle()
        box.ui = ConversationSamples.ui(ConversationState(connection: .online), seam: .idle, strings: s)
        await hosted.settle()
        #expect(scrollViews(in: hosted.host.view).isEmpty)
        box.ui = ConversationSamples.ui(ConversationSamples.twelveState, seam: .guest, strings: s)
        await hosted.settle()
        try expectNewestAtTheOuterEdges(
            hosted, mine: "يبدو أنك لست من هنا، أليس كذلك؟",
            theirs: "Çekoslovakyalılaştıramadıklarımızdanmışsınız, değil mi?")
    }

    private func scrollViews(in view: UIView) -> [UIScrollView] {
        view.subviews.flatMap { sub in (sub as? UIScrollView).map { [$0] } ?? scrollViews(in: sub) }
    }

    private func top(of scroll: UIScrollView) -> CGFloat {
        -scroll.adjustedContentInset.top
    }

    // MARK: - The entry and the idle timer

    @Test func theModelKeepsThePhoneAwakeExactlyWhileTheConversationIsVisible() throws {
        let awake = AwakeLog()
        let rig = try ModelRig(keepAwake: { awake.values.append($0) })
        #expect(awake.values.isEmpty)
        rig.model.onVisible()
        #expect(awake.values == [true])
        rig.model.onHidden()
        #expect(awake.values == [true, false])
        rig.model.onVisible()
        #expect(awake.values == [true, false, true])
    }

    /// The entry does not touch the idle timer: a new instance of it appearing before the old one disappears (or no
    /// entry at all) leaves the phone awake while the conversation is visible.
    @Test func entriesAppearingAndDisappearingInAnyOrderLeaveThePhoneAwakeWhileVisible() async throws {
        let awake = AwakeLog()
        let rig = try ModelRig(keepAwake: { awake.values.append($0) })
        let shown = Shown()
        let hosted = Hosted(RouteHost(shown: shown, rig: rig, strings: s))
        defer { hosted.close() }
        await hosted.settle()
        rig.model.onVisible()
        await hosted.settle()
        #expect(awake.values == [true])

        // The new entry appears, then the old one disappears; then none is left.
        shown.ids = [1, 2]
        await hosted.settle()
        shown.ids = [2]
        await hosted.settle()
        shown.ids = []
        await hosted.settle()
        #expect(awake.values == [true])

        rig.model.onHidden()
        #expect(awake.values == [true, false])
    }

    @Test func theEntryForwardsTheControlsToTheModelAndTheNavigation() async throws {
        let rig = try ModelRig()
        let log = ActionLog()
        let route = ConversationRoute(
            model: rig.model, strings: s,
            openHistory: { log.calls.append("openHistory") },
            openSettings: { log.calls.append("openSettings") },
            openMyLanguage: { log.calls.append("openMyLanguage") },
            openGuestLanguage: { log.calls.append("openGuestLanguage") },
            beforeTask11: false)
        let hosted = Hosted(route)
        defer { hosted.close() }
        await hosted.settle()
        let tree = hosted.tree()
        let owner = try #require(tree.half(.owner))
        let guest = try #require(tree.half(.guest))
        #expect(try #require(owner.button(s.get("history.title", .ar))).activate())
        #expect(try #require(owner.button(s.get("settings.title", .ar))).activate())
        #expect(try #require(owner.button("العربية")).activate())
        #expect(try #require(guest.button("Türkçe")).activate())
        #expect(log.calls == ["openHistory", "openSettings", "openMyLanguage", "openGuestLanguage"])

        #expect(!rig.model.handheld)
        #expect(try #require(owner.button(s.get("a11y.layout.toHandheld", .ar))).activate())
        #expect(rig.model.handheld)
        // Only the router tells the model it is visible; the screen did not.
        #expect(!rig.model.isVisible)
    }

    /// Until Task 11: no layout button, a flagged word underlined without its action, chips that call nothing; history
    /// and settings still open. Without the option the same route offers all three.
    @Test func beforeTask11TheLayoutTheFlagsAndTheChipsDoNothing() async throws {
        let rig = try ModelRig()
        let flagged = ConversationUi(
            owner: [Line(id: "u1", role: .me, lang: .ar, text: "القصر", flags: [Flag(n: 1, start: 0, end: 5)], level: .live, failed: false)],
            guest: [], ownerCaption: nil, guestCaption: nil, seam: .idle, speaker: nil,
            pair: LanguagePair(mine: .ar, guest: .tr), mode: .auto, handheld: false, canReplayForGuest: false, fix: nil,
            ended: nil, canReplay: false)
        for before in [true, false] {
            let log = ActionLog()
            let route = ConversationRoute(
                model: rig.model, strings: s,
                openHistory: { log.calls.append("openHistory") },
                openSettings: { log.calls.append("openSettings") },
                openMyLanguage: { log.calls.append("openMyLanguage") },
                openGuestLanguage: { log.calls.append("openGuestLanguage") },
                beforeTask11: before)
            // The screen the route draws, over a line with a flagged word (the model has no line to show).
            let hosted = Hosted(ConversationView(ui: flagged, strings: s, actions: route.actions))
            defer { hosted.close() }
            await hosted.settle()
            let tree = hosted.tree()
            let owner = try #require(tree.half(.owner), "\(tree)")
            let guest = try #require(tree.half(.guest), "\(tree)")
            let line = try #require(owner.line(saying: "القصر"), "\(owner)")
            #expect(line.customActions.isEmpty == before, "before Task 11: \(before)")
            #expect((owner.button(s.get("a11y.layout.toHandheld", .ar)) == nil) == before, "\(owner)")
            #expect(try #require(owner.button("العربية")).activate())
            #expect(try #require(guest.button("Türkçe")).activate())
            #expect(try #require(owner.button(s.get("history.title", .ar))).activate())
            #expect(try #require(owner.button(s.get("settings.title", .ar))).activate())
            #expect(
                log.calls == (before
                    ? ["openHistory", "openSettings"]
                    : ["openMyLanguage", "openGuestLanguage", "openHistory", "openSettings"]))
        }
    }
}

extension Array where Element == A11yElement {
    /// The container of `side`'s half: identifier `half.owner` or `half.guest`, or, where the identifier is not
    /// read, the language of the samples' pair (Arabic, Turkish) as its label.
    func half(_ side: Side) -> A11yElement? {
        let identifier = side == .owner ? "half.owner" : "half.guest"
        let label = side == .owner ? "العربية" : "Türkçe"
        return first { $0.isContainer && $0.identifier == identifier }
            ?? first { $0.isContainer && $0.identifier == nil && $0.label == label }
    }
}

// MARK: - Fixtures of the tests

/// The value the screen draws, changed by a test.
@MainActor @Observable
private final class UiBox {
    var ui: ConversationUi

    init(_ ui: ConversationUi) {
        self.ui = ui
    }
}

private struct BoxedConversation: View {
    let box: UiBox
    let strings: Strings

    var body: some View {
        ConversationView(ui: box.ui, strings: strings, actions: .inert)
    }
}

/// What the model asked of the idle timer, in order.
@MainActor private final class AwakeLog {
    var values: [Bool] = []
}

/// Which instances of the entry are on the screen, by an id of their own.
@MainActor @Observable private final class Shown {
    var ids = [1]
}

private struct RouteHost: View {
    let shown: Shown
    let rig: ModelRig
    let strings: Strings

    var body: some View {
        ZStack {
            ForEach(shown.ids, id: \.self) { _ in
                ConversationRoute(
                    model: rig.model, strings: strings, openHistory: {}, openSettings: {}, openMyLanguage: {},
                    openGuestLanguage: {}, beforeTask11: true)
            }
        }
    }
}

/// A `ConversationModel` over a real controller with fakes for the phone (as in `ConversationModelTests`).
@MainActor private final class ModelRig {
    let factory: TransportFactory
    let model: ConversationModel

    init(keepAwake: @escaping @MainActor (Bool) -> Void = { _ in }) throws {
        let strings = try AppContainer.bundledStrings()
        let scheduler = ClockScheduler()
        let factory = TransportFactory()
        self.factory = factory
        let controller = ConversationController(
            newSession: { hello, pair, initial in
                SessionClient(
                    newTransport: { factory.make("00000000-0000-4000-8000-000000000000") },
                    hello: hello, pair: pair, initial: initial, scheduler: scheduler
                )
            },
            slot: SessionSlot(), mic: FakeMic(), player: PCMPlayer(sink: FakeSink(), scheduler: scheduler),
            route: FakeRoute(), settings: MemorySettings(), history: MemoryHistoryStore(), strings: strings,
            clock: { Date() }
        )
        model = ConversationModel(controller: controller, aroundHidden: { $0() }, keepAwake: keepAwake)
    }
}
