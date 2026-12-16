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

    // MARK: - The entry

    @Test func theEntryKeepsThePhoneAwakeExactlyWhileTheConversationIsVisible() async throws {
        let rig = try ModelRig()
        let awake = AwakeLog()
        let shown = Shown()
        let hosted = Hosted(
            RouteHost(shown: shown, rig: rig, awake: awake, strings: s))
        defer { hosted.close() }
        await hosted.settle()
        #expect(awake.values.last == false)

        rig.model.onVisible()
        await hosted.settle()
        #expect(awake.values.last == true)

        rig.model.onHidden()
        await hosted.settle()
        #expect(awake.values.last == false)

        rig.model.onVisible()
        await hosted.settle()
        #expect(awake.values.last == true)
        // The entry goes away while the conversation is visible.
        shown.on = false
        await hosted.settle()
        #expect(awake.values.last == false)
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
            keepAwake: { _ in })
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
}

// MARK: - Hosting

/// A view hosted in a 402×874 window that is shown until `close()`.
@MainActor
private final class Hosted<Content: View> {
    let window: UIWindow
    let host: UIHostingController<Content>

    init(_ view: Content) {
        enableAccessibilityForTests()
        host = UIHostingController(rootView: view)
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = host
        window.makeKeyAndVisible()
    }

    var safeArea: UIEdgeInsets { host.view.safeAreaInsets }
    var size: CGSize { window.bounds.size }

    /// Lets SwiftUI take the change and lay the window out again.
    func settle() async {
        for _ in 0..<4 {
            host.view.setNeedsLayout()
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    func tree() -> [A11yElement] {
        A11yElement.children(of: host.view).flatMap { A11yElement.collect($0) }
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

/// SwiftUI builds its accessibility elements only while accessibility is on in the process, which it is not in a
/// unit-test host. This turns it on with the private switch that VoiceOver and the accessibility tools use
/// (`_AXSApplicationAccessibilitySetEnabled` of libAccessibility), as Cash App's AccessibilitySnapshot does. Tests only;
/// nothing of it is in the app.
@MainActor private func enableAccessibilityForTests() {
    guard !accessibilityEnabled else { return }
    accessibilityEnabled = true
    guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
          let symbol = dlsym(library, "_AXSApplicationAccessibilitySetEnabled") else {
        Issue.record("libAccessibility's _AXSApplicationAccessibilitySetEnabled is not there")
        return
    }
    typealias SetEnabled = @convention(c) (Bool) -> Void
    unsafeBitCast(symbol, to: SetEnabled.self)(true)
}

@MainActor private var accessibilityEnabled = false

/// An accessibility element or container as UIKit gives it to VoiceOver.
struct A11yElement: CustomStringConvertible {
    let object: NSObject
    let isContainer: Bool
    let label: String
    let identifier: String?
    let traits: UIAccessibilityTraits
    let frame: CGRect
    /// For a container: the elements and containers inside it, depth first.
    let descendants: [A11yElement]

    var isButton: Bool { traits.contains(.button) }
    var isEnabled: Bool { !traits.contains(.notEnabled) }

    /// The button labelled `label` inside this container.
    func button(_ label: String) -> A11yElement? {
        descendants.first { !$0.isContainer && $0.isButton && $0.label == label }
    }

    /// The line of this half whose text is `text` (its label is the speaker, a comma, then the text).
    func line(saying text: String) -> A11yElement? {
        descendants.first { !$0.isContainer && $0.label.hasSuffix(", \(text)") }
    }

    /// The lines of this half: the elements whose label begins with one of `speakers` and a comma.
    func lines(_ speakers: [String]) -> [A11yElement] {
        descendants.filter { element in
            !element.isContainer && speakers.contains { element.label.hasPrefix("\($0), ") }
        }
    }

    @MainActor var customActions: [(name: String, perform: () -> Bool)] {
        (object.accessibilityCustomActions ?? []).map { action in
            (name: action.name, perform: { action.actionHandler?(action) ?? false })
        }
    }

    @MainActor func activate() -> Bool {
        object.accessibilityActivate()
    }

    var description: String {
        isContainer
            ? "[\(label): \(descendants.filter { !$0.isContainer }.map(\.description).joined(separator: ", "))]"
            : "\(label)\(identifier.map { " #\($0)" } ?? "")"
    }

    /// The element, or the container with what is inside it, followed by the containers inside it.
    @MainActor static func collect(_ object: NSObject) -> [A11yElement] {
        if object.accessibilityElementsHidden { return [] }
        if object.isAccessibilityElement { return [element(object, descendants: [])] }
        let inside = children(of: object).flatMap { collect($0) }
        let label = object.accessibilityLabel ?? ""
        let named = identifier(of: object) ?? ""
        if (label.isEmpty && named.isEmpty) || object is UIView { return inside }
        let container = element(object, descendants: inside.flatMap { [$0] + $0.descendants })
        return [container] + inside.filter(\.isContainer)
    }

    @MainActor static func children(of object: NSObject) -> [NSObject] {
        if let elements = object.accessibilityElements, !elements.isEmpty {
            return elements.compactMap { $0 as? NSObject }
        }
        let count = object.accessibilityElementCount()
        if count != NSNotFound, count > 0 {
            return (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
        }
        if let view = object as? UIView { return view.subviews }
        return []
    }

    /// The accessibility identifier of `object`. SwiftUI's elements answer `accessibilityIdentifier` without being
    /// `UIAccessibilityIdentification` to Swift, so it is asked for by name.
    @MainActor private static func identifier(of object: NSObject) -> String? {
        guard object.responds(to: NSSelectorFromString("accessibilityIdentifier")) else { return nil }
        let value = object.value(forKey: "accessibilityIdentifier") as? String
        return value?.isEmpty == false ? value : nil
    }

    @MainActor private static func element(_ object: NSObject, descendants: [A11yElement]) -> A11yElement {
        A11yElement(
            object: object,
            isContainer: !object.isAccessibilityElement,
            label: object.accessibilityLabel ?? "",
            identifier: identifier(of: object),
            traits: object.accessibilityTraits,
            frame: object.accessibilityFrame,
            descendants: descendants
        )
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

/// What the entry asked of the idle timer, in order.
@MainActor private final class AwakeLog {
    var values: [Bool] = []
}

/// Whether the entry is on the screen.
@MainActor @Observable private final class Shown {
    var on = true
}

private struct RouteHost: View {
    let shown: Shown
    let rig: ModelRig
    let awake: AwakeLog
    let strings: Strings

    var body: some View {
        if shown.on {
            ConversationRoute(
                model: rig.model, strings: strings, openHistory: {}, openSettings: {}, openMyLanguage: {},
                openGuestLanguage: {}, keepAwake: { awake.values.append($0) })
        } else {
            Color.clear
        }
    }
}

/// A `ConversationModel` over a real controller with fakes for the phone (as in `ConversationModelTests`).
@MainActor private final class ModelRig {
    let factory: TransportFactory
    let model: ConversationModel

    init() throws {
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
        model = ConversationModel(controller: controller, aroundHidden: { $0() })
    }
}
