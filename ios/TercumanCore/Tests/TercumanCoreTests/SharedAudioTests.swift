import Foundation
import Testing
@testable import TercumanCore

// The conversation logic and the saved-conversation replay share one session slot, one player and one route
// (ruling I37).

private let strings: Strings = {
    do {
        return try Strings(json: Data(contentsOf: repoRoot.appending(path: "design/strings.json")))
    } catch {
        fatalError("design/strings.json: \(error)")
    }
}()

private let ready = #"{"type":"ready","v":1,"session":"s","maxSeconds":1800}"#
private func audioStart(_ id: String) -> String { #"{"type":"audio.start","id":"\#(id)","sampleRate":24000}"# }
private let rent = [
    SavedExchange(who: .me, source: "مرحبا، البيت لسّا للإيجار؟", target: "Merhaba, ev hâlâ kiralık mı?"),
    SavedExchange(who: .guest, source: "Evet, hâlâ kiralık.", target: "نعم، ما زال للإيجار."),
]

/// A connection that opens at once, records what is sent and delivers the events the test chooses.
@MainActor private final class Connection: Transport {
    private var onEvent: (@MainActor (TransportEvent) -> Void)?
    private(set) var texts: [String] = []
    private(set) var closed = false

    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        self.onEvent = onEvent
        onEvent(.opened)
    }

    func send(text: String) -> Bool {
        texts.append(text)
        return true
    }

    func send(binary: Data) -> Bool { true }
    func close() { closed = true }
    func emit(_ event: TransportEvent) { onEvent?(event) }
    var sent: [ClientMsg] { texts.compactMap(TestDecode.client) }
}

/// The conversation logic and replay controllers on one slot, player and route, on virtual time.
@MainActor private final class World {
    let scheduler = ManualScheduler()
    let slot = SessionSlot()
    let mic = FakeMic()
    let player = FakePlayer()
    let route = FakeRoute()
    let settings = MemorySettings()
    private(set) var conversationConnections: [Connection] = []
    private(set) var replayConnections: [Connection] = []
    private(set) var conversation: ConversationController!

    init() {
        conversation = ConversationController(
            newSession: factory { [unowned self] in conversationConnections.append($0) },
            slot: slot, mic: mic, player: player, route: route, settings: settings, history: MemoryHistoryStore(),
            strings: strings, clock: { Date(timeIntervalSince1970: 1_000_000) }
        )
    }

    func replayController() -> ReplayController {
        ReplayController(
            pair: LanguagePair(mine: .ar, guest: .tr), exchanges: rent,
            newSession: factory { [unowned self] in replayConnections.append($0) },
            slot: slot, player: player, route: route, settings: settings, scheduler: scheduler
        )
    }

    private func factory(_ made: @escaping @MainActor (Connection) -> Void) -> SessionFactory {
        { [unowned self] hello, pair, initial in
            SessionClient(
                newTransport: {
                    let c = Connection()
                    made(c)
                    return c
                },
                hello: hello, pair: pair, initial: initial, scheduler: scheduler, jitter: { 1.0 }
            )
        }
    }

    var conversationLast: Connection { conversationConnections.last ?? Connection() }
    var replayLast: Connection { replayConnections.last ?? Connection() }

    /// The conversation was on screen and online, then the history was opened over it.
    func conversationThenHistory() {
        conversation.onVisible()
        conversationLast.emit(.text(ready))
        conversation.onHidden()
    }

    /// `replay` opens its session and line 0 plays.
    func replaying(_ replay: ReplayController) {
        replay.replay(line: 0)
        replayLast.emit(.text(ready))
        replayLast.emit(.text(audioStart("r1")))
        player.report(.started("r1"))
    }

    /// The conversation is shown again and online.
    func conversationBack() {
        conversation.onVisible()
        conversationLast.emit(.text(ready))
    }
}

@MainActor @Suite struct SharedAudioTests {
    /// Checks that the conversation, back on screen, has the player, the route and the microphone.
    private func expectConversationOwnsTheAudio(_ world: World, replayTexts: Int) {
        #expect(world.route.acquired)
        #expect(world.mic.running)
        let conversation = world.conversationLast
        world.player.report(.started("u1"))
        #expect(conversation.sent.last == .playback(id: "u1", state: .started))
        world.player.report(.ended("u1"))
        #expect(conversation.sent.last == .playback(id: "u1", state: .ended))
        #expect(world.route.interrupt(.began))
        #expect(conversation.sent.last == .pause)
        #expect(!world.mic.running)
        #expect(world.replayLast.texts.count == replayTexts)
    }

    @Test func theConversationShownBeforeTheReplayIsShutDownKeepsTheAudio() {
        let world = World()
        world.conversationThenHistory()
        let replay = world.replayController()
        world.replaying(replay)
        #expect(replay.ui.playing == 0)
        let stops = world.player.stopAlls

        world.conversationBack()

        // The replay lost the slot: its session is closed and its audio stopped.
        #expect(world.replayLast.sent.last == .bye)
        #expect(world.replayLast.closed)
        #expect(world.player.stopAlls == stops + 1)
        #expect(replay.ui.playing == nil)
        #expect(replay.ui.waiting == nil)
        #expect(replay.ui.caption == nil)
        let replayTexts = world.replayLast.texts.count
        let releases = world.route.releases

        replay.shutDown()
        #expect(world.player.stopAlls == stops + 1)
        #expect(world.route.acquired)
        #expect(world.route.releases == releases)
        #expect(world.replayLast.texts.count == replayTexts)
        expectConversationOwnsTheAudio(world, replayTexts: replayTexts)
    }

    @Test func theUsualOrderEndsTheSameWay() {
        let world = World()
        world.conversationThenHistory()
        let replay = world.replayController()
        world.replaying(replay)
        let stops = world.player.stopAlls

        replay.shutDown()
        #expect(world.replayLast.sent.last == .bye)
        #expect(world.player.stopAlls == stops + 1)
        #expect(!world.route.acquired)
        world.conversationBack()

        #expect(replay.ui.playing == nil)
        #expect(replay.ui.waiting == nil)
        #expect(replay.ui.caption == nil)
        expectConversationOwnsTheAudio(world, replayTexts: world.replayLast.texts.count)
    }

    @Test func aSecondReplayControllerClosesTheFirstWithoutItsShutDown() {
        let world = World()
        world.conversationThenHistory()
        let first = world.replayController()
        world.replaying(first)
        let firstConnection = world.replayLast
        let releases = world.route.releases

        let second = world.replayController()
        second.replay(line: 1)
        // The first lost the slot: closed, its audio stopped and its route acquisition released, before the second
        // acquired the route.
        #expect(firstConnection.sent.last == .bye)
        #expect(firstConnection.closed)
        #expect(first.ui.playing == nil)
        #expect(world.route.releases == releases + 1)
        #expect(world.route.acquired)
        world.replayLast.emit(.text(ready))
        #expect(world.replayLast !== firstConnection)
        #expect(world.replayLast.sent.last == .speak(id: "r1", text: rent[1].target, lang: .ar))
        world.replayLast.emit(.text(audioStart("r1")))
        world.player.report(.started("r1"))
        #expect(second.ui.playing == 1)
        #expect(world.replayLast.sent.last == .playback(id: "r1", state: .started))
        #expect(firstConnection.texts.filter { $0.contains("playback") }.count == 1) // its own r1 only

        // The first is dropped without `shutDown()`; the second is left as usual; the conversation gets its events.
        second.shutDown()
        world.conversationBack()
        expectConversationOwnsTheAudio(world, replayTexts: world.replayLast.texts.count)
        #expect(first.ui.playing == nil)
    }
}
