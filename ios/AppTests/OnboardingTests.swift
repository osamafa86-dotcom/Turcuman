import AVFAudio
import Foundation
import Observation
import SwiftUI
import TercumanCore
import Testing
import UIKit
@testable import Tercuman

/// The app's navigation (`AppNavigation` over the core's `AppRouter`) hosted in a window with a fake permission, driven
/// through the accessibility elements: what each screen offers, what its buttons do, what the router is told (taps, the
/// scene's phase, closed screens), the status bar's colour scheme and the text-size cap. The rules themselves are the
/// router's and are tested in the core (`AppRouterTests`); these tests prove the app draws and forwards them.
@MainActor
@Suite(.serialized)
struct OnboardingTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    // MARK: - Welcome and the microphone screen after it

    @Test func firstLaunchShowsWelcomeAndStartLeadsToTheMicrophoneScreenWithNotNow() async throws {
        let rig = NavigationRig(onboarded: false, status: .undetermined)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await hosted.settle()
        #expect(rig.navigation.screen == .welcome)
        #expect(hosted.button(s.get("mic.allow", .ar)) == nil)
        #expect(try #require(hosted.button(s.get("welcome.start", .ar)), "\(hosted.tree())").activate())
        await hosted.settle()

        #expect(rig.navigation.screen == .microphone(inPlace: false))
        #expect(rig.settings.current.onboarded)
        #expect(hosted.button(s.get("mic.allow", .ar)) != nil, "\(hosted.tree())")
        #expect(hosted.button(s.get("mic.later", .ar)) != nil)
        #expect(hosted.button(s.get("mic.openSettings", .ar)) == nil)
        // No controls row in the first place.
        #expect(hosted.button(s.get("history.title", .ar)) == nil)
        #expect(hosted.button(s.get("settings.title", .ar)) == nil)
    }

    @Test func undeterminedTheMainButtonAsksTheSystemAndAGrantOpensTheConversation() async throws {
        let rig = NavigationRig(onboarded: false, status: .undetermined, answer: .granted)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await hosted.settle()
        rig.navigation.router.start()
        await hosted.settle()
        #expect(try #require(hosted.button(s.get("mic.allow", .ar)), "\(hosted.tree())").activate())
        await hosted.settle()
        #expect(rig.permission.requests == 1)
        #expect(rig.settingsPage.opened == 0)
        #expect(rig.navigation.screen == .conversation)
        #expect(rig.conversation.calls == ["visible"])
        #expect(hosted.elements().contains { $0.label == ConversationProbe.label }, "\(hosted.tree())")
    }

    @Test func aRefusalTurnsTheMainButtonIntoOpenSettings() async throws {
        let rig = NavigationRig(onboarded: false, status: .undetermined, answer: .denied)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await hosted.settle()
        rig.navigation.router.start()
        await hosted.settle()
        #expect(try #require(hosted.button(s.get("mic.allow", .ar))).activate())
        await hosted.settle()
        #expect(rig.permission.requests == 1)
        #expect(hosted.button(s.get("mic.allow", .ar)) == nil, "\(hosted.tree())")
        #expect(hosted.button(s.get("mic.openSettings", .ar)) != nil, "\(hosted.tree())")
        #expect(rig.conversation.calls.isEmpty)
    }

    @Test func deniedTheMainButtonOpensTheAppsSettingsPageAndNeverAsks() async throws {
        let rig = NavigationRig(onboarded: false, status: .denied)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await hosted.settle()
        rig.navigation.router.start()
        await hosted.settle()
        #expect(hosted.button(s.get("mic.allow", .ar)) == nil)
        #expect(try #require(hosted.button(s.get("mic.openSettings", .ar)), "\(hosted.tree())").activate())
        await hosted.settle()
        #expect(rig.settingsPage.opened == 1)
        #expect(rig.permission.requests == 0)
        #expect(rig.navigation.screen == .microphone(inPlace: false))
    }

    @Test func theSettingsPageIsTheAppsOwnPage() throws {
        var opened: [URL] = []
        AppSettingsPage.open(with: { opened.append($0) })
        #expect(opened == [try #require(URL(string: UIApplication.openSettingsURLString))])
        #expect(AppSettingsPage.url?.absoluteString == UIApplication.openSettingsURLString)
    }

    @Test func theSystemsRecordPermissionMapsToTheCoresStatus() {
        #expect(MicStatus(.undetermined as AVAudioApplication.recordPermission) == .undetermined)
        #expect(MicStatus(.granted as AVAudioApplication.recordPermission) == .granted)
        #expect(MicStatus(.denied as AVAudioApplication.recordPermission) == .denied)
    }

    // MARK: - The conversation's place without the permission

    @Test func notNowIsOnlyInTheFirstPlaceAndTheSecondOpensHistoryAndSettings() async throws {
        let rig = NavigationRig(onboarded: false, status: .undetermined)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await hosted.settle()
        rig.navigation.router.start()
        await hosted.settle()
        #expect(try #require(hosted.button(s.get("mic.later", .ar))).activate())
        await hosted.settle()

        #expect(rig.navigation.screen == .microphone(inPlace: true))
        #expect(hosted.button(s.get("mic.later", .ar)) == nil, "\(hosted.tree())")
        #expect(hosted.button(s.get("mic.allow", .ar)) != nil)
        for (title, pushed) in [("history.title", PushedScreen.history), ("settings.title", .settings)] {
            #expect(try #require(hosted.button(s.get(title, .ar)), "\(hosted.tree())").activate())
            await hosted.settle()
            #expect(rig.navigation.path == [pushed])
            #expect(try #require(hosted.button(s.get("a11y.back", .ar)), "\(hosted.tree())").activate())
            await hosted.settle()
            #expect(rig.navigation.path.isEmpty)
            #expect(hosted.button(s.get("mic.allow", .ar)) != nil, "\(hosted.tree())")
        }
        #expect(rig.conversation.calls.isEmpty)
    }

    @Test func aLaunchWithThePermissionRevokedShowsTheMicrophoneScreenInTheConversationsPlace() async throws {
        let rig = NavigationRig(onboarded: true, status: .denied)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await hosted.settle()
        #expect(rig.navigation.screen == .microphone(inPlace: true))
        #expect(hosted.button(s.get("mic.openSettings", .ar)) != nil, "\(hosted.tree())")
        #expect(hosted.button(s.get("mic.later", .ar)) == nil)
        #expect(hosted.button(s.get("history.title", .ar)) != nil)
        #expect(hosted.button(s.get("settings.title", .ar)) != nil)
        #expect(rig.conversation.calls.isEmpty)
        #expect(!hosted.elements().contains { $0.label == ConversationProbe.label })
    }

    // MARK: - What the router is told

    @Test func theScenesPhaseIsForwarded() async throws {
        let rig = NavigationRig(onboarded: true, status: .granted)
        let phase = PhaseBox()
        let hosted = Hosted(rig.view(strings: s, phase: phase))
        defer { hosted.close() }
        await hosted.settle()
        #expect(rig.conversation.calls == ["visible"])
        phase.value = .inactive
        await hosted.settle()
        #expect(rig.conversation.calls == ["visible", "hidden"])
        phase.value = .active
        await hosted.settle()
        #expect(rig.conversation.calls == ["visible", "hidden", "visible"])
        phase.value = .background
        await hosted.settle()
        #expect(rig.conversation.calls == ["visible", "hidden", "visible", "hidden"])
    }

    @Test func aPermissionRevokedWhileAwayShowsTheMicrophoneScreenOnReturn() async throws {
        let rig = NavigationRig(onboarded: true, status: .granted)
        let phase = PhaseBox()
        let hosted = Hosted(rig.view(strings: s, phase: phase))
        defer { hosted.close() }
        await hosted.settle()
        phase.value = .background
        await hosted.settle()
        rig.permission.status = .denied
        phase.value = .active
        await hosted.settle()
        #expect(rig.navigation.screen == .microphone(inPlace: true))
        #expect(hosted.button(s.get("mic.openSettings", .ar)) != nil, "\(hosted.tree())")
        #expect(rig.conversation.calls == ["visible", "hidden"])
    }

    /// The stack's path shrinking by two at once (as when the system pops to the root) closes both screens in the
    /// router, one `back()` each; the stack follows the router's path, and a path the stack makes longer is ignored.
    @Test func thePathShrinkingByTwoClosesBothScreens() async throws {
        let history = MemoryHistoryStore()
        let id = try history.save(id: nil, startedAt: Date(), pair: savedArTr, exchanges: savedRentDialogue)
        let rig = NavigationRig(onboarded: true, status: .granted, history: history)
        let hosted = Hosted(rig.view(strings: s))
        defer { hosted.close() }
        await hosted.settle()
        rig.navigation.router.openHistory()
        rig.navigation.screens.openSaved(id, router: rig.navigation.router)
        await hosted.settle()
        #expect(rig.navigation.path == [.history, .saved(id)])
        #expect(navigationController(in: hosted.host)?.viewControllers.count == 3)
        #expect(rig.conversation.calls == ["visible", "hidden"])

        rig.navigation.stackPath = [.history, .saved(id), .settings]
        #expect(rig.navigation.path == [.history, .saved(id)])

        rig.navigation.stackPath = []
        await hosted.settle()
        #expect(rig.navigation.path.isEmpty)
        #expect(rig.navigation.router.path.isEmpty)
        #expect(navigationController(in: hosted.host)?.viewControllers.count == 1)
        #expect(rig.conversation.calls == ["visible", "hidden", "visible"])

        rig.navigation.router.openHistory()
        rig.navigation.screens.openSaved(id, router: rig.navigation.router)
        rig.navigation.stackPath = [.history]
        #expect(rig.navigation.router.path == [.history])
    }

    // MARK: - The status bar and the text size

    /// With a dark system setting: the light scheme (dark status-bar content) over Welcome and the conversation, the
    /// system's dark over the microphone screen and over a screen pushed on the conversation.
    @Test func onlyWelcomeAndTheConversationAskForTheLightScheme() async throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "the hosted tests run in the app, which has a window scene")
        scene.traitOverrides.userInterfaceStyle = .dark
        defer { scene.traitOverrides.remove(UITraitUserInterfaceStyle.self) }

        let first = NavigationRig(onboarded: false, status: .undetermined)
        do {
            let hosted = Hosted(first.view(strings: s), scene: scene)
            defer { hosted.close() }
            await hosted.settle()
            #expect(topStyle(hosted) == .light, "Welcome")
            first.navigation.router.start()
            await hosted.settle()
            #expect(topStyle(hosted) == .dark, "the microphone screen")
        }

        let later = NavigationRig(onboarded: true, status: .granted)
        let hosted = Hosted(later.view(strings: s), scene: scene)
        defer { hosted.close() }
        await hosted.settle()
        #expect(topStyle(hosted) == .light, "the conversation")
        #expect(later.seen.colorScheme == .light)
        later.navigation.router.openHistory()
        await hosted.settle()
        #expect(hosted.button(s.get("a11y.back", .ar)) != nil, "\(hosted.tree())")
        #expect(topStyle(hosted) == .dark, "history pushed over the conversation")
        later.navigation.router.back()
        await hosted.settle()
        #expect(topStyle(hosted) == .light, "the conversation again")
    }

    /// The handheld layout is Ink all over: with a light system setting the conversation asks for the dark scheme
    /// (light status-bar content) while it is handheld, the light scheme while it is facing, and a screen pushed over
    /// it still follows the system (A62).
    @Test func theHandheldConversationAsksForTheDarkScheme() async throws {
        let scene = try #require(
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first,
            "the hosted tests run in the app, which has a window scene")
        scene.traitOverrides.userInterfaceStyle = .light
        defer { scene.traitOverrides.remove(UITraitUserInterfaceStyle.self) }

        let rig = NavigationRig(onboarded: true, status: .granted)
        let layout = LayoutBox()
        layout.handheld = true
        let hosted = Hosted(rig.view(strings: s, layout: layout), scene: scene)
        defer { hosted.close() }
        await hosted.settle()
        #expect(topStyle(hosted) == .dark, "the handheld conversation")
        rig.navigation.router.openSettings()
        await hosted.settle()
        #expect(topStyle(hosted) == .light, "settings pushed over the handheld conversation")
        rig.navigation.router.back()
        await hosted.settle()
        #expect(topStyle(hosted) == .dark, "the handheld conversation again")
        layout.handheld = false
        await hosted.settle()
        #expect(topStyle(hosted) == .light, "the facing conversation")
    }

    @Test func theTextSizeIsCappedAtAccessibility3() async throws {
        for (asked, seen) in [(DynamicTypeSize.accessibility5, DynamicTypeSize.accessibility3), (.large, .large)] {
            let rig = NavigationRig(onboarded: true, status: .granted)
            let hosted = Hosted(rig.view(strings: s).environment(\.dynamicTypeSize, asked))
            defer { hosted.close() }
            await hosted.settle()
            #expect(rig.seen.dynamicTypeSize == seen, "\(asked)")
        }
    }

    /// Start stays on a small screen at the largest text size the app allows, whole and inside the window.
    @Test func startIsWholeOnASmallScreenAtALargeTextSize() async throws {
        let size = CGSize(width: 375, height: 667)
        let hosted = Hosted(
            WelcomeScreen(strings: s, onStart: {}).environment(\.dynamicTypeSize, .accessibility3), size: size)
        defer { hosted.close() }
        await hosted.settle()
        let start = try #require(hosted.button(s.get("welcome.start", .ar)), "\(hosted.tree())").frame
        #expect(start.minY >= 0 && start.maxY <= size.height, "\(start)")
        #expect(start.height >= 52, "\(start)")
    }

    // MARK: - The wordmarks

    /// Each wordmark of design/brand/ is in the asset catalogue as three template layers whose paths are the design
    /// file's, by colour: the letters (`#0B1423`), the owner's (`#E4472B`) and the guest's (`#0FA596`).
    @Test func theWordmarksAreTheDesignFilesInThreeLayers() throws {
        for name in ["wordmark-ar", "wordmark-latin"] {
            let design = try svgPaths(repository.appendingPathComponent("design/brand/\(name).svg"))
            for (layer, colour) in [("letters", "#0B1423"), ("me", "#E4472B"), ("guest", "#0FA596")] {
                let asset = "\(name)-\(layer)"
                let file = repository.appendingPathComponent(
                    "ios/App/Resources/Assets.xcassets/\(asset).imageset/\(asset).svg")
                let paths = try svgPaths(file)
                #expect(!paths.isEmpty, "\(asset)")
                #expect(paths.map { $0.d } == design.filter { $0.fill == colour }.map { $0.d }, "\(asset)")
                #expect(paths.allSatisfy { $0.fill == "#000000" }, "\(asset)")
                #expect(UIImage(named: asset) != nil, "\(asset) is not in the app's asset catalogue")
            }
            #expect(Set(design.map { $0.fill }) == ["#0B1423", "#E4472B", "#0FA596"], "\(name)")
        }
    }

    // MARK: - Helpers

    private func topStyle<V: View>(_ hosted: Hosted<V>) -> UIUserInterfaceStyle? {
        navigationController(in: hosted.host)?.topViewController?.traitCollection.userInterfaceStyle
    }

    private func navigationController(in controller: UIViewController) -> UINavigationController? {
        if let navigation = controller as? UINavigationController { return navigation }
        for child in controller.children {
            if let found = navigationController(in: child) { return found }
        }
        return nil
    }

    /// The repository, found from this file's own path (this file is directly in ios/AppTests/).
    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The `d` and `fill` of each `<path>` of an SVG file, in order.
    private func svgPaths(_ url: URL) throws -> [(d: String, fill: String)] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let path = try Regex(#"<path\s+d="([^"]*)"\s+fill="([^"]*)"\s*/>"#)
        return text.matches(of: path).compactMap { match in
            guard let d = match.output[1].substring, let fill = match.output[2].substring else { return nil }
            return (String(d), String(fill))
        }
    }
}

// MARK: - Fixtures of the tests

/// A permission whose status the test sets; asked, it takes `answer` as its status and says whether that is granted.
@MainActor final class FakeMicPermission: MicPermission {
    var status: MicStatus
    var answer: MicStatus
    private(set) var requests = 0

    init(_ status: MicStatus, answer: MicStatus) {
        self.status = status
        self.answer = answer
    }

    func request() async -> Bool {
        requests += 1
        status = answer
        return status == .granted
    }
}

/// What the router told the conversation, in order.
@MainActor final class FakeConversationScreen: ConversationScreen {
    private(set) var calls: [String] = []

    func onVisible() { calls.append("visible") }
    func onHidden() { calls.append("hidden") }
    func continueSaved(id: Int) { calls.append("continue \(id)") }
}

/// An audio route that is always granted and counts what it is asked.
@MainActor final class CountingRoute: AudioRoute {
    var onInterruption: (@MainActor (AudioInterruption) -> Void)?
    private(set) var acquires = 0
    private(set) var releases = 0
    private(set) var acquired = false

    func acquire() -> Bool {
        acquires += 1
        acquired = true
        return true
    }

    func release() {
        releases += 1
        acquired = false
    }
}

/// What a saved conversation's copy and share were given.
@MainActor final class TextLog {
    var copied: [String] = []
    var shared: [String] = []
}

/// How often the app's page in Settings was opened.
@MainActor final class SettingsPageLog {
    var opened = 0
}

/// What the conversation's place reads from its environment.
@MainActor final class SeenEnvironment {
    var colorScheme: ColorScheme?
    var dynamicTypeSize: DynamicTypeSize?
}

/// The scene's phase as the test sets it.
@MainActor @Observable final class PhaseBox {
    var value: ScenePhase = .active
}

/// The conversation's layout as the test sets it.
@MainActor @Observable final class LayoutBox {
    var handheld = false
}

/// The navigation over in-memory settings, a fake permission and a fake conversation; the conversation's place draws
/// `ConversationProbe`. The pushed screens use `history` and, for a saved conversation's replay, connections that the
/// test drives (`factory`), one slot, a player over a fake sink and a route that counts what it is asked; copy and
/// share are recorded.
@MainActor final class NavigationRig {
    let settings: MemorySettings
    let permission: FakeMicPermission
    let conversation: FakeConversationScreen
    let settingsPage: SettingsPageLog
    let seen = SeenEnvironment()
    let history: any HistoryStore
    let factory: TransportFactory
    let route: CountingRoute
    let texts: TextLog
    let navigation: NavigationModel

    init(
        onboarded: Bool, status: MicStatus, answer: MicStatus = .denied,
        history: any HistoryStore = MemoryHistoryStore()
    ) {
        let settings = MemorySettings(Settings(onboarded: onboarded))
        let permission = FakeMicPermission(status, answer: answer)
        let conversation = FakeConversationScreen()
        let page = SettingsPageLog()
        let scheduler = ClockScheduler()
        let factory = TransportFactory()
        let route = CountingRoute()
        let texts = TextLog()
        self.factory = factory
        self.route = route
        self.texts = texts
        self.settings = settings
        self.permission = permission
        self.conversation = conversation
        self.history = history
        settingsPage = page
        navigation = NavigationModel(
            router: AppRouter(
                settings: settings, permission: permission, conversation: conversation,
                openAppSettings: { page.opened += 1 }
            ),
            screens: PushedScreens(
                history: history, settings: settings,
                newSession: { hello, pair, initial in
                    SessionClient(
                        newTransport: { factory.make("00000000-0000-4000-8000-000000000000") },
                        hello: hello, pair: pair, initial: initial, scheduler: scheduler)
                },
                slot: SessionSlot(), player: PCMPlayer(sink: FakeSink(), scheduler: scheduler), route: route,
                scheduler: scheduler, copy: { texts.copied.append($0) }, share: { texts.shared.append($0) })
        )
    }

    func view(strings: Strings, phase: PhaseBox = PhaseBox(), layout: LayoutBox = LayoutBox()) -> some View {
        RigView(rig: self, strings: strings, phase: phase, layout: layout)
    }
}

private struct RigView: View {
    let rig: NavigationRig
    let strings: Strings
    let phase: PhaseBox
    let layout: LayoutBox

    var body: some View {
        let seen = rig.seen
        let layout = layout
        AppNavigation(navigation: rig.navigation, strings: strings, handheld: { layout.handheld }) { _ in
            ConversationProbe(seen: seen)
        }
        .environment(\.scenePhase, phase.value)
    }
}

/// Stands in the conversation's place: an element labelled `label`, recording its colour scheme and text size.
struct ConversationProbe: View {
    static let label = "conversation-probe"
    let seen: SeenEnvironment
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Text(verbatim: Self.label)
            .onAppear { record() }
            .onChange(of: colorScheme) { record() }
            .onChange(of: dynamicTypeSize) { record() }
    }

    private func record() {
        seen.colorScheme = colorScheme
        seen.dynamicTypeSize = dynamicTypeSize
    }
}
