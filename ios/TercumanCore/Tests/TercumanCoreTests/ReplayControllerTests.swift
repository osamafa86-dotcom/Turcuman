import Foundation
import Testing
@testable import TercumanCore

private let ready = #"{"type":"ready","v":1,"session":"s","maxSeconds":1800}"#
private func audioStart(_ id: String) -> String { #"{"type":"audio.start","id":"\#(id)","sampleRate":24000}"# }
private func audioEnd(_ id: String) -> String { #"{"type":"audio.end","id":"\#(id)"}"# }
private let limitReached = #"{"type":"error","code":"limit_reached","message":"m","fatal":true}"#

private let arTr = LanguagePair(mine: .ar, guest: .tr)

/// The first lines of `rent-dialogue`, as saved.
private let rent = [
    SavedExchange(who: .me, source: "مرحبا، البيت لسّا للإيجار؟", target: "Merhaba, ev hâlâ kiralık mı?"),
    SavedExchange(who: .guest, source: "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.", target: "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
]

private func decoded(_ texts: [String]) -> [ClientMsg] { texts.compactMap(TestDecode.client) }

/// A connection that opens when the test says so, records what is sent and delivers the events the test chooses.
@MainActor private final class ScriptedTransport: Transport {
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

    var sent: [ClientMsg] { decoded(texts) }
}

/// One replay controller with fakes for everything around it, on virtual time.
@MainActor private final class Rig {
    let scheduler = ManualScheduler()
    let player = FakePlayer()
    let route = FakeRoute()
    let settings: MemorySettings
    let slot = SessionSlot()
    private(set) var transports: [ScriptedTransport] = []
    private(set) var reported: [ReplayUi] = []
    private(set) var vm: ReplayController!

    init(_ exchanges: [SavedExchange] = rent, pair: LanguagePair = arTr, settings: Settings = Settings()) {
        self.settings = MemorySettings(settings)
        vm = ReplayController(
            pair: pair, exchanges: exchanges,
            newSession: { [unowned self] hello, pair, initial in
                SessionClient(
                    newTransport: { [unowned self] in
                        let t = ScriptedTransport()
                        transports.append(t)
                        return t
                    },
                    hello: hello, pair: pair, initial: initial, scheduler: scheduler, jitter: { 1.0 }
                )
            },
            slot: slot, player: player, route: route, settings: self.settings, scheduler: scheduler
        )
        vm.onChange = { [unowned self] in reported.append($0) }
    }

    var last: ScriptedTransport {
        guard let t = transports.last else {
            Issue.record("no transport was made")
            return ScriptedTransport()
        }
        return t
    }

    var ui: ReplayUi { vm.ui }

    func serve(_ json: String...) { json.forEach { last.emit(.text($0)) } }

    /// Taps line `line` and lets the session come online.
    func replayOnline(_ line: Int) {
        vm.replay(line: line)
        serve(ready)
    }

    /// The replays sent on the newest connection.
    var speaks: [ClientMsg] { last.sent.filter { if case .speak = $0 { true } else { false } } }

    var playbacks: [ClientMsg] { last.sent.filter { if case .playback = $0 { true } else { false } } }
}

@MainActor @Suite struct ReplayControllerTests {
    // MARK: - Opening the session

    @Test func aTapTakesTheSlotAndOpensAPushToTalkSessionWithTheSavedPairAndTheSettings() {
        let rig = Rig(pair: LanguagePair(mine: .ar, guest: .en), settings: Settings(voice: .clear, rate: 1.15, mode: .auto))
        // The conversation's session holds the slot and is online.
        let conversationTransport = ScriptedTransport()
        let conversation = SessionClient(
            newTransport: { conversationTransport },
            hello: { .hello(mine: .ar, guest: .tr, mode: .auto, speak: true, voice: .calm, rate: 1.0) }, pair: { arTr },
            scheduler: rig.scheduler
        )
        rig.slot.take(conversation)
        conversation.start()
        conversationTransport.emit(.text(ready))
        #expect(rig.transports.isEmpty)
        #expect(!conversationTransport.sent.contains(.bye))

        rig.vm.replay(line: 0)

        #expect(conversationTransport.sent.last == .bye)
        #expect(conversationTransport.closed)
        #expect(rig.transports.count == 1)
        #expect(rig.last.sent == [.hello(mine: .ar, guest: .en, mode: .ptt, speak: true, voice: .clear, rate: 1.15)])
    }

    @Test func theReplayIsSentOnceTheSessionIsOnline() {
        let rig = Rig()
        rig.vm.replay(line: 0)
        #expect(rig.speaks.isEmpty)
        rig.serve(ready)
        #expect(rig.speaks == [.speak(id: "r1", text: "Merhaba, ev hâlâ kiralık mı?", lang: .tr)])
    }

    @Test func aGuestLineIsReplayedInArabic() {
        let rig = Rig()
        rig.replayOnline(1)
        #expect(rig.speaks == [.speak(id: "r1", text: "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.", lang: .ar)])
    }

    @Test func settingsAreReadWhenTheSessionIsBuilt() {
        let rig = Rig()
        rig.settings.update { $0.voice = .clear; $0.rate = 0.85 }
        rig.vm.replay(line: 0)
        #expect(rig.last.sent == [.hello(mine: .ar, guest: .tr, mode: .ptt, speak: true, voice: .clear, rate: 0.85)])
    }

    @Test func furtherTapsUseTheOpenSessionWithTheNextIds() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.vm.replay(line: 1)
        rig.vm.replay(line: 0)
        #expect(rig.transports.count == 1)
        #expect(rig.speaks.map { if case let .speak(id, _, lang) = $0 { "\(id) \(lang)" } else { "" } } == ["r1 tr", "r2 ar", "r3 tr"])
    }

    @Test func oneReplayWaitsAndANewerTapReplacesIt() {
        let rig = Rig()
        rig.vm.replay(line: 0)
        rig.vm.replay(line: 1)
        rig.vm.replay(line: 1)
        #expect(rig.transports.count == 1)
        rig.serve(ready)
        #expect(rig.speaks == [.speak(id: "r1", text: rent[1].target, lang: .ar)])
    }

    @Test func aLineWithAGroupedNumberIsReplayedWithItsStoredText() {
        let stored = "Numaram 0532 555 12 34, kira 25.000 lira."
        let rig = Rig([SavedExchange(who: .me, source: "رقمي 0532 555 12 34", target: stored)])
        rig.replayOnline(0)
        guard case let .speak(_, text, _)? = rig.speaks.first else {
            Issue.record("no speak sent")
            return
        }
        #expect(text == stored)
        #expect(!text.unicodeScalars.contains { [0x2066, 0x2069, 0x00A0].contains($0.value) })
        #expect(!rig.last.texts.joined().contains("\\u2066"))
    }

    // MARK: - The 2000-character limit

    @Test func aTranslationOf2000CharactersCanBeReplayed() {
        let text = String(repeating: "a", count: 2000)
        let rig = Rig([SavedExchange(who: .me, source: "س", target: text)])
        #expect(rig.ui.lines.map(\.replay) == [.enabled])
        rig.replayOnline(0)
        #expect(rig.speaks == [.speak(id: "r1", text: text, lang: .tr)])
    }

    @Test func aTranslationOf2001CharactersHasItsButtonDisabledAndATapDoesNothing() {
        let rig = Rig([
            SavedExchange(who: .me, source: "س", target: String(repeating: "a", count: 2001)),
            SavedExchange(who: .guest, source: "x", target: String(repeating: "ب", count: 2001)),
        ])
        #expect(rig.ui.lines.map(\.replay) == [.disabled, .disabled])
        rig.vm.replay(line: 0)
        rig.vm.replay(line: 1)
        #expect(rig.transports.isEmpty)
        #expect(rig.route.acquires == 0)
    }

    @Test func theLimitCountsUTF16Units() {
        // 1000 characters outside the basic plane are 2000 UTF-16 units; one more is over the limit.
        let rig = Rig([
            SavedExchange(who: .me, source: "س", target: String(repeating: "\u{1F600}", count: 1000)),
            SavedExchange(who: .me, source: "س", target: String(repeating: "\u{1F600}", count: 1000) + "a"),
        ])
        #expect(rig.ui.lines.map(\.replay) == [.enabled, .disabled])
    }

    @Test func aLineWithoutTranslationOffersNoReplay() {
        let rig = Rig([SavedExchange(who: .me, source: "مرحبا", target: "")] + rent)
        #expect(rig.ui.lines.map(\.replay) == [.hidden, .enabled, .enabled])
        rig.vm.replay(line: 0)
        rig.vm.replay(line: 7)
        #expect(rig.transports.isEmpty)
    }

    @Test func theLinesCarryTheSavedTextsAndTheirArabicAndOtherText() {
        let rig = Rig()
        #expect(rig.ui.pair == arTr)
        #expect(rig.ui.lines.map(\.who) == [.me, .guest])
        #expect(rig.ui.lines.map(\.source) == rent.map(\.source))
        #expect(rig.ui.lines.map(\.target) == rent.map(\.target))
        #expect(rig.ui.lines.map(\.arabic) == [rent[0].source, rent[1].target])
        #expect(rig.ui.lines.map(\.other) == [rent[0].target, rent[1].source])
        #expect(rig.ui.playing == nil)
        #expect(rig.ui.caption == nil)
    }

    // MARK: - Audio

    @Test func audioReachesThePlayerOnlyAfterTheRouteIsAcquired() {
        let rig = Rig()
        let log = CallLog()
        rig.route.log = log
        rig.player.log = log
        rig.replayOnline(0)
        #expect(rig.route.acquired)
        #expect(log.entries == ["player.stopAll", "route.acquire"])
        #expect(rig.player.handled.isEmpty)
        rig.serve(audioStart("r1"))
        rig.last.emit(.binary(Data(count: 960)))
        rig.serve(audioEnd("r1"))
        #expect(rig.player.handled == [.start(id: "r1", sampleRate: 24000), .chunk(id: "r1", pcm: Data(count: 960)), .end(id: "r1")])
    }

    @Test func aRouteThatCannotBeHadOpensNoSession() {
        let rig = Rig()
        rig.route.acquireAnswer = false
        rig.vm.replay(line: 0)
        #expect(rig.route.acquires == 1)
        #expect(rig.transports.isEmpty)
        rig.route.acquireAnswer = true
        rig.vm.replay(line: 0)
        #expect(rig.transports.count == 1)
    }

    @Test func playerEventsAreReportedAsPlaybackAndMarkThePlayingLine() {
        let rig = Rig()
        rig.replayOnline(1)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        #expect(rig.ui.playing == 1)
        rig.serve(audioEnd("r1"))
        rig.player.report(.ended("r1"))
        #expect(rig.ui.playing == nil)
        #expect(rig.playbacks == [.playback(id: "r1", state: .started), .playback(id: "r1", state: .ended)])
        #expect(rig.reported.map(\.playing).contains(1))
        #expect(rig.reported.last == rig.ui)
    }

    @Test func aTapOnThePlayingLineStopsItAndPlaysItAgain() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        rig.vm.replay(line: 0)
        #expect(rig.player.handled.last == .stop(id: "r1"))
        #expect(rig.ui.playing == nil)
        #expect(Array(rig.last.sent.suffix(2)) == [
            .playback(id: "r1", state: .ended), .speak(id: "r2", text: rent[0].target, lang: .tr),
        ])
    }

    @Test func aTapOnAnotherLineReplacesTheOneThatPlaysAndItsLateAudioIsDropped() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        rig.vm.replay(line: 1)
        #expect(rig.player.handled.last == .stop(id: "r1"))
        #expect(rig.speaks.last == .speak(id: "r2", text: rent[1].target, lang: .ar))
        let before = rig.player.handled.count
        rig.last.emit(.binary(Data(count: 960))) // still r1's audio
        rig.serve(audioEnd("r1"), audioStart("r2"))
        rig.last.emit(.binary(Data(count: 480)))
        #expect(Array(rig.player.handled.dropFirst(before)) == [.start(id: "r2", sampleRate: 24000), .chunk(id: "r2", pcm: Data(count: 480))])
    }

    @Test func aReplaySentAndNotYetPlayingIsReplacedByANewerTap() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.vm.replay(line: 1)
        rig.serve(audioStart("r1"))
        rig.last.emit(.binary(Data(count: 960)))
        rig.serve(audioEnd("r1"))
        #expect(!rig.player.handled.contains(.start(id: "r1", sampleRate: 24000)))
        rig.serve(audioStart("r2"))
        #expect(rig.player.handled.last == .start(id: "r2", sampleRate: 24000))
    }

    @Test func anInterruptionSilencesThePlayer() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        let stops = rig.player.stopAlls
        #expect(rig.route.interrupt(.began))
        #expect(rig.player.stopAlls == stops + 1)
        #expect(rig.ui.playing == nil)
        #expect(rig.playbacks.last == .playback(id: "r1", state: .ended))
    }

    // MARK: - Closing the session when nothing plays

    @Test func theSessionIsStopped60SecondsAfterTheLastPlaybackEnded() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        rig.scheduler.advance(by: .seconds(90)) // a long playback is not cut
        #expect(!rig.last.closed)
        rig.serve(audioEnd("r1"))
        rig.player.report(.ended("r1"))
        rig.scheduler.advance(by: .milliseconds(59_999))
        #expect(!rig.last.closed)
        #expect(rig.route.acquired)
        rig.scheduler.advance(by: .milliseconds(1))
        #expect(rig.last.sent.last == .bye)
        #expect(rig.last.closed)
        #expect(!rig.route.acquired)
        #expect(rig.route.releases == 1)
    }

    @Test func theSessionIsStopped60SecondsAfterComingOnlineWhenNothingPlayed() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.scheduler.advance(by: .milliseconds(59_999))
        #expect(!rig.last.closed)
        rig.scheduler.advance(by: .milliseconds(1))
        #expect(rig.last.sent.last == .bye)
        #expect(rig.last.closed)
    }

    @Test func aTapRestartsTheWaitSoAReplayIsNotCutBeforeItPlays() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.scheduler.advance(by: .seconds(59))
        rig.vm.replay(line: 1)
        rig.scheduler.advance(by: .seconds(59))
        #expect(!rig.last.closed)
        rig.scheduler.advance(by: .seconds(1))
        #expect(rig.last.closed)
    }

    @Test func theNextTapAfterTheStopOpensANewSession() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.scheduler.advance(by: .seconds(60))
        #expect(rig.transports.count == 1)
        rig.vm.replay(line: 1)
        #expect(rig.transports.count == 2)
        #expect(rig.route.acquired)
        rig.serve(ready)
        #expect(rig.last.sent == [
            .hello(mine: .ar, guest: .tr, mode: .ptt, speak: true, voice: .calm, rate: 1.0),
            .speak(id: "r2", text: rent[1].target, lang: .ar),
        ])
    }

    @Test func noStopIsDueWhileTheConnectionIsDown() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.scheduler.advance(by: .seconds(30))
        rig.last.emit(.failed(httpStatus: nil))
        rig.scheduler.advance(by: .milliseconds(500)) // the client reconnects
        #expect(rig.transports.count == 2)
        rig.scheduler.advance(by: .seconds(40)) // not online: nothing is due
        #expect(!rig.last.closed)
        rig.serve(ready)
        rig.scheduler.advance(by: .milliseconds(59_999))
        #expect(!rig.last.closed)
        rig.scheduler.advance(by: .milliseconds(1))
        #expect(rig.last.closed)
    }

    // MARK: - The player and the route (ruling I37)

    @Test func thePlayerIsEmptiedWhenASessionOpensAndTheListenersAreTheReplays() {
        let rig = Rig()
        var conversationEvents: [PlaybackEvent] = []
        var conversationInterruptions: [AudioInterruption] = []
        rig.player.onEvent = { conversationEvents.append($0) }
        rig.route.onInterruption = { conversationInterruptions.append($0) }
        rig.player.report(.started("u3")) // conversation audio still in the player
        #expect(rig.player.stopAlls == 0)
        rig.vm.replay(line: 0)
        #expect(rig.player.stopAlls == 1)
        #expect(conversationEvents == [.started("u3"), .ended("u3")]) // emptied before the replay listens
        rig.serve(ready)
        rig.player.report(.started("r1"))
        #expect(rig.route.interrupt(.began))
        #expect(conversationEvents == [.started("u3"), .ended("u3")])
        #expect(conversationInterruptions.isEmpty)
        #expect(rig.playbacks == [.playback(id: "r1", state: .started), .playback(id: "r1", state: .ended)])
    }

    @Test func playbackIsReportedOnlyForTheReplaysItSent() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.player.report(.started("u7"))
        rig.player.report(.ended("u7"))
        rig.player.report(.started("r9"))
        #expect(rig.playbacks.isEmpty)
        #expect(rig.ui.playing == nil)
        #expect(rig.ui.waiting == 0)
    }

    /// Opens a session in which line 0 plays, with a recording listener in place before as the conversation's.
    private func playingWithConversationListener() -> (Rig, () -> [PlaybackEvent]) {
        let rig = Rig()
        var conversationEvents: [PlaybackEvent] = []
        rig.player.onEvent = { conversationEvents.append($0) }
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        conversationEvents = []
        return (rig, { conversationEvents })
    }

    @Test func theEndedThatEmptyingThePlayerReportsAtShutDownGoesNowhere() {
        let (rig, conversationEvents) = playingWithConversationListener()
        let stops = rig.player.stopAlls
        rig.vm.shutDown()
        #expect(rig.player.stopAlls == stops + 1)
        #expect(rig.last.sent.last == .bye)
        #expect(!rig.playbacks.contains(.playback(id: "r1", state: .ended)))
        #expect(conversationEvents().isEmpty)
    }

    @Test func theEndedThatEmptyingThePlayerReportsAfterAnEndedConnectionGoesNowhere() {
        let (rig, conversationEvents) = playingWithConversationListener()
        let sent = rig.last.texts.count
        rig.last.emit(.closed(code: 4401))
        #expect(!rig.route.acquired)
        #expect(rig.last.texts.count == sent)
        #expect(conversationEvents().isEmpty)
        #expect(rig.ui.playing == nil)
    }

    @Test func theEndedThatEmptyingThePlayerReportsAtTheIdleStopGoesNowhere() {
        let rig = Rig()
        var conversationEvents: [PlaybackEvent] = []
        rig.player.onEvent = { conversationEvents.append($0) }
        rig.replayOnline(0)
        conversationEvents = []
        rig.scheduler.advance(by: .seconds(60))
        #expect(rig.last.closed)
        rig.player.report(.started("r1")) // a late report after the stop
        rig.player.report(.ended("r1"))
        #expect(rig.last.sent.last == .bye)
        #expect(conversationEvents.isEmpty)
        #expect(rig.ui.playing == nil)
    }

    // MARK: - The line asked for (ruling I38)

    @Test func theLineAskedForIsWaitingUntilItPlays() {
        let rig = Rig()
        rig.vm.replay(line: 1)
        #expect(rig.ui.waiting == 1) // connecting
        rig.serve(ready)
        #expect(rig.speaks.count == 1)
        #expect(rig.ui.waiting == 1) // the speech is being made
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        #expect(rig.ui.playing == 1)
        #expect(rig.ui.waiting == nil)
        rig.player.report(.ended("r1"))
        #expect(rig.ui.waiting == nil)
    }

    @Test func aNewerTapMovesTheWaitingMark() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        rig.vm.replay(line: 1)
        #expect(rig.ui.playing == nil)
        #expect(rig.ui.waiting == 1)
        rig.vm.replay(line: 0)
        #expect(rig.ui.waiting == 0)
    }

    @Test func theWaitingMarkGoesWithAnEndedConnectionAndAtShutDown() {
        let ended = Rig()
        ended.vm.replay(line: 0)
        #expect(ended.ui.waiting == 0)
        ended.last.emit(.closed(code: 4401))
        #expect(ended.ui.waiting == nil)
        #expect(ended.ui.caption == .ended)

        let sentNotPlayed = Rig()
        sentNotPlayed.replayOnline(0)
        sentNotPlayed.last.emit(.closed(code: 4429))
        #expect(sentNotPlayed.ui.waiting == nil)

        let left = Rig()
        left.replayOnline(1)
        #expect(left.ui.waiting == 1)
        left.vm.shutDown()
        #expect(left.ui.waiting == nil)
        #expect(left.reported.last?.waiting == nil)
    }

    // MARK: - A replay lost to a dropped connection (ruling I39)

    @Test func aReplaySentAndLostToADropIsSentAgainWithTheNextId() {
        let rig = Rig()
        rig.replayOnline(1)
        let first = rig.last
        #expect(rig.speaks == [.speak(id: "r1", text: rent[1].target, lang: .ar)])
        first.emit(.failed(httpStatus: nil))
        #expect(rig.ui.waiting == 1)
        #expect(rig.ui.caption == .offline)
        rig.scheduler.advance(by: .milliseconds(500))
        #expect(rig.ui.waiting == 1)
        rig.serve(ready)
        #expect(rig.last !== first)
        #expect(rig.speaks == [.speak(id: "r2", text: rent[1].target, lang: .ar)])
        #expect(rig.ui.waiting == 1)
        #expect(rig.ui.caption == nil)
        // What still arrives for the abandoned id is ignored; the new one plays.
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        rig.player.report(.ended("r1"))
        #expect(!rig.player.handled.contains(.start(id: "r1", sampleRate: 24000)))
        #expect(rig.playbacks.isEmpty)
        #expect(rig.ui.playing == nil)
        rig.serve(audioStart("r2"))
        rig.player.report(.started("r2"))
        #expect(rig.ui.playing == 1)
        #expect(rig.ui.waiting == nil)
        #expect(rig.playbacks == [.playback(id: "r2", state: .started)])
    }

    @Test func aReplayLostToADropIsDroppedWhenTheConnectionThenEnds() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.last.emit(.failed(httpStatus: nil))
        #expect(rig.ui.waiting == 0)
        rig.scheduler.advance(by: .milliseconds(500))
        rig.last.emit(.closed(code: 4401))
        #expect(rig.ui.waiting == nil)
        #expect(rig.ui.caption == .ended)
        #expect(rig.last.sent == [.hello(mine: .ar, guest: .tr, mode: .ptt, speak: true, voice: .calm, rate: 1.0)])
        rig.scheduler.advance(by: .seconds(120))
        #expect(rig.transports.count == 2)
    }

    @Test func aReplayThatStartedPlayingIsNotSentAgainAfterADrop() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        rig.last.emit(.failed(httpStatus: nil)) // the player is silenced and reports `ended`
        #expect(rig.ui.waiting == nil)
        #expect(rig.ui.caption == nil)
        rig.scheduler.advance(by: .milliseconds(500))
        rig.serve(ready)
        #expect(rig.speaks.isEmpty)
    }

    @Test func aNewerTapDuringTheOutageReplacesTheLostReplay() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.last.emit(.failed(httpStatus: nil))
        rig.vm.replay(line: 1)
        #expect(rig.ui.waiting == 1)
        rig.scheduler.advance(by: .milliseconds(500))
        rig.serve(ready)
        #expect(rig.speaks == [.speak(id: "r2", text: rent[1].target, lang: .ar)])
    }

    @Test func aRouteRefusedAtOpenLeavesNoSessionAndNothingToRelease() {
        let rig = Rig()
        rig.route.acquireAnswer = false
        rig.vm.replay(line: 0)
        #expect(rig.ui.waiting == nil)
        rig.vm.shutDown()
        #expect(rig.route.releases == 0)
        #expect(rig.player.stopAlls == 1) // the one at open
    }

    // MARK: - The status caption

    @Test func aWaitingReplayShowsTheOfflineCaptionWhileTheConnectionIsDown() {
        let rig = Rig()
        rig.vm.replay(line: 0)
        #expect(rig.ui.caption == nil) // connecting
        rig.last.emit(.failed(httpStatus: nil))
        #expect(rig.ui.caption == .offline)
        rig.scheduler.advance(by: .milliseconds(500))
        rig.serve(ready)
        #expect(rig.ui.caption == nil)
        #expect(rig.speaks == [.speak(id: "r1", text: rent[0].target, lang: .tr)])
    }

    @Test func noCaptionWhenNothingWaits() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.serve(audioStart("r1"))
        rig.player.report(.started("r1"))
        rig.player.report(.ended("r1"))
        rig.last.emit(.failed(httpStatus: nil))
        #expect(rig.ui.caption == nil)
    }

    @Test func theDailyLimitDropsTheWaitingReplayAndShowsTheLimitCaption() {
        let rig = Rig()
        rig.vm.replay(line: 0)
        rig.serve(limitReached)
        rig.last.emit(.closed(code: 4429))
        #expect(rig.ui.caption == .limit)
        #expect(!rig.route.acquired)
        rig.scheduler.advance(by: .seconds(120))
        #expect(rig.transports.count == 1)
        // The next tap starts a new session and the caption goes.
        rig.vm.replay(line: 1)
        #expect(rig.transports.count == 2)
        #expect(rig.ui.caption == nil)
        rig.serve(ready)
        #expect(rig.speaks == [.speak(id: "r1", text: rent[1].target, lang: .ar)])
    }

    @Test func anEndedConnectionDropsTheWaitingReplayAndShowsTheEndedCaption() {
        let rig = Rig()
        rig.vm.replay(line: 0)
        rig.last.emit(.closed(code: 4401))
        #expect(rig.ui.caption == .ended)
        #expect(rig.last.sent.filter { if case .speak = $0 { true } else { false } }.isEmpty)
        #expect(rig.reported.last?.caption == .ended)
    }

    // MARK: - Leaving the screen

    @Test func leavingStopsTheClientSilencesThePlayerAndReleasesTheRoute() {
        let rig = Rig()
        let log = CallLog()
        rig.player.log = log
        rig.route.log = log
        rig.replayOnline(0)
        rig.player.report(.started("r1"))
        let mark = log.entries.count
        rig.vm.shutDown()
        #expect(rig.last.sent.last == .bye)
        #expect(rig.last.closed)
        #expect(Array(log.entries.dropFirst(mark)) == ["player.stopAll", "route.release"])
        #expect(!rig.route.acquired)
    }

    @Test func leavingIsIdempotentAndNothingLateChangesAnything() {
        let rig = Rig()
        rig.vm.replay(line: 0)
        let first = rig.last
        rig.vm.shutDown()
        let stops = rig.player.stopAlls
        let releases = rig.route.releases
        let reported = rig.reported.count
        let ui = rig.ui
        rig.vm.shutDown()
        first.emit(.text(ready))
        first.emit(.text(audioStart("r1")))
        rig.scheduler.advance(by: .seconds(300))
        #expect(rig.player.stopAlls == stops)
        #expect(rig.route.releases == releases)
        #expect(rig.transports.count == 1)
        #expect(first.sent.filter { if case .speak = $0 { true } else { false } }.isEmpty)
        #expect(rig.player.handled.isEmpty)
        #expect(rig.reported.count == reported)
        #expect(rig.ui == ui)
    }

    // MARK: - A replay after leaving (ruling I50: a stray disappear must not silence the screen)

    @Test func aReplayAfterShutDownOpensANewSessionAndSpeaks() {
        let rig = Rig()
        rig.replayOnline(0)
        let first = rig.last
        rig.vm.shutDown()
        #expect(first.sent.last == .bye)
        rig.vm.replay(line: 1)
        #expect(rig.transports.count == 2)
        #expect(rig.route.acquired)
        #expect(rig.ui.waiting == 1)
        rig.serve(ready)
        #expect(rig.speaks == [.speak(id: "r2", text: rent[1].target, lang: .ar)])
        #expect(rig.reported.last?.waiting == 1)
    }

    @Test func aReplayAfterTwoShutDownsOpensOneNewSession() {
        let rig = Rig()
        rig.replayOnline(0)
        rig.vm.shutDown()
        rig.vm.shutDown()
        let releases = rig.route.releases
        rig.vm.replay(line: 0)
        #expect(rig.transports.count == 2)
        #expect(rig.route.releases == releases)
        rig.serve(ready)
        #expect(rig.speaks == [.speak(id: "r2", text: rent[0].target, lang: .tr)])
    }

    @Test func lateEventsOfTheClosedSessionAreIgnoredOnceANewOneIsOpen() {
        let rig = Rig()
        rig.replayOnline(0)
        let first = rig.last
        rig.serve(audioStart("r1"))
        rig.vm.shutDown()
        rig.vm.replay(line: 1)
        rig.serve(ready)
        let second = rig.last
        let handled = rig.player.handled.count
        // The old connection and the player speak of r1 after the new session opened.
        first.emit(.text(audioStart("r1")))
        first.emit(.text(audioEnd("r1")))
        first.emit(.closed(code: 4401))
        rig.player.report(.started("r1"))
        rig.player.report(.ended("r1"))
        #expect(rig.player.handled.count == handled)
        #expect(second.sent.filter { if case .playback = $0 { true } else { false } }.isEmpty)
        #expect(rig.ui.playing == nil)
        #expect(rig.ui.waiting == 1)
        #expect(rig.ui.caption == nil)
        // The old session's idle wait is gone too: only the new one's stop comes, 60 s after its replay was sent.
        rig.scheduler.advance(by: .seconds(59))
        #expect(second.sent.last != .bye)
        #expect(rig.speaks == [.speak(id: "r2", text: rent[1].target, lang: .ar)])
    }

    @Test func leavingBeforeAnyReplayTouchesNothing() {
        let rig = Rig()
        var conversationEvents: [PlaybackEvent] = []
        rig.player.onEvent = { conversationEvents.append($0) }
        rig.vm.shutDown()
        #expect(rig.player.stopAlls == 0)
        #expect(rig.route.acquires == 0)
        #expect(rig.route.releases == 0)
        rig.player.report(.started("u1"))
        #expect(conversationEvents == [.started("u1")])
    }
}
