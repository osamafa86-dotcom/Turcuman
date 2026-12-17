// The saved-conversation screen's logic for playing a saved line (spec section 5, "History"; A4, A32, A35).
import Foundation

/// Whether a line of a saved conversation offers its replay button.
public enum ReplayOffer: Sendable {
    /// The line has no translation: no button is drawn.
    case hidden
    case enabled
    /// The translation is longer than the 2000 characters `speak` takes: the button is drawn disabled.
    case disabled
}

/// One saved line as the screen draws it.
public struct SavedLineUi: Equatable, Sendable {
    public let who: Who
    /// The stored texts: what was heard and its translation.
    public let source: String
    public let target: String
    public let replay: ReplayOffer

    public init(who: Who, source: String, target: String, replay: ReplayOffer) {
        self.who = who
        self.source = source
        self.target = target
        self.replay = replay
    }

    /// The Arabic text, drawn upper and larger whoever spoke: the source of `me`, the translation of the guest.
    public var arabic: String { who == .me ? source : target }
    /// The other language's text, drawn under it.
    public var other: String { who == .me ? target : source }
}

/// What the saved-conversation screen draws of its lines and their replay.
public struct ReplayUi: Equatable, Sendable {
    /// The saved pair: `other` of a line is in `pair.guest`.
    public var pair: LanguagePair
    public var lines: [SavedLineUi]
    /// The index in `lines` of the line whose replay the speaker is playing.
    public var playing: Int?
    /// The index in `lines` of the line that was asked for and is not playing yet: set at the tap, cleared when its
    /// playback starts, when another line replaces it, when the waiting replay is dropped and when the session closes.
    public var waiting: Int?
    /// The status caption at the bottom of the screen (in Arabic, through `Strings` with `kind.key`): `offline`,
    /// `ended` or `limit`; nil for none.
    public var caption: CaptionKind?

    public init(pair: LanguagePair, lines: [SavedLineUi], playing: Int?, waiting: Int?, caption: CaptionKind?) {
        self.pair = pair
        self.lines = lines
        self.playing = playing
        self.waiting = waiting
        self.caption = caption
    }
}

/// The saved-conversation screen's logic for playing a saved line. There is one live session per install and no
/// microphone on this screen.
///
/// - A tap on a line's replay, when the screen has no open session, takes the session slot (the conversation's
///   session says `bye`), empties the player, takes the player's and the route's listeners, acquires the audio route
///   and starts a client whose `hello` has the saved pair, push-to-talk, `speak` on and the voice and rate of the
///   settings. With a session open, it acquires the route afresh. If the system refuses the route, the tap does
///   nothing more (a session it was opening is given up before it connects).
/// - The replay is sent as `speak` (`r1`, `r2`, …, the stored translation and its language) once the session is
///   online. One replay waits at a time; a newer tap replaces it. A tap while a replay plays or is on its way stops
///   it in the player first, and audio for it that arrives later is dropped: the newer replay replaces it.
/// - Several lines can be asked at once (`replay(lines:)`): the enabled ones are played in the given order, a hidden or
///   disabled one is skipped. The first is asked as a single replay is; each next one is sent as a new `speak` when the
///   player reports `ended` for the replay sent before it, and only for that one (an `ended` caused by a newer tap's
///   `stop` comes when `current` is already nil and advances nothing). A newer `replay(lines:)` or `replay(line:)`
///   replaces what is left of the list. The list is emptied before the player is stopped when the session closes
///   (every path) and when an interruption begins, so that stopping the player never sends the next line. After a
///   drop, a line sent and not started waits again (above) and the rest of the list stays behind it.
/// - The session's audio goes to the player; the player's events for the replays it sent are reported as
///   `playback`.
/// - With nothing playing, the client is stopped (`bye`) 60 s after the last playback ended, after it came online
///   or after the last replay was sent; the next tap opens a new session.
/// - A replay is sent only on a session whose `hello` was sent at most 30 s before (ruling I60). When the open
///   session is older, the session is ended as for good (`bye`, the player emptied, its route acquisition released
///   once) and a fresh one is opened for the replay, as a tap with no session open does (if the system then refuses
///   the route, no session is open and the replay is dropped). The age counts from the latest `hello`: a session
///   that reconnected by itself sent a fresh one, which the engine's idle rule counts from too. Known limit: a single
///   replay longer than about 90 s of speech can still be cut by that rule.
/// - When the connection drops, a replay sent and not yet playing waits again and is sent under a new id once online.
/// - A connection that ends for good closes the session; a replay that was waiting is dropped and the screen shows
///   `status.ended` or `status.limit` until the next tap. While a replay waits and the connection is down, it shows
///   `status.offline`.
///
/// - When another client takes the slot (the conversation is shown again, or another saved conversation plays), the
///   session closes at that moment, inside that `take`: the waiting replay is dropped, the player is emptied and the
///   route acquisition released, so the taker finds the audio free (ruling I37).
///
/// A session is open only once the route was acquired for it; nothing touches the player or the route when no session
/// is open. Synchronous and on the main actor; it reports through `onChange`,
/// called with the new `ui` once a call or event has been handled in full and only when `ui` changed. Call
/// `shutDown()` when the screen is left.
@MainActor public final class ReplayController {
    /// What the screen draws; current once a call or event has been handled.
    public private(set) var ui: ReplayUi
    /// After every change of `ui`.
    public var onChange: (@MainActor (ReplayUi) -> Void)?

    private let pair: LanguagePair
    private let exchanges: [SavedExchange]
    private let newSession: SessionFactory
    private let slot: SessionSlot
    private let player: any Player
    private let route: any AudioRoute
    private let settings: any SettingsSource
    private let scheduler: any Scheduler

    /// The open session, if any.
    private var client: SessionClient?
    private var wasOnline = false
    /// The line whose replay waits for the session to be online.
    private var waiting: Int?
    /// The id of the replay sent last: the only one whose audio reaches the player.
    private var current: String?
    /// The line of each replay id sent.
    private var lineOf: [String: Int] = [:]
    private var playing: Int?
    /// Set when the connection ended for good while a replay waited; cleared by the next tap.
    private var ended: EndReason?
    private var idle: (any ScheduledWork)?
    private var replays = 0
    /// The line asked for and not playing yet (`ReplayUi.waiting`).
    private var asked: Int?
    /// The lines still to be sent after the one asked for, in order.
    private var queue: [Int] = []
    /// When the open session's latest `hello` was sent, by `scheduler`; nil before its first.
    private var helloAt: Duration?
    private var depth = 0

    private static let idleTime: Duration = .seconds(60)
    /// The oldest a session's `hello` may be when a replay is sent on it. The engine closes a session (4408) 120 s by
    /// default after its `hello` unless microphone audio arrives, and a replay session sends none; a replay sent
    /// within 30 s of `hello` has at least 90 s to be spoken.
    private static let replaySessionAge: Duration = .seconds(30)

    /// `pair` and `exchanges` are the saved conversation's, as the store gives them.
    public init(
        pair: LanguagePair, exchanges: [SavedExchange], newSession: @escaping SessionFactory, slot: SessionSlot,
        player: any Player, route: any AudioRoute, settings: any SettingsSource, scheduler: any Scheduler
    ) {
        self.pair = pair
        self.exchanges = exchanges
        self.newSession = newSession
        self.slot = slot
        self.player = player
        self.route = route
        self.settings = settings
        self.scheduler = scheduler
        ui = ReplayUi(
            pair: pair,
            lines: exchanges.map { SavedLineUi(who: $0.who, source: $0.source, target: $0.target, replay: Self.offer($0)) },
            playing: nil, waiting: nil, caption: nil
        )
    }

    /// Plays the translation of line `line` (an index into the saved exchanges) again, when its button is enabled.
    public func replay(line: Int) {
        replay(lines: [line])
    }

    /// Plays the translations of the lines `lines` (indexes into the saved exchanges) one after the other, in the
    /// given order; a line whose button is not enabled is skipped. Replaces what a former call left to play.
    public func replay(lines: [Int]) {
        handling {
            let playable = lines.filter { exchanges.indices.contains($0) && Self.offer(exchanges[$0]) == .enabled }
            guard let line = playable.first else { return }
            if client == nil {
                guard open() else { return }
            } else {
                guard route.acquire() else { return }
            }
            ended = nil
            queue = [] // what is left of an earlier list is replaced
            if let old = current {
                current = nil
                player.handle(.stop(id: old))
            }
            queue = Array(playable.dropFirst())
            waiting = line
            asked = line
            sendWaiting()
        }
    }

    /// The screen is left: the session closes (`bye`, slot released, player silenced, route released); calling it
    /// again does nothing. Nothing of the closed session reaches the controller afterwards. A replay asked afterwards
    /// opens a session again, as after the 60-second stop (ruling I50: a disappear that was not a real exit must not
    /// silence the screen's replay buttons).
    public func shutDown() {
        handling {
            ended = nil
            close()
        }
    }

    // MARK: - Session

    /// Opens a session: takes the slot, empties the player, takes the player's and the route's listeners, acquires
    /// the route and starts the client. False, with nothing open, when the route cannot be had.
    private func open() -> Bool {
        let pair = pair
        let settings = settings
        let c = newSession({ [weak self] in
            self?.helloSent()
            return Self.hello(pair, settings.current)
        }, { pair }, [])
        client = c
        wasOnline = false
        c.onState = { [weak self, weak c] _ in
            guard let self, let c else { return }
            handling { onState(c) }
        }
        c.onEnded = { [weak self, weak c] _ in
            guard let self, let c else { return }
            handling { onEnded(c) }
        }
        c.onAudio = { [weak self, weak c] event in
            guard let self, let c else { return }
            handling { onAudio(c, event) }
        }
        slot.take(c) { [weak self, weak c] in
            guard let self, let c else { return }
            handling { onLost(c) }
        }
        player.stopAll() // what is still queued is the conversation's
        player.onEvent = { [weak self] event in
            guard let self else { return }
            handling { onPlayback(event) }
        }
        route.onInterruption = { [weak self] event in
            guard let self else { return }
            handling { onInterruption(event) }
        }
        guard route.acquire() else {
            client = nil
            slot.release(c)
            return false
        }
        c.start()
        return true
    }

    /// Stops the client, releases the slot, empties the player and releases the route it acquired; the screen has no
    /// session after it. Nothing when no session is open.
    private func close() {
        guard let c = client else { return }
        client = nil // what it reports from here on is ignored
        queue = [] // before the player is stopped: its `ended` must not send the next line
        cancelIdle()
        c.stop()
        slot.release(c)
        player.stopAll()
        current = nil
        playing = nil
        waiting = nil
        asked = nil
        wasOnline = false
        helloAt = nil
        lineOf = [:] // the player's late reports of this session's replays are not this screen's any more
        route.release() // an open session has acquired the route
    }

    private func sendWaiting() {
        guard let line = waiting, let c = client, c.state.connection == .online else { return }
        if let helloAt, scheduler.now - helloAt > Self.replaySessionAge {
            // Too old to carry a replay (ruling I60): end it and send the line on a fresh session once it is online.
            let rest = queue
            close()
            guard open() else { return }
            queue = rest
            waiting = line
            asked = line
            return
        }
        let id = "r\(replays + 1)"
        let e = exchanges[line]
        guard c.send(.speak(id: id, text: e.target, lang: e.who == .me ? pair.guest : pair.mine)) else { return }
        replays += 1
        waiting = nil
        current = id
        lineOf[id] = line
        armIdle()
    }

    /// The open session's client is sending its `hello` (at every connection it makes); only the open session's
    /// client connects, as a closed one is stopped.
    private func helloSent() {
        helloAt = scheduler.now
    }

    private static func hello(_ pair: LanguagePair, _ s: Settings) -> ClientMsg {
        .hello(mine: pair.mine, guest: pair.guest, mode: .ptt, speak: true, voice: s.voice, rate: s.rate)
    }

    // MARK: - Events

    private func onState(_ c: SessionClient) {
        guard client === c else { return }
        let online = c.state.connection == .online
        let was = wasOnline
        wasOnline = online // before `sendWaiting`, which may replace the session
        if online && !was {
            armIdle()
            sendWaiting()
        } else if !online && was {
            cancelIdle()
            requeueLost()
        }
    }

    /// Another client took the slot and stopped `c`: close now, before the taker acquires the route.
    private func onLost(_ c: SessionClient) {
        guard client === c else { return }
        ended = nil
        close()
    }

    /// The connection dropped: a replay that was sent and has not started playing waits again, to be sent under a
    /// new id once online (ruling I39). Its old id is forgotten, so audio and `playback` events that still come for it
    /// are ignored. A replay that had started is not sent again.
    private func requeueLost() {
        guard let id = current, let line = asked, waiting == nil else { return }
        current = nil
        lineOf[id] = nil
        waiting = line
    }

    private func onEnded(_ c: SessionClient) {
        guard client === c, let reason = c.ended else { return }
        if waiting != nil {
            waiting = nil
            ended = reason
        }
        close()
    }

    /// Only the audio of the replay sent last reaches the player; a `stop` always does.
    private func onAudio(_ c: SessionClient, _ event: AudioEvent) {
        guard client === c else { return }
        switch event {
        case let .start(id, _), let .chunk(id, _), let .end(id):
            guard id == current else { return }
        case .stop:
            break
        }
        player.handle(event)
    }

    private func onPlayback(_ event: PlaybackEvent) {
        switch event {
        case let .started(id):
            guard lineOf[id] != nil else { return } // not a replay of this screen
            if id == current {
                playing = lineOf[id]
                asked = nil
                cancelIdle()
            }
            client?.send(.playback(id: id, state: .started))
        case let .ended(id):
            guard lineOf[id] != nil else { return }
            // `current` is nil while a tap stops the replay it replaces.
            if id == current || current == nil { playing = nil }
            client?.send(.playback(id: id, state: .ended))
            if id == current, !queue.isEmpty {
                waiting = queue.removeFirst()
                asked = waiting
                sendWaiting()
            }
            if playing == nil { armIdle() }
        }
    }

    private func onInterruption(_ event: AudioInterruption) {
        guard event == .began else { return }
        queue = [] // the sequence ends: the `ended` of the stop below sends nothing
        player.stopAll()
    }

    // MARK: - Idle

    /// (Re)starts the wait after which an online session with nothing playing is stopped.
    private func armIdle() {
        cancelIdle()
        guard let c = client, c.state.connection == .online else { return }
        idle = scheduler.after(Self.idleTime) { [weak self] in
            guard let self else { return }
            handling {
                idle = nil
                close()
            }
        }
    }

    private func cancelIdle() {
        idle?.cancel()
        idle = nil
    }

    // MARK: - What the screen shows

    private static func offer(_ e: SavedExchange) -> ReplayOffer {
        if e.target.isEmpty { return .hidden }
        return e.target.utf16.count <= TextLimits.replay ? .enabled : .disabled
    }

    /// Runs `body`, then, unless this is a call made from inside another, rebuilds `ui` and reports it if it changed.
    private func handling(_ body: () -> Void) {
        depth += 1
        body()
        depth -= 1
        guard depth == 0 else { return }
        var next = ui
        next.playing = playing
        next.waiting = asked
        next.caption = caption()
        guard next != ui else { return }
        ui = next
        onChange?(next)
    }

    private func caption() -> CaptionKind? {
        if let ended { return ended == .limit ? .limit : .ended }
        guard waiting != nil, let c = client else { return nil }
        switch c.state.connection {
        case .reconnecting, .offline: return .offline
        case .connecting, .online: return nil
        }
    }
}
