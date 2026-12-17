import Foundation
import Testing
@testable import Tercuman
import TercumanCore

/// The object graph, built over fakes for everything that touches the phone, and the test-launch guard.
@MainActor
struct AppContainerTests {
    @Test func theHostedTestsSeeNoContainer() {
        #expect(AppLaunch.isHostingTests())
        #expect(AppLaunch.container == nil)
        #expect(AppLaunch.start() == nil)
        #expect(AppLaunch.container == nil)
    }

    @Test func onlyXCTestsConfigurationMarksTheTestHost() {
        #expect(AppLaunch.isHostingTests(["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"]))
        #expect(!AppLaunch.isHostingTests([:]))
        #expect(!AppLaunch.isHostingTests(["HOME": "/tmp"]))
    }

    @Test func theConversationRunsOnTheContainersAudioAndConnectsWithTheInstallId() throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let factory = TransportFactory()
        let mic = FakeMic()
        let route = FakeRoute()
        let container = AppContainer(
            strings: try AppContainer.bundledStrings(), defaults: scratch.defaults, mic: mic, sink: FakeSink(),
            route: route, newTransport: factory.make, aroundHidden: { $0() }
        )
        #expect(factory.made.isEmpty) // nothing connects before the conversation is visible
        #expect(!route.acquired && !mic.running)
        #expect(SettingsStore.isInstallId(container.installId))
        #expect(container.history is MemoryHistoryStore)
        #expect(container.mic === mic)
        #expect(container.route === route)

        container.conversation.onVisible()
        let t = try #require(factory.last)
        #expect(t.installId == container.installId)
        #expect(route.acquired && mic.running)
        t.emit(.opened)
        #expect(t.types == ["hello"])

        container.conversation.onHidden()
        #expect(!route.acquired && !mic.running)
    }

    @Test func theSettingsAreThoseOfTheDefaultsGivenAndReachTheConversation() throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        SettingsStore(defaults: scratch.defaults).update { $0.guest = .en }
        let container = AppContainer(
            strings: try AppContainer.bundledStrings(), defaults: scratch.defaults, mic: FakeMic(), sink: FakeSink(),
            route: FakeRoute(), newTransport: TransportFactory().make, aroundHidden: { $0() }
        )
        #expect(container.settings.current.guest == .en)
        #expect(container.conversation.pair == LanguagePair(mine: .ar, guest: .en))
        container.conversation.setHandheld(true)
        #expect(SettingsStore(defaults: scratch.defaults).current.layoutHandheld)
    }

    @Test func newSessionBuildsAClientThatConnectsWithTheInstallId() throws {
        let scratch = ScratchDefaults()
        defer { scratch.remove() }
        let factory = TransportFactory()
        let container = AppContainer(
            strings: try AppContainer.bundledStrings(), defaults: scratch.defaults, mic: FakeMic(), sink: FakeSink(),
            route: FakeRoute(), newTransport: factory.make, aroundHidden: { $0() }
        )
        let pair = LanguagePair(mine: .ar, guest: .tr)
        let client = container.newSession(
            { .hello(mine: .ar, guest: .tr, mode: .auto, speak: true, voice: .manCalm, rate: 1.0) }, { pair }, []
        )
        client.start()
        let t = try #require(factory.last)
        #expect(t.installId == container.installId)
        t.emit(.opened)
        #expect(t.types == ["hello"])
        client.stop()
        #expect(t.closed)
    }

    /// The app's history is the store on the phone; when that cannot be opened, one in memory, so that translation
    /// works even when history cannot.
    @Test func aHistoryStoreThatCannotBeOpenedFallsBackToOneInMemory() throws {
        struct Refused: Error {}
        #expect(AppContainer.onDeviceHistory({ throw Refused() }) is MemoryHistoryStore)
        let store = try SwiftDataHistoryStore.inMemory()
        #expect(AppContainer.onDeviceHistory({ store }) === store)
    }

    @Test func theBundledStringsAreRead() throws {
        let strings = try AppContainer.bundledStrings()
        #expect(strings.keys.count == 80)
        #expect(strings.lookup("app.name", .ar) != nil)
    }

    @Test func theEngineAddressIsBuiltFromTheBuildValuesAndTheTokenIsKept() {
        let config = EngineConfig(info: [
            "EngineHost": "engine.example.invalid", "EnginePath": "/v1/session", "AppToken": "made-up-token",
        ])
        #expect(config.url?.absoluteString == "wss://engine.example.invalid/v1/session")
        #expect(config.token == "made-up-token")
        let empty = EngineConfig(info: ["EngineHost": "", "EnginePath": "/v1/session", "AppToken": ""])
        #expect(empty.url == nil)
        #expect(EngineConfig(info: [:]).url == nil)
    }

    @Test func anUnusableHostGivesNoAddress() {
        for host in ["", "   ", "not an address", "engine.example.invalid/v1", "wss://engine.example.invalid", ":"] {
            #expect(EngineAddress.url(host: host, path: "/v1/session") == nil, "for '\(host)'")
        }
        #expect(EngineAddress.url(host: "engine.example.invalid", path: "v1") == nil)
        #expect(
            EngineAddress.url(host: " engine.example.invalid:8443 ", path: "/v1/session")?.absoluteString
                == "wss://engine.example.invalid:8443/v1/session"
        )
    }

    @Test func printingTheEngineConfigNeverShowsTheTokenOrTheAddress() {
        let config = EngineConfig(info: [
            "EngineHost": "engine.example.invalid", "EnginePath": "/v1/session", "AppToken": "made-up-secret-token",
        ])
        var dumped = ""
        dump(config, to: &dumped)
        #expect(!dumped.isEmpty)
        for text in [String(describing: config), String(reflecting: config), "\(config)", dumped] {
            #expect(!text.contains("made-up-secret-token"), "\(text)")
            #expect(!text.contains("engine.example.invalid"), "\(text)")
        }
        #expect(config.token == "made-up-secret-token") // still there for the transport
    }
}
