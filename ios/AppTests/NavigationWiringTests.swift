import Foundation
import SwiftUI
import TercumanCore
import Testing
import UIKit
@testable import Tercuman

/// The real history, saved-conversation and settings screens in the app's navigation (`AppNavigation` over the core's
/// `AppRouter` and `PushedScreens`), hosted in a window and driven through their accessibility elements: what each
/// pushed screen is, where its taps go, every way out of a saved conversation (the replay shut down, the audio route
/// released once), a conversation that is gone, the edge swipe back's gate, and a deleted conversation leaving the
/// conversation screen (A34) over the app's own container.
@MainActor
@Suite(.serialized)
struct NavigationWiringTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    /// The navigation with the conversation shown and frame 11's conversations saved; their ids in its order.
    private func seeded() throws -> (rig: NavigationRig, ids: [Int]) {
        let (store, ids) = try ScreenSamples.frame11Store()
        return (NavigationRig(onboarded: true, status: .granted, history: store), ids)
    }

    private func row<V: View>(_ title: String, in hosted: Hosted<V>) -> A11yElement? {
        hosted.elements().first { $0.isButton && $0.label.contains(title) }
    }

    private func replayButtons<V: View>(in hosted: Hosted<V>) -> [A11yElement] {
        hosted.elements().filter { $0.isButton && $0.label == s.get("a11y.replay", .ar) }
    }

    // MARK: - The three screens

    @Test func historyItsSavedConversationAndSettingsAreTheRealScreensAndEveryBackGoesToTheRouter() async throws {
        let (rig, ids) = try seeded()
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await settled(hosted, depth: 1)

        rig.navigation.router.openHistory()
        await settled(hosted, depth: 2)
        #expect(hosted.element(s.get("history.search", .ar)) != nil, "\(hosted.elements())")
        #expect(try #require(row(ScreenSamples.frame11[0].title, in: hosted), "\(hosted.elements())").activate())
        await settled(hosted, depth: 3)
        #expect(rig.navigation.path == [.history, .saved(ids[0])])
        #expect(hosted.button(s.get("saved.continue", .ar)) != nil, "\(hosted.elements())")
        #expect(hosted.button(s.get("a11y.share", .ar)) != nil)
        #expect(replayButtons(in: hosted).count == 1, "frame 11's conversation has one translated line")

        #expect(try #require(hosted.button(s.get("a11y.back", .ar))).activate())
        await settled(hosted, depth: 2)
        #expect(rig.navigation.path == [.history])
        #expect(try #require(hosted.button(s.get("a11y.back", .ar))).activate())
        await settled(hosted, depth: 1)
        #expect(rig.navigation.path.isEmpty)

        rig.navigation.router.openSettings()
        await settled(hosted, depth: 2)
        #expect(hosted.element(s.get("settings.mode.hint", .ar)) != nil, "\(hosted.elements())")
        #expect(try #require(hosted.button(s.get("settings.speak", .ar))).activate())
        #expect(rig.settings.current.speak == false, "the settings screen writes the router's settings")
        #expect(try #require(hosted.button(s.get("a11y.back", .ar))).activate())
        await settled(hosted, depth: 1)
        #expect(rig.navigation.path.isEmpty)
        #expect(rig.conversation.calls == ["visible", "hidden", "visible", "hidden", "visible"])
    }

    @Test func aSavedConversationsCopyShareAndContinueReachTheSystemTextAndTheRouter() async throws {
        let (rig, ids) = try seeded()
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await settled(hosted, depth: 1)
        rig.navigation.router.openHistory()
        await settled(hosted, depth: 2)
        #expect(try #require(row(ScreenSamples.frame11[1].title, in: hosted)).activate())
        await settled(hosted, depth: 3)

        #expect(try #require(hosted.button(s.get("saved.copy", .ar))).activate())
        #expect(try #require(hosted.button(s.get("a11y.share", .ar))).activate())
        let text = savedCopyText(try rig.history.exchanges(id: ids[1]))
        #expect(rig.texts.copied == [text])
        #expect(rig.texts.shared == [text])

        #expect(try #require(hosted.button(s.get("saved.continue", .ar))).activate())
        await settled(hosted, depth: 1)
        #expect(rig.navigation.path.isEmpty)
        #expect(rig.conversation.calls == ["visible", "hidden", "continue \(ids[1])", "visible"])
    }

    // MARK: - The voice sample of the settings screen

    /// Settings pushed, the sample played and its session online: its transport, and the route's release count.
    private func playingSample() throws -> (rig: NavigationRig, sample: VoiceSample, transport: FakeTransport) {
        let rig = NavigationRig(onboarded: true, status: .granted)
        rig.navigation.router.openSettings()
        #expect(rig.navigation.path == [.settings])
        let sample = rig.navigation.screens.voiceSample(strings: s)
        sample.play()
        let transport = try #require(rig.factory.last)
        transport.emit(.opened)
        transport.emit(.text(readyText))
        #expect(transport.types == ["hello", "speak"])
        #expect(!transport.closed)
        return (rig, sample, transport)
    }

    @Test func sampleClosesWhenSettingsLeavesThePath() throws {
        let (rig, sample, transport) = try playingSample()
        #expect(rig.navigation.screens.voiceSample(strings: s) === sample, "one sample while the screen is open")
        let releases = rig.route.releases
        rig.navigation.router.back()
        #expect(rig.navigation.path.isEmpty)
        #expect(transport.closed)
        #expect(transport.types.last == "bye")
        #expect(rig.route.releases == releases + 1)
        rig.navigation.router.openSettings()
        #expect(rig.navigation.screens.voiceSample(strings: s) !== sample, "a later push has a new sample")
    }

    @Test func sampleClosesWhenTheSceneLeaves() throws {
        let (rig, sample, transport) = try playingSample()
        let releases = rig.route.releases
        rig.navigation.screens.sceneActive(false)
        #expect(transport.closed)
        #expect(transport.types.last == "bye")
        #expect(rig.route.releases == releases + 1)
        #expect(rig.navigation.path == [.settings], "the screen stays")
        #expect(rig.navigation.screens.voiceSample(strings: s) === sample)
        sample.play()
        #expect(rig.factory.made.count == 2, "the next choice opens a session again")
    }

    @Test func aSampleAskedForWhileSettingsIsNotOnThePathIsNotKept() throws {
        let rig = NavigationRig(onboarded: true, status: .granted)
        let first = rig.navigation.screens.voiceSample(strings: s)
        #expect(rig.navigation.screens.voiceSample(strings: s) !== first)
    }

    // MARK: - Every way out of a saved conversation

    /// Each exit ends with the replay controller shut down (`bye`, the connection closed) and the audio route released
    /// exactly once; once the screen is gone no replay button is left and nothing of the push is kept. Leaving the
    /// front keeps the screen, and its next tap opens a session again (ruling I50), closed once more by the way back.
    @Test(arguments: SavedScreenExit.allCases)
    func everyExitShutsTheReplayDownAndReleasesTheRouteOnce(_ exit: SavedScreenExit) async throws {
        let (rig, ids) = try seeded()
        let phase = PhaseBox()
        let hosted = Hosted(rig.view(strings: s, phase: phase))
        defer { hosted.close() }
        await settled(hosted, depth: 1)
        rig.navigation.router.openHistory()
        await settled(hosted, depth: 2)
        #expect(try #require(row(ScreenSamples.frame11[0].title, in: hosted)).activate())
        await settled(hosted, depth: 3)
        let page = try #require(rig.navigation.screens.saved)
        #expect(page.conversation.id == ids[0])

        #expect(try #require(replayButtons(in: hosted).first, "\(hosted.elements())").activate())
        #expect(rig.factory.made.count == 1, "one session, built by the push's own controller")
        let t = try #require(rig.factory.last)
        t.emit(.opened)
        t.emit(.text(readyText))
        #expect(t.types == ["hello", "speak"])
        #expect(page.controller.ui.waiting == 0)
        #expect(rig.route.acquired && rig.route.releases == 0)

        switch exit {
        case .back:
            #expect(try #require(hosted.button(s.get("a11y.back", .ar))).activate())
            await settled(hosted, depth: 2)
            #expect(rig.navigation.path == [.history])
        case .swipe:
            // What the swipe from the right edge does when the finger lifts after a long enough drag.
            rig.navigation.swipeBack.finish(travel: 300, width: 402)
            await settled(hosted, depth: 2)
            #expect(rig.navigation.path == [.history])
        case .continued:
            #expect(try #require(hosted.button(s.get("saved.continue", .ar))).activate())
            await settled(hosted, depth: 1)
            #expect(rig.navigation.path.isEmpty)
        case .sceneLeaves:
            phase.value = .background
            await hosted.settle()
            #expect(rig.navigation.path == [.history, .saved(ids[0])], "the screen stays")
        }
        #expect(t.types == ["hello", "speak", "bye"])
        #expect(t.closed)
        #expect(rig.route.releases == 1)
        #expect(!rig.route.acquired)

        if exit == .sceneLeaves {
            phase.value = .active
            await hosted.settle()
            #expect(try #require(replayButtons(in: hosted).first).activate())
            #expect(rig.factory.made.count == 2, "back in front, a tap opens a session again")
            #expect(try #require(hosted.button(s.get("a11y.back", .ar))).activate())
            await settled(hosted, depth: 2)
            #expect(try #require(rig.factory.last).closed)
            #expect(rig.route.releases == 2, "once per session")
            #expect(rig.route.acquires == 2)
        } else {
            #expect(rig.route.acquires == 1)
        }
        #expect(rig.navigation.screens.saved == nil, "nothing of the push is kept")
        #expect(replayButtons(in: hosted).isEmpty, "no replay button is left: \(hosted.elements())")
        page.controller.shutDown()
        #expect(rig.route.releases == (exit == .sceneLeaves ? 2 : 1), "a later shut-down releases nothing more")
    }

    /// A second `openSaved` while a saved conversation is on top (a row activated twice during the push) is refused by
    /// the router and changes nothing: the screen's controller stays the one held, so leaving the front still shuts its
    /// session down and releases the route once.
    @Test(arguments: [true, false])
    func aSecondOpenWhileASavedConversationIsOnTopChangesNothing(sameId: Bool) async throws {
        let (rig, ids) = try seeded()
        let phase = PhaseBox()
        let hosted = Hosted(rig.view(strings: s, phase: phase))
        defer { hosted.close() }
        await settled(hosted, depth: 1)
        rig.navigation.router.openHistory()
        await settled(hosted, depth: 2)
        #expect(try #require(row(ScreenSamples.frame11[0].title, in: hosted)).activate())
        await settled(hosted, depth: 3)
        let page = try #require(rig.navigation.screens.saved)

        rig.navigation.screens.openSaved(sameId ? ids[0] : ids[1], router: rig.navigation.router)
        await hosted.settle()
        #expect(rig.navigation.path == [.history, .saved(ids[0])])
        #expect(rig.navigation.screens.saved === page)
        #expect(rig.navigation.screens.page(for: ids[0]) === page)

        #expect(try #require(replayButtons(in: hosted).first, "\(hosted.elements())").activate())
        #expect(rig.factory.made.count == 1)
        let t = try #require(rig.factory.last)
        t.emit(.opened)
        t.emit(.text(readyText))
        #expect(page.controller.ui.waiting == 0, "the screen's taps reach the held controller")
        phase.value = .background
        await hosted.settle()
        #expect(t.types == ["hello", "speak", "bye"])
        #expect(t.closed)
        #expect(rig.route.releases == 1)
        #expect(!rig.route.acquired)
    }

    // MARK: - A conversation that is gone

    @Test func aConversationDeletedSinceTheListWasDrawnIsNotOpenedAndAnUnknownOneLeavesAtOnce() async throws {
        let (rig, ids) = try seeded()
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await settled(hosted, depth: 1)
        rig.navigation.router.openHistory()
        await settled(hosted, depth: 2)
        let first = try #require(row(ScreenSamples.frame11[0].title, in: hosted))
        try rig.history.delete(id: ids[0])
        #expect(first.activate())
        await settled(hosted, depth: 2)
        #expect(rig.navigation.path == [.history], "nothing was pushed")
        #expect(rig.navigation.screens.saved == nil)

        // A saved screen the router is asked for without a history row (nothing was read for it): closed at once,
        // before the stack draws it.
        rig.navigation.router.openSaved(ids[1])
        #expect(rig.navigation.path == [.history])
        #expect(rig.navigation.router.path == [.history])
        await settled(hosted, depth: 2)
        #expect(hosted.button(s.get("saved.continue", .ar)) == nil, "\(hosted.elements())")
        #expect(rig.factory.made.isEmpty)
        #expect(rig.conversation.calls == ["visible", "hidden"])
    }

    // MARK: - The swipe back

    /// The swipe from the right edge is on the stack's view; over a pushed screen, a drag that travelled a quarter of
    /// the width or more goes back through the router (and the stack follows), a shorter one does nothing; on the root
    /// it may not even begin, and nothing happens.
    @Test func theEdgeSwipeGoesBackThroughTheRouterOnlyOverAPushedScreen() async throws {
        let history = MemoryHistoryStore()
        let id = try history.save(id: nil, startedAt: Date(), pair: savedArTr, exchanges: savedRentDialogue)
        let rig = NavigationRig(onboarded: true, status: .granted, history: history)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await settled(hosted, depth: 1)
        let stack = try #require(navigationController(in: hosted.host))
        let swipe = rig.navigation.swipeBack
        #expect(swipe.recognizer.view === stack.view, "the swipe is on the stack's view")
        #expect(swipe.recognizer.edges == .right, "from the right edge, the leading edge of the app")
        #expect(!swipe.gestureRecognizerShouldBegin(swipe.recognizer), "on the root")
        let pan = UIPanGestureRecognizer()
        #expect(
            !swipe.gestureRecognizer(swipe.recognizer, shouldBeRequiredToFailBy: pan),
            "on the root no pan waits for the swipe")
        swipe.finish(travel: 300, width: 402)
        #expect(rig.navigation.path.isEmpty)
        #expect(rig.conversation.calls == ["visible"])

        rig.navigation.router.openSettings()
        await settled(hosted, depth: 2)
        #expect(stack.isNavigationBarHidden || stack.navigationBar.isHidden, "the system's bar stays hidden")
        #expect(swipe.gestureRecognizerShouldBegin(swipe.recognizer), "over settings")
        #expect(swipe.gestureRecognizer(swipe.recognizer, shouldBeRequiredToFailBy: pan), "over settings pans wait")
        #expect(!swipe.gestureRecognizer(swipe.recognizer, shouldBeRequiredToFailBy: UITapGestureRecognizer()))
        swipe.finish(travel: 99, width: 402)
        #expect(rig.navigation.path == [.settings], "not far enough")
        swipe.finish(travel: 101, width: 402)
        #expect(rig.navigation.path.isEmpty)
        await settled(hosted, depth: 1)
        #expect(stack.viewControllers.count == 1, "the stack follows the router")
        #expect(rig.conversation.calls == ["visible", "hidden", "visible"])

        rig.navigation.router.openHistory()
        rig.navigation.screens.openSaved(id, router: rig.navigation.router)
        await settled(hosted, depth: 3)
        swipe.finish(travel: 200, width: 402)
        #expect(rig.navigation.path == [.history], "one screen at a time")
        await settled(hosted, depth: 2)
        #expect(stack.viewControllers.count == 2)
    }

    // MARK: - A34 on screen

    /// Over the app's own container (a SwiftData store in memory, fakes for the phone): a conversation on the
    /// conversation screen that is also saved, deleted from history (its row's delete action) or by "delete all" in
    /// settings, leaves the conversation screen empty when the reader comes back to it.
    @Test(arguments: [false, true])
    func aDeletedConversationLeavesTheConversationScreenEmpty(deleteAll: Bool) async throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        SettingsStore(defaults: scratch.defaults).update { $0.onboarded = true }
        let factory = TransportFactory()
        let container = AppContainer(
            strings: s, defaults: scratch.defaults, history: try SwiftDataHistoryStore.inMemory(), mic: FakeMic(),
            sink: FakeSink(), route: FakeRoute(), newTransport: factory.make, aroundHidden: { $0() },
            keepAwake: { _ in })
        let navigation = NavigationModel.live(
            container, permission: FakeMicPermission(.granted, answer: .granted), openAppSettings: {})
        let hosted = Hosted(ContainerNavigation(container: container, navigation: navigation)
            .environment(\.scenePhase, .active))
        defer { hosted.close() }
        await settled(hosted, depth: 1)

        let t = try #require(factory.last, "the conversation connects when shown")
        t.emit(.opened)
        for text in [readyText, heard("u1", "مرحبا"), translated("u1", "Merhaba")] { t.emit(.text(text)) }
        await hosted.settle()
        #expect(hosted.elements().contains { $0.label.contains("مرحبا") }, "\(hosted.elements())")
        #expect(try container.history.list(query: "").map(\.title) == ["مرحبا"])

        if deleteAll {
            #expect(try #require(hosted.button(s.get("settings.title", .ar))).activate())
            await settled(hosted, depth: 2)
            #expect(try #require(hosted.button(s.get("settings.deleteAll", .ar)), "\(hosted.elements())").activate())
            await hosted.settle()
            #expect(try #require(hosted.button(s.get("settings.deleteAll.confirm", .ar))).activate())
            await hosted.settle()
        } else {
            #expect(try #require(hosted.button(s.get("history.title", .ar))).activate())
            await settled(hosted, depth: 2)
            let saved = try #require(row("مرحبا", in: hosted), "\(hosted.elements())")
            #expect(saved.perform(s.get("a11y.delete", .ar)))
            await hosted.settle()
        }
        #expect(try container.history.list(query: "").isEmpty)

        #expect(try #require(hosted.button(s.get("a11y.back", .ar))).activate())
        await settled(hosted, depth: 1)
        #expect(navigation.path.isEmpty)
        #expect(container.conversation.owner.isEmpty && container.conversation.guest.isEmpty)
        #expect(
            !hosted.elements().contains { $0.label.contains("مرحبا") || $0.label.contains("Merhaba") },
            "\(hosted.elements())")
    }

    // MARK: - Helpers

    /// Lays the window out until the stack holds `depth` screens with no transition running, for at most about four
    /// seconds.
    private func settled<V: View>(_ hosted: Hosted<V>, depth: Int) async {
        await hosted.settle()
        for _ in 0..<12 {
            if let stack = navigationController(in: hosted.host), stack.viewControllers.count == depth,
               stack.transitionCoordinator == nil {
                await hosted.settle()
                return
            }
            await hosted.settle()
        }
    }

    private func navigationController(in controller: UIViewController) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        for child in controller.children {
            if let found = navigationController(in: child) { return found }
        }
        return nil
    }
}

/// The ways out of a saved conversation that a hosted test can take.
enum SavedScreenExit: CaseIterable, Sendable {
    case back, swipe, continued, sceneLeaves
}

private func heard(_ id: String, _ text: String) -> String {
    #"{"type":"final","id":"\#(id)","who":"me","lang":"ar","text":"\#(text)","flags":[]}"#
}

private func translated(_ id: String, _ text: String) -> String {
    #"{"type":"translated","id":"\#(id)","lang":"tr","text":"\#(text)","flags":[]}"#
}
