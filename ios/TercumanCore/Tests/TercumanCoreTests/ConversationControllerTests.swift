import Foundation
import Testing
@testable import TercumanCore

private let strings: Strings = {
    do {
        return try Strings(json: Data(contentsOf: repoRoot.appending(path: "design/strings.json")))
    } catch {
        fatalError("design/strings.json: \(error)")
    }
}()
private let arTr = LanguagePair(mine: .ar, guest: .tr)
private let arEn = LanguagePair(mine: .ar, guest: .en)
private let frame = Data(count: 1280)

// fix-a-word: the flagged word is "القصر" (UTF-16 offsets 21 to 26).
private let heard = "ممكن أشوفه اليوم بعد القصر؟"
private let finalFlagged = final("u1", heard, flags: #"[{"n":0,"start":21,"end":26}]"#)

// Server messages; `me` speaks Arabic, the guest Turkish.
private let ready = #"{"type":"ready","v":1,"session":"s","maxSeconds":1800}"#
private func state(_ phase: String, _ who: String? = nil) -> String {
    who.map { #"{"type":"state","phase":"\#(phase)","who":"\#($0)"}"# } ?? #"{"type":"state","phase":"\#(phase)"}"#
}
private func final(_ id: String, _ text: String, who: String = "me", flags: String = "[]") -> String {
    #"{"type":"final","id":"\#(id)","who":"\#(who)","lang":"\#(who == "me" ? "ar" : "tr")","text":"\#(text)","flags":\#(flags)}"#
}
private func delta(_ id: String, _ text: String) -> String { #"{"type":"delta","id":"\#(id)","text":"\#(text)"}"# }
private func translated(_ id: String, _ text: String, lang: String = "tr") -> String {
    #"{"type":"translated","id":"\#(id)","lang":"\#(lang)","text":"\#(text)","flags":[]}"#
}
private func options(_ id: String, _ flag: Int, _ a: String, _ b: String) -> String {
    #"{"type":"options","id":"\#(id)","flag":\#(flag),"options":["\#(a)","\#(b)"]}"#
}
private func audioStart(_ id: String) -> String { #"{"type":"audio.start","id":"\#(id)","sampleRate":24000}"# }
private func fatalError(code: String) -> String { #"{"type":"error","code":"\#(code)","message":"m","fatal":true}"# }

private func wire(_ msg: ClientMsg) -> String { Wire.encodeClient(msg) }
private func hello(guest: Lang = .tr, mode: ListenMode = .auto, speak: Bool = true, voice: Voice = .manCalm, rate: Double = 1.0) -> String {
    wire(.hello(mine: .ar, guest: guest, mode: mode, speak: speak, voice: voice, rate: rate))
}

/// The `type` of a client message as sent on the wire.
private func typeOf(_ text: String) -> String {
    if case .string(let type)? = (try? JSONValue(text))?["type"] { return type }
    return "?"
}

private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

/// A connection that opens at once, records what is sent (also as "send <type>" in the shared log) and delivers the
/// events the test chooses.
@MainActor private final class LoggedTransport: Transport {
    private let log: CallLog
    private var onEvent: (@MainActor (TransportEvent) -> Void)?
    private(set) var texts: [String] = []
    private(set) var binaries: [Data] = []
    private(set) var closed = false

    init(log: CallLog) { self.log = log }

    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        self.onEvent = onEvent
        onEvent(.opened)
    }

    func send(text: String) -> Bool {
        texts.append(text)
        log.add("send \(typeOf(text))")
        return true
    }

    func send(binary: Data) -> Bool {
        binaries.append(binary)
        return true
    }

    func close() { closed = true }

    func emit(_ event: TransportEvent) { onEvent?(event) }

    var types: [String] { texts.map(typeOf) }
}

/// A history in memory that records every save it is asked for: the id given and the number of exchanges.
@MainActor private final class CountingHistoryStore: HistoryStore {
    let inner = MemoryHistoryStore()
    private(set) var saves: [(id: Int?, count: Int)] = []
    func list(query: String) throws -> [SavedConversation] { try inner.list(query: query) }
    func conversation(id: Int) throws -> SavedConversation? { try inner.conversation(id: id) }
    func exchanges(id: Int) throws -> [SavedExchange] { try inner.exchanges(id: id) }
    func save(id: Int?, startedAt: Date, pair: LanguagePair, exchanges: [SavedExchange]) throws -> Int {
        saves.append((id, exchanges.count))
        return try inner.save(id: id, startedAt: startedAt, pair: pair, exchanges: exchanges)
    }
    func delete(id: Int) throws { try inner.delete(id: id) }
    func deleteAll() throws { try inner.deleteAll() }
}

/// A history whose saves fail.
@MainActor private final class FailingHistoryStore: HistoryStore {
    struct Failure: Error {}
    private(set) var attempts = 0
    func list(query: String) throws -> [SavedConversation] { [] }
    func conversation(id: Int) throws -> SavedConversation? { nil }
    func exchanges(id: Int) throws -> [SavedExchange] { [] }
    func save(id: Int?, startedAt: Date, pair: LanguagePair, exchanges: [SavedExchange]) throws -> Int {
        attempts += 1
        throw Failure()
    }
    func delete(id: Int) throws {}
    func deleteAll() throws {}
}

/// One controller with fakes for everything around it, on virtual time: the client's back-off runs on `scheduler`,
/// the controller's clock is `clock`.
@MainActor private final class Rig {
    let log = CallLog()
    let scheduler = ManualScheduler()
    private(set) var transports: [LoggedTransport] = []
    let mic = FakeMic()
    let player = FakePlayer()
    let route = FakeRoute()
    let store: MemorySettings
    let history: any HistoryStore
    let slot = SessionSlot()
    private(set) var undecoded: [Int] = []
    private(set) var reported: [ConversationUi] = []
    var clock = date(1_000_000)
    private(set) var vm: ConversationController!

    init(_ settings: Settings = Settings(), history: any HistoryStore = MemoryHistoryStore()) {
        store = MemorySettings(settings)
        self.history = history
        mic.log = log
        player.log = log
        route.log = log
        vm = ConversationController(
            newSession: { [unowned self] hello, pair, initial in
                SessionClient(
                    newTransport: { [unowned self] in
                        let t = LoggedTransport(log: log)
                        transports.append(t)
                        return t
                    },
                    hello: hello, pair: pair, initial: initial, scheduler: scheduler, jitter: { 1.0 }
                )
            },
            slot: slot, mic: mic, player: player, route: route, settings: store, history: history, strings: strings,
            clock: { [unowned self] in clock },
            onUndecoded: { [unowned self] in undecoded.append($0) }
        )
        vm.onChange = { [unowned self] in reported.append($0) }
    }

    /// The newest connection; with none, records an issue and answers one that nothing reaches.
    var last: LoggedTransport {
        guard let t = transports.last else {
            Issue.record("no transport was made")
            return LoggedTransport(log: CallLog())
        }
        return t
    }

    var ui: ConversationUi { vm.ui }

    func serve(_ json: String...) { json.forEach { last.emit(.text($0)) } }

    func serveFixture(_ name: String) throws {
        for line in try Fixtures.lines(name) where line.dir == "s2c" {
            if let msg = line.msg { last.emit(.text(msg)) } else if let size = line.binary { last.emit(.binary(Data(count: size))) }
        }
    }

    func online() {
        vm.onVisible()
        serve(ready)
    }

    /// The network fails; the client retries after its back-off (see `retry`).
    func drop() { last.emit(.failed(httpStatus: nil)) }

    func close(_ code: Int) { last.emit(.closed(code: code)) }

    /// The client's back-off: 500 ms after the first drop, 1000 ms after the second (jitter is 1 here).
    func retry(_ ms: Int64 = 500) { scheduler.advance(by: .milliseconds(ms)) }

    /// What was done to the microphone, player and route, and the pause, resume and bye sent, since `mark`.
    func controls(since mark: Int) -> [String] {
        log.entries.dropFirst(mark).filter { e in
            ["mic", "route", "player", "send pause", "send resume", "send bye"].contains { e.hasPrefix($0) }
        }
    }

    func act(_ action: () -> Void) -> [String] {
        let mark = log.entries.count
        action()
        return controls(since: mark)
    }

    /// Everything in the log since `mark`.
    func calls(since mark: Int) -> [String] { Array(log.entries.dropFirst(mark)) }

    func sent(_ t: LoggedTransport? = nil) -> [String] { (t ?? last).texts }

    func saved() throws -> [SavedConversation] { try history.list(query: "") }
}

@MainActor @Suite struct ConversationControllerTests {
    // MARK: - Visible, hidden, paused

    @Test func onVisibleStartsSessionAndMicrophoneOnHiddenSendsPauseStopsMicrophoneAndPlayerAndKeepsTheConnection() {
        let rig = Rig()
        #expect(rig.transports.isEmpty, "no session while the screen is not visible")
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire", "mic.start"])
        #expect(rig.transports.count == 1)
        #expect(rig.sent() == [hello()])
        rig.serve(ready)
        #expect(rig.act { rig.vm.onHidden() } == ["send pause", "mic.stop", "player.stopAll", "route.release"])
        #expect(!rig.last.closed, "the connection is kept")
        #expect(rig.transports.count == 1)
        #expect(!rig.mic.running)
    }

    @Test func onVisibleWhileVisibleAndOnHiddenWhileHiddenDoNothing() {
        let rig = Rig()
        rig.online()
        rig.route.interrupt(.began)
        #expect(rig.act { rig.vm.onVisible() } == [], "an interruption is not cleared by a second onVisible")
        #expect(!rig.mic.running)
        rig.vm.onHidden()
        rig.clock += 10
        let sent = rig.sent().count
        #expect(rig.act { rig.vm.onHidden() } == [])
        #expect(rig.sent().count == sent)
        rig.clock += 30 * 60 - 10
        rig.vm.onVisible()
        #expect(rig.transports.count == 2, "hidden since the first onHidden: 30 minutes have passed")
    }

    @Test func theSessionResumesOnReturnOnlyWhenTheUserHadNotPaused() {
        let rig = Rig()
        rig.online()
        rig.vm.onHidden()
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire", "mic.start", "send resume"])
        #expect(rig.act { rig.vm.toggleListening() } == ["send pause", "mic.stop", "player.stopAll", "route.release"])
        rig.vm.onHidden()
        #expect(rig.act { rig.vm.onVisible() } == [], "the user's pause outlasts the screen")
        #expect(rig.ui.seam == .paused)
        #expect(rig.act { rig.vm.toggleListening() } == ["route.acquire", "mic.start", "send resume"])
    }

    @Test func microphoneFramesGoToTheSessionOnlyWhileNotPaused() {
        let rig = Rig()
        rig.online()
        rig.mic.emit(frame)
        #expect(rig.last.binaries.count == 1)
        rig.vm.toggleListening()
        #expect(!rig.mic.emit(frame), "the microphone is stopped")
        #expect(rig.last.binaries.count == 1)
        rig.vm.toggleListening()
        rig.mic.emit(frame)
        #expect(rig.last.binaries.count == 2)
    }

    @Test func framesFlowInPushToTalkModeWithNoButtonDown() {
        let rig = Rig(Settings(mode: .ptt))
        rig.online()
        #expect(rig.mic.running)
        rig.mic.emit(frame)
        rig.mic.emit(frame)
        #expect(rig.last.binaries.count == 2)
    }

    @Test func playerStartedAndEndedAreReportedAsPlaybackMessagesAndTheSessionsAudioGoesToThePlayer() {
        let rig = Rig()
        rig.online()
        rig.serve(audioStart("u1"))
        #expect(rig.player.handled.last == .start(id: "u1", sampleRate: 24_000))
        rig.player.report(.started("u1"))
        rig.player.report(.ended("u1"))
        rig.player.report(.started("r1"))
        #expect(rig.sent().filter { typeOf($0) == "playback" } == [
            wire(.playback(id: "u1", state: .started)),
            wire(.playback(id: "u1", state: .ended)),
            wire(.playback(id: "r1", state: .started)),
        ])
    }

    @Test func theEndedThatStopAllReportsIsSentOnceAsPlaybackAndIsNothingElse() {
        let rig = Rig()
        rig.online()
        rig.serve(audioStart("u1"))
        rig.player.report(.started("u1"))
        #expect(rig.act { rig.vm.toggleListening() } == ["send pause", "mic.stop", "player.stopAll", "route.release"])
        #expect(Array(rig.sent().suffix(2)) == [wire(.pause), wire(.playback(id: "u1", state: .ended))])
        #expect(rig.sent().filter { typeOf($0) == "playback" } == [
            wire(.playback(id: "u1", state: .started)), wire(.playback(id: "u1", state: .ended)),
        ])
        #expect(rig.ui.seam == .paused, "still the user's pause")
        #expect(rig.act { rig.vm.toggleListening() } == ["route.acquire", "mic.start", "send resume"])
        #expect(rig.sent().filter { typeOf($0) == "playback" }.count == 2, "nothing more")
    }

    // MARK: - Interruptions and the microphone

    @Test func anAudioInterruptionPausesTheSessionAndKeepsTheRouteItsEndResumes() {
        let rig = Rig()
        rig.online()
        #expect(rig.act { rig.route.interrupt(.began) } == ["send pause", "mic.stop", "player.stopAll"],
                "no release(): the route must stay acquired to see the end")
        #expect(rig.ui.seam == .paused)
        #expect(!rig.mic.running)
        #expect(rig.act { rig.route.interrupt(.ended) } == ["route.acquire", "mic.start", "send resume"])
        #expect(rig.mic.running)
    }

    @Test func afterAnInterruptionWithNoEndTheUsersTapOrTheNextOnVisibleResumes() {
        let rig = Rig()
        rig.online()
        rig.route.interrupt(.began, permanent: true)
        #expect(rig.act { rig.vm.toggleListening() } == ["route.acquire", "mic.start", "send resume"])

        rig.route.interrupt(.began)
        #expect(rig.act { rig.vm.onHidden() } == ["route.release"], "hidden: released, no end will come")
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire", "mic.start", "send resume"])
    }

    @Test func theScreenHiddenDuringAnInterruptionReleasesTheRouteAndALateEndChangesNothing() {
        let rig = Rig()
        rig.online()
        rig.route.interrupt(.began)
        #expect(rig.act { rig.vm.onHidden() } == ["route.release"])
        #expect(!rig.route.interrupt(.ended), "a released route reports nothing")
        #expect(rig.act { rig.route.onInterruption?(.ended) } == [], "and a late end that came anyway changes nothing")
        #expect(!rig.mic.running)
    }

    @Test func aMicrophoneThatCannotStartHoldsTheSessionUntilTheUsersTap() {
        let rig = Rig()
        rig.mic.available = false
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire", "mic.start", "route.release"])
        rig.serve(ready)
        #expect(rig.sent() == [hello(), wire(.pause)], "held when the connection comes online")
        #expect(rig.ui.seam == .paused)
        #expect(!rig.ui.canReplay)
        rig.mic.available = true
        #expect(rig.act { rig.vm.toggleListening() } == ["route.acquire", "mic.start", "send resume"])
        #expect(rig.ui.seam == .idle)
    }

    @Test func refusedAudioFocusHoldsTheSessionUntilTheNextOnVisible() {
        let rig = Rig()
        rig.route.acquireAnswer = false
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire"])
        rig.serve(ready)
        #expect(rig.sent() == [hello(), wire(.pause)])
        rig.vm.onHidden()
        rig.route.acquireAnswer = true
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire", "mic.start", "send resume"])
    }

    @Test func aMicrophoneThatStopsByItselfHoldsTheSessionUntilTheUsersTapOrTheNextOnVisible() {
        let rig = Rig()
        rig.online()
        #expect(rig.act { rig.mic.stopByItself() } == ["send pause", "mic.stop", "player.stopAll", "route.release"])
        #expect(rig.ui.seam == .paused)
        #expect(!rig.ui.canReplay)
        #expect(rig.act { rig.vm.toggleListening() } == ["route.acquire", "mic.start", "send resume"])

        rig.mic.stopByItself()
        rig.vm.onHidden()
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire", "mic.start", "send resume"])
        #expect(rig.sent().filter { $0 == wire(.pause) }.count == 2, "one pause per hold; hiding a held session adds none")
    }

    @Test func pauseIsSentAgainWhenAHeldSessionGetsANewConnectionAndOnlyThen() {
        let rig = Rig()
        rig.online()
        rig.vm.toggleListening()
        rig.drop()
        rig.retry()
        #expect(rig.transports.count == 2)
        rig.serve(ready)
        #expect(rig.last.types == ["hello", "pause"])
        rig.vm.toggleListening()
        rig.drop()
        rig.retry(1000)
        #expect(rig.transports.count == 3)
        rig.serve(ready)
        #expect(rig.last.types == ["hello"], "a session that is not held starts unpaused")
    }

    @Test func pauseIsSentAgainWhenASessionHeldOnlyByAnInterruptionGetsANewConnection() {
        let rig = Rig()
        rig.online()
        rig.route.interrupt(.began)
        rig.drop()
        rig.retry()
        rig.serve(ready)
        #expect(rig.last.types == ["hello", "pause"])
        #expect(rig.route.acquired, "the route is kept for the end of the interruption (A43)")
        #expect(rig.act { rig.route.interrupt(.ended) } == ["route.acquire", "mic.start", "send resume"])
    }

    // MARK: - A tap while the connection is away (A47)

    @Test func aTapWhileReconnectingChangesNothingAndTheSessionIsListeningWhenTheConnectionReturns() {
        let rig = Rig()
        rig.online()
        rig.drop()
        #expect(rig.act { rig.vm.toggleListening() } == [])
        #expect(rig.ui.seam == .off)
        rig.retry()
        rig.serve(ready)
        #expect(rig.last.types == ["hello"], "no pause on the new connection")
        #expect(rig.mic.running)
        #expect(rig.ui.seam == .idle)
    }

    @Test func aSessionPausedBeforeADropIsStillPausedAfterItAndATapDuringTheDropDidNotResumeIt() {
        let rig = Rig()
        rig.online()
        rig.vm.toggleListening()
        rig.drop()
        #expect(rig.act { rig.vm.toggleListening() } == [])
        rig.retry()
        rig.serve(ready)
        #expect(rig.last.types == ["hello", "pause"])
        #expect(!rig.mic.running)
        #expect(rig.ui.seam == .paused)
    }

    // MARK: - Saving is synchronous (A48)

    @Test func theSaveAskedForInOnHiddenHasFinishedWhenItReturnsAndShutDownLosesNothing() throws {
        let history = CountingHistoryStore()
        let rig = Rig(history: history)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"), final("u2", "Evet", who: "guest"), delta("u2", "نع"))
        let saved = try #require(try rig.saved().first)
        #expect(history.saves.count == 1)
        rig.vm.onHidden()
        #expect(history.saves.count == 2, "onHidden saved")
        #expect(history.saves.last?.id == saved.id)
        rig.vm.shutDown()
        #expect(history.saves.count == 2)
        #expect(try rig.saved().map(\.id) == [saved.id])
        #expect(try rig.history.exchanges(id: saved.id) == [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
    }

    @Test func aReplacedConversationIsSavedUnderItsOwnIdAndTheNewOneGetsAnother() throws {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.setGuestLanguage(.en) // saves the old one again
        rig.serve(ready, final("u1", "شكرا"), translated("u1", "Thanks", lang: "en"))
        let all = try rig.saved()
        #expect(all.count == 2)
        let old = try #require(all.first { $0.guest == .tr })
        let new = try #require(all.first { $0.guest == .en })
        #expect(old.id != new.id)
        #expect(try rig.history.exchanges(id: old.id) == [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
        #expect(try rig.history.exchanges(id: new.id) == [SavedExchange(who: .me, source: "شكرا", target: "Thanks")])
    }

    // MARK: - Seam, ended, toggleListening

    @Test func seamStateIdleMeAndGuestFollowWhoPausedOffInPushToTalkModeAndWhenNotOnline() {
        let rig = Rig()
        rig.vm.onVisible()
        #expect(rig.ui.seam == .off, "connecting")
        rig.serve(ready, state("idle"))
        #expect(rig.ui.seam == .idle)
        rig.serve(state("hearing", "me"))
        #expect(rig.ui.seam == .me)
        rig.serve(state("translating", "guest"))
        #expect(rig.ui.seam == .guest)
        rig.serve(state("speaking", "me"))
        #expect(rig.ui.seam == .me)
        rig.serve(state("idle"))
        #expect(rig.ui.seam == .idle)
        rig.vm.toggleListening()
        #expect(rig.ui.seam == .paused, "at the tap, before the engine says so")
        rig.serve(state("paused"))
        #expect(rig.ui.seam == .paused)
        rig.vm.toggleListening()
        rig.serve(state("idle"))
        #expect(rig.ui.seam == .idle)
        rig.store.update { $0.mode = .ptt }
        #expect(rig.ui.seam == .off)
        #expect(rig.ui.mode == .ptt)
        rig.store.update { $0.mode = .auto }
        #expect(rig.ui.seam == .idle)
        rig.drop()
        #expect(rig.ui.seam == .off, "reconnecting")
    }

    @Test(arguments: [ListenMode.auto, .ptt])
    func theSpeakerFollowsWhoWhileHearingTranslatingOrSpeakingAndIsNilWhenIdleOrPaused(mode: ListenMode) {
        let rig = Rig(Settings(mode: mode))
        rig.online()
        rig.serve(state("idle"))
        #expect(rig.ui.speaker == nil, "idle")
        rig.serve(state("hearing", "me"))
        #expect(rig.ui.speaker == .me, "hearing me")
        rig.serve(state("translating", "guest"))
        #expect(rig.ui.speaker == .guest, "translating guest")
        rig.serve(state("speaking", "me"))
        #expect(rig.ui.speaker == .me, "speaking me")
        rig.serve(state("hearing", "guest"))
        #expect(rig.ui.speaker == .guest, "hearing guest")
        rig.serve(state("paused"))
        #expect(rig.ui.speaker == nil, "paused")
        rig.serve(state("idle"))
        #expect(rig.ui.speaker == nil, "idle again")
        rig.vm.shutDown()
    }

    @Test func whenTheConnectionHasEndedTheSeamIsOffTheMicrophoneStopsAndATapStartsANewSession() {
        let rig = Rig()
        rig.online()
        #expect(rig.act { rig.close(4401) } == ["mic.stop", "player.stopAll", "route.release"])
        #expect(rig.ui.ended == .other)
        #expect(rig.ui.seam == .off)
        #expect(rig.ui.ownerCaption == Caption(title: strings.get("status.ended", .ar), kind: .ended))
        #expect(rig.ui.guestCaption == Caption(title: strings.get("status.ended", .tr), kind: .ended))
        #expect(rig.act { rig.vm.toggleListening() } == ["route.acquire", "mic.start"])
        #expect(rig.transports.count == 2)
        #expect(rig.ui.ended == nil)
        rig.serve(ready)
        rig.close(4429)
        #expect(rig.ui.ended == .limit)
        #expect(rig.ui.ownerCaption == Caption(title: strings.get("status.limit", .ar), kind: .limit))
    }

    @Test func inPushToTalkModeToggleListeningDoesNothingUnlessTheConnectionHasEnded() {
        let rig = Rig(Settings(mode: .ptt))
        rig.online()
        #expect(rig.act { rig.vm.toggleListening() } == [])
        #expect(rig.transports.count == 1)
        rig.close(4409)
        rig.vm.toggleListening()
        #expect(rig.transports.count == 2)
        #expect(rig.sent().first == hello(mode: .ptt))
    }

    @Test func changingTheModeToPushToTalkClearsTheUsersPause() {
        let rig = Rig()
        rig.online()
        rig.vm.toggleListening()
        let mark = rig.log.entries.count
        rig.store.update { $0.mode = .ptt }
        #expect(rig.controls(since: mark) == ["route.acquire", "mic.start", "send resume"])
        #expect(rig.sent().last == wire(.config(mode: .ptt)))
    }

    @Test func pushToTalkSendsPttDownAndUpForThePressedSideOnlyInPttMode() {
        let auto = Rig()
        auto.online()
        auto.vm.talk(.me, down: true)
        auto.vm.talk(.me, down: false)
        #expect(auto.last.types.filter { $0 == "ptt" } == [], "auto mode sends no ptt")

        let rig = Rig(Settings(mode: .ptt))
        rig.vm.onVisible()
        rig.vm.talk(.me, down: true) // not online yet
        rig.serve(ready)
        rig.vm.talk(.me, down: true)
        rig.vm.talk(.guest, down: true) // the other side while one is down
        rig.vm.talk(.guest, down: false)
        rig.vm.talk(.me, down: false)
        #expect(rig.sent().filter { typeOf($0) == "ptt" } == [wire(.ptt(who: .me, down: true)), wire(.ptt(who: .me, down: false))])
        rig.vm.talk(.guest, down: true)
        rig.drop()
        rig.retry()
        rig.serve(ready)
        rig.vm.talk(.guest, down: false)
        #expect(rig.last.types.filter { $0 == "ptt" } == [], "a press is forgotten when the connection drops")
    }

    @Test func pushToTalkAPressIsForgottenWhenTheSessionBecomesHeld() {
        let rig = Rig(Settings(mode: .ptt))
        rig.online()
        rig.vm.talk(.me, down: true)
        rig.route.interrupt(.began)
        rig.route.interrupt(.ended)
        rig.vm.talk(.me, down: false)
        #expect(rig.sent().filter { typeOf($0) == "ptt" } == [wire(.ptt(who: .me, down: true))])
    }

    @Test func pushToTalkAPressAfterAnInterruptionWithNoEndResumesTheSessionThenCountsAsAPress() {
        let rig = Rig(Settings(mode: .ptt))
        rig.online()
        rig.route.interrupt(.began, permanent: true)
        #expect(!rig.mic.running)
        let mark = rig.log.entries.count
        rig.vm.talk(.me, down: true)
        rig.vm.talk(.me, down: false)
        #expect(rig.calls(since: mark) == ["route.acquire", "mic.start", "send resume", "send ptt", "send ptt"])
        #expect(Array(rig.sent().suffix(3)) == [wire(.resume), wire(.ptt(who: .me, down: true)), wire(.ptt(who: .me, down: false))])
        #expect(rig.mic.running)
    }

    @Test func pushToTalkAPressWhileTheMicrophoneCannotStartSendsNoPttALaterPressResumes() {
        let rig = Rig(Settings(mode: .ptt))
        rig.mic.available = false
        rig.online()
        rig.vm.talk(.guest, down: true)
        rig.vm.talk(.guest, down: false)
        #expect(rig.last.types.filter { $0 == "ptt" || $0 == "resume" } == [])
        #expect(!rig.mic.running)
        #expect(!rig.ui.canReplay, "still held")
        rig.mic.available = true
        let mark = rig.log.entries.count
        rig.vm.talk(.guest, down: true)
        #expect(rig.calls(since: mark) == ["route.acquire", "mic.start", "send resume", "send ptt"])
        #expect(rig.sent().last == wire(.ptt(who: .guest, down: true)))
    }

    @Test func pushToTalkAPressDuringAPassingInterruptionWhoseFocusIsRefusedIsIgnored() {
        let rig = Rig(Settings(mode: .ptt))
        rig.online()
        rig.route.interrupt(.began)
        rig.route.acquireAnswer = false
        let mark = rig.log.entries.count
        rig.vm.talk(.me, down: true)
        #expect(rig.calls(since: mark).filter { !$0.hasPrefix("send pause") } == ["route.acquire", "route.release"])
        #expect(rig.last.types.filter { $0 == "ptt" || $0 == "resume" } == [])
        #expect(!rig.mic.running)
        #expect(!rig.ui.canReplay, "still held")
    }

    // `reconcile` keeps a hidden screen held; this pins that a press cannot get past it.
    @Test func pushToTalkAPressDoesNotResumeAMicrophoneHoldWhileTheScreenIsHidden() {
        let rig = Rig(Settings(mode: .ptt))
        rig.mic.available = false
        rig.online()
        rig.vm.onHidden()
        rig.mic.available = true
        let mark = rig.log.entries.count
        rig.vm.talk(.me, down: true)
        #expect(rig.calls(since: mark) == [])
        #expect(!rig.mic.running)
    }

    @Test func pushToTalkAPressDoesNotResumeAMicrophoneHoldWhileTheConnectionIsAway() {
        let rig = Rig(Settings(mode: .ptt))
        rig.mic.available = false
        rig.online()
        rig.drop()
        rig.mic.available = true
        let mark = rig.log.entries.count
        rig.vm.talk(.me, down: true)
        #expect(rig.calls(since: mark) == [])
        #expect(!rig.mic.running)
    }

    // MARK: - Replay

    @Test func replayForGuestSendsSpeakR1WithTheLatestTranslationForTheGuestTheNextReplayIsR2() throws {
        let rig = Rig()
        rig.vm.onVisible()
        try rig.serveFixture("rent-dialogue")
        #expect(rig.ui.canReplayForGuest)
        rig.vm.replayForGuest()
        #expect(rig.sent().last == wire(.speak(id: "r1", text: "Bugün ikindiden sonra görebilir miyim?", lang: .tr)))
        rig.vm.replay(text: "Tabii, beşte olur mu?", lang: .tr)
        #expect(rig.sent().last == wire(.speak(id: "r2", text: "Tabii, beşte olur mu?", lang: .tr)))
    }

    @Test func canReplayForGuestIsFalseUntilAnUtteranceOfMeIsTranslated() {
        let rig = Rig()
        rig.online()
        #expect(!rig.ui.canReplayForGuest)
        rig.serve(final("u1", "Evet", who: "guest"), translated("u1", "نعم", lang: "ar"))
        #expect(!rig.ui.canReplayForGuest, "a translation for me is not one for the guest")
        rig.serve(final("u2", "مرحبا"), delta("u2", "Mer"))
        #expect(!rig.ui.canReplayForGuest, "still translating")
        rig.serve(translated("u2", "Merhaba"))
        #expect(rig.ui.canReplayForGuest)
    }

    @Test func replayIsDisabledWhilePausedWhileNotOnlineAndForATextOver2000Characters() {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        #expect(rig.ui.canReplay)
        rig.vm.toggleListening()
        #expect(!rig.ui.canReplay)
        #expect(!rig.ui.canReplayForGuest)
        rig.vm.replay(text: "Merhaba", lang: .tr)
        rig.vm.replayForGuest()
        rig.vm.toggleListening()
        rig.vm.replay(text: String(repeating: "a", count: 2001), lang: .tr)
        #expect(rig.last.types.filter { $0 == "speak" } == [])
        rig.vm.replay(text: String(repeating: "a", count: 2000), lang: .tr)
        #expect(rig.sent().last == wire(.speak(id: "r1", text: String(repeating: "a", count: 2000), lang: .tr)), "ids count only what is sent")
        rig.serve(final("u2", "طويل"), translated("u2", String(repeating: "b", count: 2001)))
        #expect(rig.ui.canReplay)
        #expect(!rig.ui.canReplayForGuest, "the latest translation is too long")
        rig.drop()
        #expect(!rig.ui.canReplay)
    }

    @Test func replayIdsRunOnForTheLifeOfTheControllerAcrossConversations() {
        let rig = Rig()
        rig.online()
        rig.vm.replay(text: "Merhaba", lang: .tr)
        rig.vm.setGuestLanguage(.en)
        rig.serve(ready)
        rig.vm.replay(text: "Hello", lang: .en)
        #expect(rig.sent().last == wire(.speak(id: "r2", text: "Hello", lang: .en)))
    }

    // MARK: - Fix

    @Test func fixSheetShowsTheHeardWordAndTheTwoOptionsOnceTheyArrive() {
        let rig = Rig()
        rig.online()
        rig.serve(finalFlagged)
        rig.vm.openFix(id: "u1", flag: 0)
        #expect(rig.ui.fix == FixUi(id: "u1", flag: 0, heard: "القصر", options: []))
        rig.serve(options("u1", 0, "العصر", "الظهر"))
        #expect(rig.ui.fix == FixUi(id: "u1", flag: 0, heard: "القصر", options: ["العصر", "الظهر"]))
        rig.vm.dismissFix()
        #expect(rig.ui.fix == nil)
    }

    @Test func chooseFixSendsFixAndClosesTheSheetKeepWordSendsKeep() {
        let rig = Rig()
        rig.online()
        rig.serve(finalFlagged, options("u1", 0, "العصر", "الظهر"))
        rig.vm.openFix(id: "u1", flag: 0)
        rig.vm.chooseFix(" العصر ")
        #expect(rig.sent().last == wire(.fix(id: "u1", flag: 0, replacement: "العصر")))
        #expect(rig.ui.fix == nil)
        rig.vm.openFix(id: "u1", flag: 0)
        rig.vm.keepWord()
        #expect(rig.sent().last == wire(.keep(id: "u1", flag: 0)))
        #expect(rig.ui.fix == nil)
    }

    // A58: a choice that cannot be sent is not lost; the sheet, and the word typed in it, stay.
    @Test func whileNotOnlineChooseFixAndKeepWordSendNothingAndTheSheetStaysOpen() throws {
        let rig = Rig()
        rig.online()
        rig.serve(finalFlagged, options("u1", 0, "العصر", "الظهر"))
        rig.serve(fatalError(code: "internal")) // offline, the line and its flag stay
        rig.vm.openFix(id: "u1", flag: 0)
        let open = try #require(rig.ui.fix)
        rig.vm.chooseFix("العصر")
        #expect(rig.ui.fix == open, "the sheet stays open")
        rig.vm.keepWord()
        #expect(rig.ui.fix == open, "the sheet stays open")
        #expect(rig.last.types.filter { $0 == "fix" || $0 == "keep" } == [])
    }

    @Test func fixLimitsBlankOrOver200CharactersIsNotSentOnlyLiveFlagsOpen() {
        let rig = Rig()
        rig.online()
        rig.serve(finalFlagged)
        rig.vm.openFix(id: "u1", flag: 1)
        #expect(rig.ui.fix == nil, "no such flag")
        rig.vm.openFix(id: "u9", flag: 0)
        #expect(rig.ui.fix == nil, "no such utterance")
        rig.vm.openFix(id: "u1", flag: 0)
        rig.vm.chooseFix("   ")
        rig.vm.chooseFix(String(repeating: "x", count: 201))
        #expect(rig.last.types.filter { $0 == "fix" } == [])
        #expect(rig.ui.fix != nil, "the sheet stays open for a text that cannot be sent")
        rig.vm.chooseFix(String(repeating: "x", count: 200))
        #expect(rig.sent().last == wire(.fix(id: "u1", flag: 0, replacement: String(repeating: "x", count: 200))))

        let other = Rig()
        other.online()
        other.serve(finalFlagged)
        other.vm.openFix(id: "u1", flag: 0)
        other.drop() // archived as 1/u1
        #expect(other.ui.fix == nil, "the sheet closes when its flag goes")
        other.vm.openFix(id: "1/u1", flag: 0)
        #expect(other.ui.fix == nil, "archived lines cannot be fixed")
    }

    // MARK: - Settings

    @Test func aChangeOfModeSpeakVoiceOrRateWhileOnlineIsSentAsOneConfigWithOnlyTheChangedFields() {
        let rig = Rig()
        rig.online()
        rig.store.update { $0.speak = false; $0.rate = 1.15 }
        let config = rig.sent().last ?? ""
        #expect(config == wire(.config(speak: false, rate: 1.15)))
        #expect(!config.contains("mode") && !config.contains("voice") && !config.contains("null"))
        rig.store.update { $0.layoutHandheld = true }
        #expect(rig.last.types.filter { $0 == "config" }.count == 1, "layout is not the engine's")
        #expect(rig.ui.handheld)

        rig.drop()
        rig.store.update { $0.voice = .womanClear }
        #expect(rig.transports[0].types.filter { $0 == "config" }.count == 1, "offline: nothing is sent")
        rig.retry()
        #expect(rig.sent().first == hello(speak: false, voice: .womanClear, rate: 1.15), "it rides in the next hello")
        rig.store.update { $0.rate = 0.85 } // after hello, before ready
        rig.serve(ready)
        #expect(rig.sent() == [hello(speak: false, voice: .womanClear, rate: 1.15), wire(.config(rate: 0.85))])
    }

    @Test func changingTheGuestLanguageUpdatesSettingsSavesAndClearsTheScreenAndTheNextHelloCarriesIt() throws {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.setGuestLanguage(.en)
        #expect(rig.store.current.guest == .en)
        let first = rig.transports[0]
        #expect(first.types.last == "bye")
        #expect(first.closed)
        #expect(!first.types.contains("config"), "no config: the new session says it in its hello")
        #expect(rig.transports.count == 2)
        #expect(rig.sent().first == hello(guest: .en))
        #expect(rig.ui.pair == arEn)
        #expect(rig.ui.owner == [])
        let saved = try rig.saved()
        #expect(saved.count == 1)
        #expect(saved.first?.guest == .tr)
        #expect(try rig.history.exchanges(id: try #require(saved.first).id) == [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
        rig.vm.setHandheld(true)
        #expect(rig.store.current.layoutHandheld)
        #expect(rig.transports.count == 2, "only a change of the guest language begins a conversation")
    }

    @Test func choosingTheGuestLanguageThatIsAlreadyInUseOrArabicChangesNothing() {
        let rig = Rig()
        rig.online()
        rig.vm.setGuestLanguage(.tr)
        rig.vm.setGuestLanguage(.ar)
        #expect(rig.transports.count == 1)
        #expect(rig.store.current.guest == .tr)
    }

    @Test func aGuestLanguageChangedInTheSettingsBeginsANewConversationToo() {
        let rig = Rig()
        rig.online()
        rig.store.update { $0.guest = .en }
        #expect(rig.transports.count == 2)
        #expect(rig.transports[0].types.last == "bye")
        #expect(rig.sent().first == hello(guest: .en))
        #expect(rig.ui.pair == arEn)
    }

    // MARK: - Conversations and saving

    @Test func continueSavedShowsTheSavedLinesFirstUsesTheSavedPairAndSavesIntoTheSameConversation() throws {
        let history = MemoryHistoryStore()
        let id = try history.save(
            id: nil, startedAt: date(1_000), pair: arEn,
            exchanges: [SavedExchange(who: .me, source: "مرحبا", target: "Hello"), SavedExchange(who: .guest, source: "Hi", target: "أهلا")]
        )
        let rig = Rig(history: history)
        rig.online()
        rig.vm.continueSaved(id: id)
        #expect(rig.ui.owner.map(\.id) == ["h/1", "h/2"])
        #expect(rig.ui.owner.map(\.text) == ["مرحبا", "أهلا"])
        #expect(rig.ui.guest.map(\.text) == ["Hello", "Hi"])
        #expect(rig.ui.pair == arEn)
        #expect(rig.store.current.guest == .en)
        #expect(rig.transports.count == 2)
        #expect(rig.sent().first == hello(guest: .en))
        rig.serve(ready, final("u1", "شكرا"), translated("u1", "Thanks", lang: "en"))
        #expect(rig.ui.owner.map(\.id) == ["h/1", "h/2", "u1"])
        let all = try rig.saved()
        #expect(all.count == 1, "saved into the same conversation")
        #expect(all.first?.id == id)
        #expect(all.first?.startedAt == date(1_000))
        #expect(try history.exchanges(id: id) == [
            SavedExchange(who: .me, source: "مرحبا", target: "Hello"),
            SavedExchange(who: .guest, source: "Hi", target: "أهلا"),
            SavedExchange(who: .me, source: "شكرا", target: "Thanks"),
        ])
    }

    @Test func aConversationContinuedWhileTheScreenWasHiddenIsShownEvenAfter30Minutes() throws {
        let history = MemoryHistoryStore()
        let id = try history.save(id: nil, startedAt: date(1_000), pair: arTr, exchanges: [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
        let rig = Rig(history: history)
        rig.online()
        rig.vm.onHidden()
        rig.clock += 31 * 60
        rig.vm.continueSaved(id: id) // from the history screen, over the hidden conversation screen
        rig.vm.onVisible()
        #expect(rig.ui.owner.map(\.id) == ["h/1"])
        #expect(rig.transports.count == 2)
        #expect(rig.mic.running)
    }

    @Test func aConversationContinuedWhileHiddenAndLeftUnseenFor30MinutesIsClearedAtTheNextShowing() throws {
        let history = MemoryHistoryStore()
        let id = try history.save(id: nil, startedAt: date(1_000), pair: arTr, exchanges: [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
        let rig = Rig(history: history)
        rig.online()
        rig.vm.onHidden()
        rig.vm.continueSaved(id: id)
        rig.clock += 30 * 60 - 0.001
        rig.vm.onVisible()
        #expect(rig.ui.owner.map(\.id) == ["h/1"], "the hidden time started again at continueSaved")
        rig.vm.onHidden()
        rig.vm.continueSaved(id: id)
        rig.clock += 30 * 60
        rig.vm.onVisible()
        #expect(rig.ui.owner == [], "unseen for 30 minutes since it began")
    }

    @Test func aConversationContinuedWhileVisibleFollowsThe30MinuteRuleFromWhenTheScreenIsHidden() throws {
        let history = MemoryHistoryStore()
        let id = try history.save(id: nil, startedAt: date(1_000), pair: arTr, exchanges: [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
        let rig = Rig(history: history)
        rig.online()
        rig.vm.continueSaved(id: id)
        rig.clock += 60 * 60
        rig.vm.onHidden()
        rig.clock += 30 * 60 - 0.001
        rig.vm.onVisible()
        #expect(rig.ui.owner.map(\.id) == ["h/1"], "no hidden time while visible")
        rig.vm.onHidden()
        rig.clock += 30 * 60
        rig.vm.onVisible()
        #expect(rig.ui.owner == [])
    }

    @Test func continueSavedOfAConversationThatIsNotThereChangesNothing() {
        let rig = Rig()
        rig.online()
        rig.vm.continueSaved(id: 42)
        #expect(rig.transports.count == 1)
        #expect(rig.ui.pair == arTr)
    }

    @Test func aConversationWithNoTranslatedUtteranceIsNotSavedAndNothingIsSavedWhenTheSettingIsOff() throws {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"), delta("u1", "Mer"))
        rig.vm.onHidden()
        #expect(try rig.saved() == [])

        let off = Rig(Settings(saveHistory: false))
        off.online()
        off.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        off.vm.onHidden()
        #expect(try off.saved() == [])
    }

    @Test func theConversationIsSavedWhenTheScreenIsHiddenAndAfterEachTranslatedUtterance() throws {
        let history = CountingHistoryStore()
        let rig = Rig(history: history)
        rig.clock = date(5_000)
        rig.online()
        rig.serve(final("u1", "مرحبا"))
        rig.clock = date(9_000)
        rig.serve(translated("u1", "Merhaba"))
        let first = try #require(try rig.saved().first)
        #expect(try rig.saved().count == 1)
        #expect(first.startedAt == date(5_000), "when the first line appeared")
        #expect(first.count == 1)
        rig.serve(final("u2", "Evet", who: "guest"), translated("u2", "نعم", lang: "ar"))
        let second = try rig.saved()
        #expect(second.map(\.id) == [first.id])
        #expect(second.first?.count == 2)
        #expect(history.saves.count == 2)
        rig.vm.onHidden()
        #expect(history.saves.count == 3, "hidden: saved again")
        #expect(history.saves.last?.id == first.id, "into the same id")
        #expect(history.saves.last?.count == 2)
        #expect(try rig.saved().map(\.id) == [first.id])
    }

    // A34, ruling I33: whatever path saves, a conversation deleted from the history is not written back. Each case
    // runs with saving on throughout, and with saving switched off at the deletion and on again before what follows.
    @Test(arguments: [false, true])
    func aDeletedConversationIsNotWrittenBackWhenAnotherIsContinued(savingSwitchedOffAndOn: Bool) throws {
        let history = CountingHistoryStore()
        let other = try history.inner.save(id: nil, startedAt: date(1_000), pair: arEn, exchanges: [SavedExchange(who: .me, source: "مرحبا", target: "Hello")])
        let rig = Rig(history: history)
        rig.online()
        rig.serve(final("u1", "شكرا"), translated("u1", "Teşekkürler"))
        let id = try #require(try rig.saved().first { $0.id != other }).id
        rig.vm.onHidden()
        if savingSwitchedOffAndOn { rig.store.update { $0.saveHistory = false } }
        try history.delete(id: id) // swiped away in History
        if savingSwitchedOffAndOn { rig.store.update { $0.saveHistory = true } }
        let mark = history.saves.count
        rig.vm.continueSaved(id: other)
        #expect(!history.saves.dropFirst(mark).contains { $0.id == id }, "no save of the deleted conversation is even asked for")
        #expect(try history.conversation(id: id) == nil, "not written back")
        #expect(try rig.saved().map(\.id) == [other])
        rig.vm.onVisible()
        #expect(rig.ui.owner.map(\.id) == ["h/1"])
    }

    @Test(arguments: [false, true])
    func aDeletedConversationIsNotWrittenBackByAChangeOfGuestLanguage(savingSwitchedOffAndOn: Bool) throws {
        let history = CountingHistoryStore()
        let rig = Rig(history: history)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        if savingSwitchedOffAndOn { rig.store.update { $0.saveHistory = false } }
        try rig.history.deleteAll() // in Settings
        if savingSwitchedOffAndOn { rig.store.update { $0.saveHistory = true } }
        let mark = history.saves.count
        rig.store.update { $0.guest = .en } // in Settings too
        #expect(history.saves.count == mark, "no save is even asked for")
        #expect(try rig.saved() == [], "the store stays empty")
        #expect(rig.ui.pair == arEn)
    }

    @Test(arguments: [false, true])
    func aDeletedConversationIsNotWrittenBackByATranslationThatArrivesWhileHidden(savingSwitchedOffAndOn: Bool) throws {
        let history = CountingHistoryStore()
        let rig = Rig(history: history)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"), final("u2", "شكرا"), delta("u2", "Teş"))
        rig.vm.onHidden() // the connection is kept: u2's translation is still under way
        let id = try #require(try rig.saved().first).id
        if savingSwitchedOffAndOn { rig.store.update { $0.saveHistory = false } }
        try rig.history.delete(id: id)
        if savingSwitchedOffAndOn { rig.store.update { $0.saveHistory = true } }
        let mark = history.saves.count
        rig.serve(translated("u2", "Teşekkürler"))
        #expect(try rig.saved() == [], "not written back")
        rig.vm.onVisible()
        #expect(try rig.saved() == [])
        #expect(!history.saves.dropFirst(mark).contains { $0.id == id }, "no save of the deleted conversation is even asked for")
        #expect(rig.ui.owner == [], "cleared at the next showing")
        rig.serve(ready, final("u1", "أهلا"), translated("u1", "Selam"))
        let next = try #require(try rig.saved().first)
        #expect(next.id != id)
        #expect(try rig.history.exchanges(id: next.id) == [SavedExchange(who: .me, source: "أهلا", target: "Selam")])
    }

    @Test func archivedLinesAreSavedButOneWhoseTranslationWasCutOffIsNot() throws {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"), final("u2", "شكرا"), delta("u2", "Teş"))
        rig.drop() // archived as 1/u1 and 1/u2; 1/u2's translation was cut off
        #expect(rig.ui.owner.map(\.id) == ["1/u1", "1/u2"])
        rig.vm.onHidden()
        let saved = try #require(try rig.saved().first)
        #expect(try rig.history.exchanges(id: saved.id) == [SavedExchange(who: .me, source: "مرحبا", target: "Merhaba")])
    }

    @Test func theScreenShownAgain30MinutesOrMoreAfterItWasHiddenBeginsANewConversation() throws {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        rig.clock += 30 * 60 - 0.001
        rig.vm.onVisible()
        #expect(rig.transports.count == 1)
        #expect(rig.ui.owner.map(\.id) == ["u1"])
        rig.vm.onHidden()
        rig.clock += 30 * 60
        rig.vm.onVisible()
        #expect(rig.transports.count == 2)
        #expect(rig.transports[0].types.last == "bye")
        #expect(rig.ui.owner == [])
        #expect(try rig.saved().count == 1)
        #expect(rig.mic.running)
    }

    // A34: a conversation deleted from the history while the screen was hidden does not come back.
    @Test func aConversationDeletedWhileTheScreenWasHiddenIsClearedAndNotSavedAgain() throws {
        let rig = Rig()
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        let id = try #require(try rig.saved().first).id
        try rig.history.delete(id: id)
        rig.vm.onVisible()
        #expect(rig.transports.count == 2)
        #expect(rig.transports[0].types.last == "bye")
        #expect(rig.ui.owner == [])
        #expect(try rig.saved() == [], "not saved again")
        #expect(rig.mic.running)
        rig.serve(ready, final("u1", "شكرا"), translated("u1", "Teşekkürler"))
        let next = try #require(try rig.saved().first)
        #expect(try rig.history.exchanges(id: next.id) == [SavedExchange(who: .me, source: "شكرا", target: "Teşekkürler")])
    }

    @Test func aSaveThatFailsLeavesTheConversationAsItWas() {
        let history = FailingHistoryStore()
        let rig = Rig(history: history)
        rig.online()
        rig.serve(final("u1", "مرحبا"), translated("u1", "Merhaba"))
        rig.vm.onHidden()
        #expect(history.attempts == 2)
        #expect(rig.act { rig.vm.onVisible() } == ["route.acquire", "mic.start", "send resume"])
        #expect(rig.ui.owner.map(\.id) == ["u1"])
    }

    // MARK: - The slot, shutting down, reporting

    @Test func onVisibleTakesTheSlotFromTheSessionThatHeldIt() {
        let rig = Rig()
        let otherLog = CallLog()
        var others: [LoggedTransport] = []
        let other = SessionClient(
            newTransport: {
                let t = LoggedTransport(log: otherLog)
                others.append(t)
                return t
            },
            hello: { .hello(mine: .ar, guest: .tr, mode: .ptt, speak: true, voice: .manCalm, rate: 1.0) },
            pair: { arTr }, scheduler: rig.scheduler
        )
        other.start()
        others.last?.emit(.text(ready))
        rig.slot.take(other)
        rig.vm.onVisible()
        #expect(others.last?.types.last == "bye")
        #expect(others.last?.closed == true)
        #expect(others.count == 1)
    }

    @Test func shutDownEndsTheSessionAndLetsGoOfTheMicrophoneAndRoute() {
        let rig = Rig()
        rig.online()
        #expect(rig.act { rig.vm.shutDown() } == ["send bye", "mic.stop", "player.stopAll", "route.release"])
        #expect(rig.last.closed)
    }

    @Test func afterShutDownNothingReachesTheControllerAnyMore() {
        let rig = Rig()
        rig.online()
        rig.vm.shutDown()
        let reports = rig.reported.count
        #expect(rig.act {
            rig.vm.onVisible()
            rig.vm.toggleListening()
            rig.store.update { $0.mode = .ptt }
            rig.route.onInterruption?(.ended)
            rig.player.report(.started("u1"))
        } == [])
        #expect(rig.transports.count == 1)
        #expect(rig.reported.count == reports)
    }

    @Test func aCountOfUndecodableMessagesIsReportedWhenItGrows() {
        let rig = Rig()
        rig.online()
        rig.serve(#"{"type":"state","phase":"nonsense"}"#, state("hearing", "me"))
        #expect(rig.undecoded == [1])
    }

    @Test func onChangeReportsTheUiOnceForEachChangeAndNotWhenNothingChanged() {
        let rig = Rig()
        #expect(rig.ui.pair == arTr)
        #expect(rig.ui.owner == [])
        rig.online()
        let count = rig.reported.count
        rig.serve(state("hearing", "me"))
        #expect(rig.reported.count == count + 1)
        #expect(rig.reported.last == rig.ui)
        #expect(rig.ui.seam == .me)
        rig.vm.dismissFix()
        rig.serve(state("hearing", "me"))
        #expect(rig.reported.count == count + 1, "nothing changed")
        rig.serve(final("u1", "مرحبا"))
        #expect(rig.reported.count == count + 2)
        #expect(rig.reported.last?.owner.map(\.text) == ["مرحبا"])
    }
}

/// The seam's states in the order the component snapshots walk them.
struct SeamStateTests {
    @Test func allCasesAreTheFiveStatesInOrder() {
        #expect(SeamState.allCases == [.idle, .me, .guest, .paused, .off])
    }
}
