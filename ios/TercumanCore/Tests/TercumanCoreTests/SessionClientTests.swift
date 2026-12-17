import Foundation
import Testing
@testable import TercumanCore

private let pair = LanguagePair(mine: .ar, guest: .tr)
private let hello = ClientMsg.hello(mine: .ar, guest: .tr, mode: .auto, speak: true, voice: .manCalm, rate: 1.0)
private let helloText = Wire.encodeClient(hello)
private let byeText = Wire.encodeClient(.bye)
private let ready = #"{"type":"ready","v":1,"session":"s","maxSeconds":1800}"#

private func partial(_ id: String, _ text: String) -> String {
    #"{"type":"partial","id":"\#(id)","who":"me","lang":"ar","text":"\#(text)"}"#
}
private func final(_ id: String, _ text: String, flags: String = "[]", who: String = "me", lang: String = "ar") -> String {
    #"{"type":"final","id":"\#(id)","who":"\#(who)","lang":"\#(lang)","text":"\#(text)","flags":\#(flags)}"#
}
private func translated(_ id: String, _ text: String, flags: String = "[]") -> String {
    #"{"type":"translated","id":"\#(id)","lang":"tr","text":"\#(text)","flags":\#(flags)}"#
}
private func audioStart(_ id: String) -> String { #"{"type":"audio.start","id":"\#(id)","sampleRate":24000}"# }
private func audioEnd(_ id: String) -> String { #"{"type":"audio.end","id":"\#(id)"}"# }
private func fatal(_ code: String) -> String { #"{"type":"error","code":"\#(code)","message":"m","fatal":true}"# }

private func saved(_ id: String, _ text: String) -> Utterance {
    Utterance(id: id, who: .guest, sourceLang: .tr, source: text, final: true,
              targetLang: .ar, target: "ت", translated: true)
}

private func ms(_ n: Int64) -> Duration { .milliseconds(n) }

/// A socket the test drives: it records what the client sends and delivers the events the test chooses.
@MainActor private final class FakeTransport: Transport {
    let createdAt: Duration
    private let autoOpen: Bool
    private var onEvent: (@MainActor (TransportEvent) -> Void)?
    var texts: [String] = []
    var binaries: [Data] = []
    var closed = false
    /// What `send` answers: false models a socket that no longer takes frames.
    var accepts = true
    /// Runs inside `send(text:)` after the text is taken, as an adapter that reports from inside the call would.
    var duringSend: ((String) -> Void)?
    /// Runs inside `close()`.
    var duringClose: (() -> Void)?

    init(createdAt: Duration, autoOpen: Bool) {
        self.createdAt = createdAt
        self.autoOpen = autoOpen
    }

    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        self.onEvent = onEvent
        if autoOpen { onEvent(.opened) }
    }

    func send(text: String) -> Bool {
        guard accepts else { return false }
        texts.append(text)
        duringSend?(text)
        return true
    }

    func send(binary: Data) -> Bool {
        guard accepts else { return false }
        binaries.append(binary)
        return true
    }

    func close() {
        closed = true
        duringClose?()
    }

    func emit(_ event: TransportEvent) { onEvent?(event) }

    var hellos: Int { texts.filter { $0 == helloText }.count }
}

/// One client on a virtual clock.
@MainActor private final class Rig {
    let scheduler = ManualScheduler()
    var transports: [FakeTransport] = []
    var timings: [ServerMsg] = []
    var audio: [AudioEvent] = []
    var states: [ConversationState] = []
    var endings: [EndReason?] = []
    private(set) var client: SessionClient!

    init(autoOpen: Bool = true, jitter: Double = 1.0, initial: [Utterance] = []) {
        client = SessionClient(
            newTransport: { [unowned self] in
                let t = FakeTransport(createdAt: scheduler.now, autoOpen: autoOpen)
                transports.append(t)
                return t
            },
            hello: { hello },
            pair: { pair },
            initial: initial,
            scheduler: scheduler,
            jitter: { jitter },
            onTiming: { [unowned self] in timings.append($0) }
        )
        client.onAudio = { [unowned self] in audio.append($0) }
        client.onState = { [unowned self] in states.append($0) }
        client.onEnded = { [unowned self] in endings.append($0) }
    }

    /// The newest transport; with none, records an issue and answers a socket that nothing reaches.
    var last: FakeTransport {
        guard let t = transports.last else {
            Issue.record("no transport was made")
            return FakeTransport(createdAt: .seconds(-1), autoOpen: false)
        }
        return t
    }
    var ids: [String] { client.state.utterances.map(\.id) }
    var connection: Connection { client.state.connection }

    func start() { client.start() }
    func open(_ t: FakeTransport? = nil) { (t ?? last).emit(.opened) }
    func serve(_ json: String..., on t: FakeTransport? = nil) { json.forEach { (t ?? last).emit(.text($0)) } }
    func binary(_ bytes: [UInt8], on t: FakeTransport? = nil) { (t ?? last).emit(.binary(Data(bytes))) }
    func close(_ code: Int, on t: FakeTransport? = nil) { (t ?? last).emit(.closed(code: code)) }
    func fail(_ status: Int?, on t: FakeTransport? = nil) { (t ?? last).emit(.failed(httpStatus: status)) }

    /// Started and online on a fresh connection.
    func online() { start(); serve(ready) }

    /// The next transport is made exactly `delay` of virtual time from now, not a millisecond sooner.
    func expectRetryAfter(_ delay: Duration, sourceLocation: SourceLocation = #_sourceLocation) {
        let before = transports.count
        scheduler.advance(by: delay - ms(1))
        #expect(transports.count == before, "no transport before \(delay)", sourceLocation: sourceLocation)
        scheduler.advance(by: ms(1))
        #expect(transports.count == before + 1, "a transport at \(delay)", sourceLocation: sourceLocation)
    }

    /// `action` makes one new transport with no virtual time passing.
    func expectTransportAtOnce(sourceLocation: SourceLocation = #_sourceLocation, _ action: () -> Void) {
        let before = transports.count
        let at = scheduler.now
        action()
        #expect(transports.count == before + 1, "a transport at once", sourceLocation: sourceLocation)
        #expect(last.createdAt == at, sourceLocation: sourceLocation)
    }

    /// No transport is made in the next minute of virtual time.
    func expectNoRetry(sourceLocation: SourceLocation = #_sourceLocation) {
        let before = transports.count
        scheduler.advance(by: .seconds(60))
        #expect(transports.count == before, "no new transport", sourceLocation: sourceLocation)
    }
}

@MainActor @Suite struct SessionClientTests {
    // MARK: opening

    @Test func sendsHelloOnOpenAndBecomesOnlineOnReady() {
        let rig = Rig(autoOpen: false)
        #expect(rig.connection == .connecting)
        rig.start()
        #expect(rig.transports.count == 1)
        #expect(rig.last.texts.isEmpty, "nothing is sent before the socket opens")
        rig.open()
        #expect(rig.last.texts == [helloText])
        #expect(rig.connection == .connecting)
        rig.serve(ready)
        #expect(rig.connection == .online)
    }

    @Test func startOnAClientThatIsStartedAndNotEndedDoesNothing() {
        let rig = Rig()
        rig.online()
        rig.start()
        #expect(rig.transports.count == 1)
        #expect(rig.connection == .online)
    }

    // MARK: back-off

    @Test func reconnectsAfter500To8000MsAndSendsHelloEachTime() {
        let rig = Rig()
        rig.start()
        let delays: [Duration] = [ms(500), ms(1000), ms(2000), ms(4000), ms(8000), ms(8000)]
        for delay in delays {
            rig.close(1006)
            #expect(rig.connection == .reconnecting)
            rig.expectRetryAfter(delay)
        }
        let gaps = zip(rig.transports, rig.transports.dropFirst()).map { $1.createdAt - $0.createdAt }
        #expect(gaps == delays)
        #expect(rig.transports.map(\.hellos) == Array(repeating: 1, count: 7))
    }

    @Test func jitterScalesTheDelay() {
        let up = Rig(jitter: 1.2)
        up.start(); up.close(1006)
        up.expectRetryAfter(ms(600))
        up.close(1006)
        up.expectRetryAfter(ms(1200))

        let down = Rig(jitter: 0.8)
        down.start(); down.close(1006)
        down.expectRetryAfter(ms(400))
    }

    @Test func aDrop10SecondsOrMoreAfterReadyStartsTheBackOffAgainFrom500Ms() {
        let rig = Rig()
        rig.start()
        rig.close(1006); rig.expectRetryAfter(ms(500))
        rig.close(1006); rig.expectRetryAfter(ms(1000))
        rig.serve(ready)
        rig.scheduler.advance(by: .seconds(10))
        rig.close(1006)
        rig.expectRetryAfter(ms(500))
    }

    @Test func aDropSoonerThan10SecondsAfterReadyTakesTheNextDelay() {
        let rig = Rig()
        rig.start()
        rig.close(1006); rig.expectRetryAfter(ms(500))
        rig.close(1006); rig.expectRetryAfter(ms(1000))
        rig.serve(ready)
        rig.scheduler.advance(by: ms(9999))
        rig.close(1006)
        rig.expectRetryAfter(ms(2000))
    }

    @Test func theOnlineTimerOfAConnectionThatDroppedDoesNotResetTheBackOffLater() {
        let rig = Rig()
        rig.start()
        rig.close(1006); rig.expectRetryAfter(ms(500))
        rig.serve(ready) // online at 0.5 s: the back-off would restart at 10.5 s
        rig.scheduler.advance(by: .seconds(5))
        rig.close(1006); rig.expectRetryAfter(ms(1000)) // dropped sooner than 10 s
        rig.scheduler.advance(by: .seconds(5)) // past 10.5 s, no ready on this connection
        rig.close(1006)
        rig.expectRetryAfter(ms(2000))
    }

    @Test func timeAfterAFatalErrorDoesNotCountAsOnlineForTheBackOff() {
        let rig = Rig()
        rig.start()
        rig.close(1006); rig.expectRetryAfter(ms(500))
        rig.serve(ready, fatal("stt_unavailable"))
        rig.scheduler.advance(by: .seconds(10))
        rig.close(1011)
        rig.expectRetryAfter(ms(1000))
    }

    @Test func startSetsTheBackOffBackToItsBeginning() {
        let rig = Rig()
        rig.start()
        rig.close(1006); rig.expectRetryAfter(ms(500))
        rig.close(1006); rig.expectRetryAfter(ms(1000))
        rig.client.stop()
        rig.start()
        rig.close(1006)
        rig.expectRetryAfter(ms(500))
    }

    // MARK: archiving

    @Test func onDisconnectTheScreenIsArchived() throws {
        let rig = Rig()
        rig.online()
        rig.serve(
            #"{"type":"state","phase":"speaking","who":"me"}"#,
            final("u1", "مرحبا", flags: #"[{"n":0,"start":0,"end":5}]"#),
            translated("u1", "Merhaba", flags: #"[{"n":0,"start":0,"end":7}]"#),
            #"{"type":"options","id":"u1","flag":0,"options":["أ","ب"]}"#,
            audioStart("u1"),
            partial("u2", "كيف")
        )
        let before = try #require(rig.client.state.utterances.first)
        #expect(before.sourceFlags.count == 1)
        #expect(before.targetFlags.count == 1)
        #expect(before.options.count == 1)
        #expect(rig.client.state.playing == "u1")
        rig.audio.removeAll()

        rig.close(1006)

        let s = rig.client.state
        var archived = before
        archived.id = "1/u1"
        archived.sourceFlags = []
        archived.targetFlags = []
        archived.options = [:]
        #expect(s.utterances == [archived])
        #expect(s.utterances.first?.source == "مرحبا")
        #expect(s.utterances.first?.target == "Merhaba")
        #expect(s.connection == .reconnecting)
        #expect(s.phase == .idle)
        #expect(s.who == nil)
        #expect(s.playing == nil)
        #expect(rig.audio == [.stop(id: nil)])
    }

    @Test func afterReconnectTheNewSessionsU1IsANewLineAfterTheArchivedOne() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"))
        rig.close(1006)
        rig.expectRetryAfter(ms(500))
        rig.serve(ready, final("u1", "Tabii", who: "guest", lang: "tr"))
        #expect(rig.ids == ["1/u1", "u1"])
        rig.close(1006)
        #expect(rig.ids == ["1/u1", "2/u1"])
        #expect(rig.client.state.utterances.map(\.source) == ["مرحبا", "Tabii"])
    }

    @Test func nCountsOnlyConnectionsThatOpened() {
        let rig = Rig(autoOpen: false)
        rig.start(); rig.open(); rig.serve(ready, final("u1", "a"))
        rig.close(1006)
        rig.expectRetryAfter(ms(500))
        rig.fail(nil) // never opened
        rig.expectRetryAfter(ms(1000))
        rig.open(); rig.serve(ready, final("u1", "b"))
        rig.close(1006)
        #expect(rig.ids == ["1/u1", "2/u1"])
    }

    @Test func initialUtterancesAreOnScreenBeforeTheFirstConnectionAndStayFirst() {
        let rig = Rig(initial: [saved("h/1", "Bir"), saved("h/2", "İki")])
        #expect(rig.ids == ["h/1", "h/2"])
        rig.online()
        rig.serve(final("u1", "مرحبا"))
        #expect(rig.ids == ["h/1", "h/2", "u1"])
    }

    @Test func archivingLeavesIdsThatAlreadyContainASlashExactlyAsTheyAre() {
        var flagged = saved("h/1", "Bir")
        flagged.sourceFlags = [Flag(n: 0, start: 0, end: 3)]
        let rig = Rig(initial: [flagged])
        rig.online()
        rig.serve(final("u1", "a"))
        rig.close(1006)
        #expect(rig.ids == ["h/1", "1/u1"])
        #expect(rig.client.state.utterances.first == flagged, "a saved line keeps even its flags")
        rig.expectRetryAfter(ms(500))
        rig.serve(ready, final("u1", "b"))
        rig.close(1006)
        #expect(rig.ids == ["h/1", "1/u1", "2/u1"])
    }

    // MARK: messages

    @Test func timingGoesToOnTimingAndLeavesTheStateUnchanged() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        let before = rig.client.state
        let calls = rig.states.count
        rig.serve(#"{"type":"timing","id":"u1","endpointMs":10,"finalMs":20,"firstTextMs":30}"#)
        #expect(rig.timings == [.timing(id: "u1", endpointMs: 10, finalMs: 20, firstTextMs: 30, firstAudioMs: nil)])
        #expect(rig.client.state == before)
        #expect(rig.states.count == calls)
    }

    @Test func anUndecodableTextIsIgnoredAndCounted() {
        let rig = Rig()
        rig.online()
        let before = rig.client.state
        rig.serve("not json", #"{"type":"nope"}"#, #"{"type":"partial","id":"u1"}"#)
        #expect(rig.client.undecoded == 3)
        #expect(rig.client.state == before)
        #expect(rig.connection == .online)
    }

    @Test func binaryFramesBecomeChunksForTheIdOfTheLastAudioStart() {
        let rig = Rig()
        rig.online()
        rig.binary([9]) // before any audio.start: not audio of any utterance
        rig.serve(final("u1", "a"), audioStart("u1"))
        rig.binary([1, 2, 3, 4])
        rig.serve(audioEnd("u1"))
        rig.binary([9]) // after audio.end
        #expect(rig.audio == [
            .start(id: "u1", sampleRate: 24000),
            .chunk(id: "u1", pcm: Data([1, 2, 3, 4])),
            .end(id: "u1"),
        ])
    }

    @Test func revisedForThePlayingIdEmitsStop() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"), final("u2", "b"), audioStart("u2"))
        rig.audio.removeAll()
        rig.serve(#"{"type":"revised","id":"u1","text":"c","flags":[]}"#)
        #expect(rig.audio.isEmpty, "u1 is not playing")
        rig.serve(#"{"type":"revised","id":"u2","text":"d","flags":[]}"#)
        #expect(rig.audio == [.stop(id: "u2")])
    }

    @Test func onStateIsCalledOncePerChangeAndNeverWhenNothingChanged() {
        let rig = Rig(autoOpen: false)
        rig.start() // already connecting: no change
        rig.open() // hello: no change
        #expect(rig.states.isEmpty)
        rig.serve(ready)
        #expect(rig.states.count == 1)
        rig.serve(#"{"type":"state","phase":"idle"}"#) // idle already
        rig.serve(#"{"type":"timing","id":"u1","endpointMs":1,"finalMs":2,"firstTextMs":3}"#)
        rig.serve("not json")
        rig.serve(#"{"type":"delta","id":"u9","text":"x"}"#) // no such utterance
        rig.start() // started and not ended
        #expect(rig.states.count == 1)
        rig.serve(partial("u1", "a"))
        #expect(rig.states.count == 2)
        rig.serve(final("u1", "a"))
        #expect(rig.states.count == 3)
        rig.close(1006)
        #expect(rig.states.count == 4)
        #expect(rig.states.last == rig.client.state)
        #expect(rig.states.map(\.connection) == [.online, .online, .online, .reconnecting])
    }

    // MARK: sending

    @Test func sendReturnsFalseAndSendAudioIsIgnoredWhileOffline() {
        let rig = Rig()
        rig.start() // open, not ready
        #expect(!rig.client.send(.resume))
        rig.client.sendAudio(Data(count: 1280))
        #expect(rig.last.texts == [helloText])
        #expect(rig.last.binaries.isEmpty)

        rig.serve(ready)
        #expect(rig.client.send(.resume))
        rig.client.sendAudio(Data(count: 1280))
        #expect(rig.last.texts == [helloText, Wire.encodeClient(.resume)])
        #expect(rig.last.binaries.count == 1)

        let dropped = rig.last
        rig.close(1006) // reconnecting
        #expect(!rig.client.send(.resume))
        rig.client.sendAudio(Data(count: 1280))
        #expect(dropped.texts.count == 2)
        #expect(dropped.binaries.count == 1)

        rig.expectRetryAfter(ms(500)) // nothing was queued for the new connection
        rig.serve(ready)
        #expect(rig.last.texts == [helloText])
        #expect(rig.last.binaries.isEmpty)

        rig.serve(fatal("internal")) // offline after a fatal error
        #expect(!rig.client.send(.resume))
    }

    @Test func sendReturnsFalseWhenTheTransportDoesNotAcceptTheText() {
        let rig = Rig()
        rig.online()
        rig.last.accepts = false
        #expect(!rig.client.send(.resume))
        #expect(rig.connection == .online)
    }

    @Test func sendingPauseEmitsStopNilAtOnce() {
        let rig = Rig()
        rig.online()
        rig.audio.removeAll()
        #expect(rig.client.send(.pause))
        #expect(rig.audio == [.stop(id: nil)])
        #expect(rig.last.texts.last == Wire.encodeClient(.pause))
        #expect(rig.client.send(.resume))
        #expect(rig.audio.count == 1, "resume stops nothing")
    }

    // MARK: how a connection ends

    @Test(arguments: [(4400, EndReason.other), (4401, .other), (4409, .other), (4429, .limit)])
    func closeCodesThatEndTheSessionEndInOfflineWithNoRetry(code: Int, reason: EndReason) {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        rig.audio.removeAll()
        rig.close(code)
        #expect(rig.connection == .offline)
        #expect(rig.client.ended == reason)
        #expect(rig.endings == [reason])
        #expect(rig.ids == ["1/u1"], "the screen is archived")
        #expect(rig.audio == [.stop(id: nil)])
        rig.expectNoRetry()
        #expect(rig.connection == .offline)
    }

    @Test(arguments: [1002, 1003, 1007, 1008, 1009, 1010])
    func closeCodesForAFaultInTheClientEndTheConnection(code: Int) {
        let rig = Rig()
        rig.online()
        rig.close(code)
        #expect(rig.connection == .offline)
        #expect(rig.client.ended == .other)
        rig.expectNoRetry()
    }

    @Test(arguments: [400, 401, 403, 404, 426])
    func anUpgradeRefusedForAFaultInTheClientEndsTheConnection(status: Int) {
        let rig = Rig(autoOpen: false)
        rig.start()
        rig.fail(status)
        #expect(rig.connection == .offline)
        #expect(rig.client.ended == .other)
        rig.expectNoRetry()
    }

    @Test(arguments: [nil, 503, 429, 500] as [Int?])
    func aNetworkFailureAndOtherRefusedUpgradesAreDrops(status: Int?) {
        let rig = Rig(autoOpen: false)
        rig.start()
        rig.fail(status)
        #expect(rig.connection == .reconnecting)
        #expect(rig.client.ended == nil)
        rig.expectRetryAfter(ms(500))
    }

    @Test func aFailureAfterTheSocketOpenedIsADropAndArchivesTheScreen() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        rig.audio.removeAll()
        rig.fail(nil)
        #expect(rig.ids == ["1/u1"])
        #expect(rig.connection == .reconnecting)
        #expect(rig.audio == [.stop(id: nil)])
        rig.expectRetryAfter(ms(500))
    }

    @Test(arguments: [1011, 1000, 1001, 1005, 1006, 1012, 1013, 4000, 4999])
    func close1011AndEveryCloseCodeNotNamedAreDrops(code: Int) {
        let rig = Rig()
        rig.online()
        rig.close(code)
        #expect(rig.connection == .reconnecting)
        #expect(rig.client.ended == nil)
        rig.expectRetryAfter(ms(500))
    }

    @Test func close1011AfterAFatalErrorMovesTheClientToReconnecting() {
        let rig = Rig()
        rig.online()
        rig.serve(fatal("stt_unavailable"))
        #expect(rig.connection == .offline)
        rig.close(1011)
        #expect(rig.connection == .reconnecting)
        #expect(rig.client.ended == nil)
        rig.expectRetryAfter(ms(500))
    }

    @Test func close4429AfterItsFatalErrorEndsWithLimit() {
        let rig = Rig()
        rig.online()
        rig.serve(fatal("limit_reached"))
        rig.close(4429)
        #expect(rig.connection == .offline)
        #expect(rig.client.ended == .limit)
        rig.expectNoRetry()
    }

    @Test func close4408ReconnectsAtOnceAndArchivesTheScreen() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        let at = rig.scheduler.now
        rig.close(4408)
        #expect(rig.transports.count == 2)
        #expect(rig.last.createdAt == at)
        #expect(rig.last.hellos == 1)
        #expect(rig.ids == ["1/u1"])
        #expect(rig.client.ended == nil)
        #expect(rig.scheduler.pending == 0, "no retry is waiting")
    }

    @Test func close4408DoesNotMoveThePositionInTheDelaySequence() {
        let rig = Rig()
        rig.start()
        rig.close(1006); rig.expectRetryAfter(ms(500))
        rig.expectTransportAtOnce { rig.close(4408) }
        rig.close(1006); rig.expectRetryAfter(ms(1000))
    }

    @Test func aCloseEventFromASocketTheClientAlreadyAbandonedIsIgnored() {
        let rig = Rig()
        rig.online()
        let a = rig.last
        rig.fail(nil, on: a) // the client gives up on A
        rig.expectRetryAfter(ms(500))
        rig.serve(ready) // B is online
        rig.audio.removeAll()
        let before = rig.client.state
        let calls = rig.states.count
        rig.close(4409, on: a)
        rig.serve(ready, final("u1", "late"), audioStart("u1"), on: a)
        rig.binary([1, 2], on: a)
        rig.fail(401, on: a)
        rig.open(a)
        #expect(rig.connection == .online)
        #expect(rig.client.ended == nil)
        #expect(rig.audio.isEmpty)
        #expect(rig.ids.isEmpty)
        #expect(rig.client.state == before)
        #expect(rig.states.count == calls)
        #expect(rig.client.undecoded == 0)
        #expect(a.hellos == 1, "no second hello on the abandoned socket")
        rig.expectNoRetry()
    }

    // MARK: start and stop

    @Test func stopSendsByeArchivesClosesTheTransportAndNeverReconnects() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"), partial("u2", "b"))
        rig.audio.removeAll()
        let t = rig.last
        rig.client.stop()
        #expect(t.texts.last == byeText)
        #expect(t.closed)
        #expect(rig.ids == ["1/u1"])
        #expect(rig.connection == .offline)
        #expect(rig.client.ended == nil)
        #expect(rig.audio == [.stop(id: nil)])
        rig.close(1000, on: t) // the socket's own close event after stop
        rig.expectNoRetry()
        #expect(!rig.client.send(.resume))
    }

    @Test func stopBeforeReadySendsNoByeAndCancelsAPendingRetry() {
        let rig = Rig()
        rig.start()
        rig.client.stop()
        #expect(rig.last.texts == [helloText])
        #expect(rig.last.closed)

        let again = Rig()
        again.start()
        again.close(1006) // a retry is pending
        again.client.stop()
        #expect(again.connection == .offline)
        again.expectNoRetry()
    }

    @Test func startAfterStopOpensTheNextConnection() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        rig.client.stop()
        rig.start()
        #expect(rig.transports.count == 2)
        #expect(rig.last.hellos == 1)
        #expect(rig.connection == .connecting)
        rig.serve(ready, final("u1", "b"))
        #expect(rig.ids == ["1/u1", "u1"])
        rig.close(1006)
        #expect(rig.ids == ["1/u1", "2/u1"])
    }

    @Test func startAfterTheConnectionEndedOpensTheNextConnectionAndClearsEnded() {
        let rig = Rig()
        rig.online()
        rig.close(4429)
        #expect(rig.client.ended == .limit)
        rig.start()
        #expect(rig.transports.count == 2)
        #expect(rig.client.ended == nil)
        #expect(rig.endings == [.limit, nil])
        #expect(rig.connection == .connecting)
        rig.serve(ready)
        #expect(rig.connection == .online)
    }

    @Test func endedIsNilWhileConnectingOnlineAndReconnecting() {
        let rig = Rig(autoOpen: false)
        #expect(rig.client.ended == nil)
        rig.start(); #expect(rig.client.ended == nil)
        rig.open(); rig.serve(ready); #expect(rig.client.ended == nil)
        rig.close(1006); #expect(rig.client.ended == nil)
        #expect(rig.endings.isEmpty, "onEnded is not called when nothing changed")
    }

    @Test func aFailureReportedFromInsideSendingByeDoesNotReconnectAStoppedClient() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        let t = rig.last
        t.duringSend = { [unowned t] text in
            if text == byeText { t.emit(.failed(httpStatus: nil)) }
        }
        rig.audio.removeAll()
        rig.client.stop()
        #expect(t.texts.last == byeText)
        #expect(t.closed)
        #expect(rig.scheduler.pending == 0, "nothing is scheduled after stop")
        #expect(rig.audio == [.stop(id: nil)])
        #expect(rig.connection == .offline)
        #expect(rig.client.ended == nil)
        #expect(rig.ids == ["1/u1"])
        rig.expectNoRetry()
        #expect(rig.transports.count == 1)
    }

    @Test func aCloseReportedFromInsideCloseDoesNotReconnectAStoppedClient() {
        let rig = Rig()
        rig.online()
        let t = rig.last
        t.duringClose = { [unowned t] in t.emit(.closed(code: 1006)) }
        rig.audio.removeAll()
        rig.client.stop()
        #expect(t.closed)
        #expect(rig.scheduler.pending == 0, "nothing is scheduled after stop")
        #expect(rig.audio == [.stop(id: nil)])
        #expect(rig.connection == .offline)
        rig.expectNoRetry()
        #expect(rig.transports.count == 1)
    }

    // MARK: callbacks that call back into the client

    @Test func onEndedThatStartsAgainOnALimitEnd() {
        let rig = Rig()
        let client = rig.client!
        client.onEnded = { [unowned rig] ended in
            rig.endings.append(ended)
            if ended == .limit { client.start() }
        }
        rig.online()
        rig.serve(final("u1", "a"))
        rig.close(4429)
        #expect(rig.transports.count == 2)
        #expect(rig.last.hellos == 1)
        #expect(client.ended == nil)
        #expect(rig.connection == .connecting)
        #expect(rig.ids == ["1/u1"])
        #expect(rig.endings == [.limit, nil])
        #expect(rig.states.map(\.connection) == [.online, .online, .offline, .connecting])
        #expect(rig.states.last == client.state)
        #expect(rig.audio == [.stop(id: nil)])
        rig.serve(ready)
        #expect(rig.connection == .online)
    }

    @Test func onStateThatPausesTheMomentTheStateBecomesOnline() {
        let rig = Rig()
        let client = rig.client!
        var wasOnline = false
        client.onState = { [unowned rig] state in
            rig.states.append(state)
            let online = state.connection == .online
            if online && !wasOnline { client.send(.pause) }
            wasOnline = online
        }
        rig.online()
        rig.serve(final("u1", "a"))
        #expect(rig.last.texts == [helloText, Wire.encodeClient(.pause)])
        #expect(rig.audio == [.stop(id: nil)])
        #expect(rig.states.map(\.connection) == [.online, .online])
    }

    @Test func onAudioThatStopsOnAStopEvent() {
        let rig = Rig()
        let client = rig.client!
        client.onAudio = { [unowned rig] event in
            rig.audio.append(event)
            if case .stop = event { client.stop() }
        }
        rig.online()
        rig.serve(final("u1", "a"), final("u2", "b"), audioStart("u2"))
        let t = rig.last
        rig.serve(#"{"type":"revised","id":"u2","text":"c","flags":[]}"#)
        #expect(t.texts.filter { $0 == byeText }.count == 1)
        #expect(t.closed)
        #expect(rig.audio == [.start(id: "u2", sampleRate: 24000), .stop(id: "u2"), .stop(id: nil)])
        #expect(rig.connection == .offline)
        #expect(rig.ids == ["1/u1", "1/u2"])
        #expect(rig.scheduler.pending == 0)
        rig.expectNoRetry()
        #expect(rig.transports.count == 1)
    }

    // MARK: visible and hidden

    @Test func whileHiddenAnOpenSocketStaysOpen() {
        let rig = Rig()
        rig.online()
        rig.client.setVisible(false)
        #expect(!rig.last.closed)
        #expect(rig.connection == .online)
        #expect(rig.client.send(.pause))
        rig.client.setVisible(true)
        #expect(rig.transports.count == 1, "a connection that is open is kept")
    }

    @Test func aDropWhileHiddenIsArchivedAndMakesNoTransportUntilVisibleThenOneAtOnce() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        rig.client.setVisible(false)
        rig.close(1006)
        #expect(rig.ids == ["1/u1"])
        #expect(rig.connection == .reconnecting)
        rig.expectNoRetry()
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
        #expect(rig.last.hellos == 1)
    }

    @Test func hidingCancelsAPendingRetryAndKeepsThePositionInTheDelaySequence() {
        let rig = Rig()
        rig.start()
        rig.close(1006) // retry pending at 500 ms
        rig.scheduler.advance(by: ms(100))
        rig.client.setVisible(false)
        rig.expectNoRetry()
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
        rig.close(1006)
        rig.expectRetryAfter(ms(1000))
    }

    @Test func aDropWhileHiddenDoesNotMoveThePositionInTheDelaySequence() {
        let rig = Rig()
        rig.start()
        rig.close(1006); rig.expectRetryAfter(ms(500))
        rig.client.setVisible(false)
        rig.close(1006) // archived, no retry
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
        rig.close(1006)
        rig.expectRetryAfter(ms(1000))
    }

    @Test func close4408WhileHiddenWaitsForVisible() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "a"))
        rig.client.setVisible(false)
        rig.close(4408)
        #expect(rig.ids == ["1/u1"])
        rig.expectNoRetry()
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
    }

    @Test func visibleAgainDoesNotConnectAClientThatIsStoppedOrEnded() {
        let stopped = Rig()
        stopped.online()
        stopped.client.setVisible(false); stopped.client.stop()
        stopped.client.setVisible(true)
        #expect(stopped.transports.count == 1)

        let ended = Rig()
        ended.online()
        ended.client.setVisible(false)
        ended.close(4401)
        ended.client.setVisible(true)
        #expect(ended.transports.count == 1)

        let never = Rig()
        never.client.setVisible(false); never.client.setVisible(true)
        #expect(never.transports.isEmpty)
    }

    @Test func startWhileHiddenConnectsWhenTheScreenIsVisible() {
        let rig = Rig()
        rig.client.setVisible(false)
        rig.start()
        #expect(rig.transports.isEmpty)
        rig.expectTransportAtOnce { rig.client.setVisible(true) }
    }
}

@MainActor private final class Ran { var value = false }

/// The one test that waits real time: the app's scheduler runs work after a short delay, and not cancelled work.
@MainActor @Suite struct ClockSchedulerTests {
    @Test(.timeLimit(.minutes(1))) func runsWorkAfterARealDelayAndCancelPreventsIt() async {
        let scheduler = ClockScheduler()
        let start = scheduler.now
        let cancelledRan = Ran()
        let cancelled = scheduler.after(.milliseconds(10)) { cancelledRan.value = true }
        cancelled.cancel()
        let ranAt: Duration = await withCheckedContinuation { done in
            _ = scheduler.after(.milliseconds(60)) { done.resume(returning: scheduler.now) }
        }
        #expect(ranAt - start >= .milliseconds(60))
        #expect(!cancelledRan.value, "cancelled work never runs, though its time passed 50 ms earlier")
    }
}
