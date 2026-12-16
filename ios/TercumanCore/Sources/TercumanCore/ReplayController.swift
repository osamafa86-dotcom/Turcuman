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
    /// The status caption at the bottom of the screen (in Arabic, through `Strings` with `kind.key`): `offline`,
    /// `ended` or `limit`; nil for none.
    public var caption: CaptionKind?

    public init(pair: LanguagePair, lines: [SavedLineUi], playing: Int?, caption: CaptionKind?) {
        self.pair = pair
        self.lines = lines
        self.playing = playing
        self.caption = caption
    }
}

/// The saved-conversation screen's logic for playing a saved line. There is one live session per install and no
/// microphone on this screen.
///
/// - A tap on a line's replay acquires the audio route (if the system refuses, nothing happens) and, when the screen
///   has no open session, takes the session slot (the conversation's session says `bye`) and starts a client whose
///   `hello` has the saved pair, push-to-talk, `speak` on and the voice and rate of the settings.
/// - The replay is sent as `speak` (`r1`, `r2`, …, the stored translation and its language) once the session is
///   online. One replay waits at a time; a newer tap replaces it. A tap while a replay plays or is on its way stops
///   it in the player first, and audio for it that arrives later is dropped: the newer replay replaces it.
/// - The session's audio goes to the player; the player's events are reported as `playback`.
/// - With nothing playing, the client is stopped (`bye`) 60 s after the last playback ended, after it came online
///   or after the last replay was sent; the next tap opens a new session.
/// - A connection that ends for good closes the session; a replay that was waiting is dropped and the screen shows
///   `status.ended` or `status.limit` until the next tap. While a replay waits and the connection is down, it shows
///   `status.offline`.
///
/// While its session is open it holds the player's `onEvent` and the route's `onInterruption`, and gives back the
/// ones it found there when the session closes. Synchronous and on the main actor; it reports through `onChange`,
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
    /// What the player and the route reported to before the session took them.
    private var previousOnEvent: (@MainActor (PlaybackEvent) -> Void)?
    private var previousOnInterruption: (@MainActor (AudioInterruption) -> Void)?
    /// After `shutDown()` nothing reaches the controller.
    private var closed = false
    private var depth = 0

    private static let maxReplayChars = 2000
    private static let idleTime: Duration = .seconds(60)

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
            playing: nil, caption: nil
        )
    }

    /// Plays the translation of line `line` (an index into the saved exchanges) again, when its button is enabled.
    public func replay(line: Int) {
        handling {
            guard exchanges.indices.contains(line), Self.offer(exchanges[line]) == .enabled else { return }
            guard route.acquire() else { return }
            ended = nil
            if let old = current {
                current = nil
                player.handle(.stop(id: old))
            }
            waiting = line
            if client == nil { open() }
            sendWaiting()
        }
    }

    /// The screen is left: the session closes (`bye`, slot released, player silenced, route released). Nothing
    /// reaches the controller afterwards; calling it again does nothing.
    public func shutDown() {
        handling {
            waiting = nil
            ended = nil
            close()
        }
        closed = true
    }

    // MARK: - Session

    private func open() {
        previousOnEvent = player.onEvent
        previousOnInterruption = route.onInterruption
        player.onEvent = { [weak self] event in
            guard let self else { return }
            handling { onPlayback(event) }
        }
        route.onInterruption = { [weak self] event in
            guard let self else { return }
            handling { onInterruption(event) }
        }
        let pair = pair
        let settings = settings
        let c = newSession({ Self.hello(pair, settings.current) }, { pair }, [])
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
        slot.take(c)
        c.start()
    }

    /// Stops the client, releases the slot, silences the player, releases the route and gives the player and the
    /// route their handlers back. Nothing when no session is open.
    private func close() {
        guard let c = client else { return }
        client = nil // what it reports from here on is ignored
        cancelIdle()
        c.stop()
        slot.release(c)
        player.stopAll()
        current = nil
        playing = nil
        wasOnline = false
        route.release()
        player.onEvent = previousOnEvent
        route.onInterruption = previousOnInterruption
        previousOnEvent = nil
        previousOnInterruption = nil
    }

    private func sendWaiting() {
        guard let line = waiting, let c = client, c.state.connection == .online else { return }
        let id = "r\(replays + 1)"
        let e = exchanges[line]
        guard c.send(.speak(id: id, text: e.target, lang: e.who == .me ? pair.guest : pair.mine)) else { return }
        replays += 1
        waiting = nil
        current = id
        lineOf[id] = line
        armIdle()
    }

    private static func hello(_ pair: LanguagePair, _ s: Settings) -> ClientMsg {
        .hello(mine: pair.mine, guest: pair.guest, mode: .ptt, speak: true, voice: s.voice, rate: s.rate)
    }

    // MARK: - Events

    private func onState(_ c: SessionClient) {
        guard client === c else { return }
        let online = c.state.connection == .online
        defer { wasOnline = online }
        if online && !wasOnline {
            armIdle()
            sendWaiting()
        } else if !online && wasOnline {
            cancelIdle()
        }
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
            if id == current {
                playing = lineOf[id]
                cancelIdle()
            }
            client?.send(.playback(id: id, state: .started))
        case let .ended(id):
            // `current` is nil while a tap stops the replay it replaces.
            if id == current || current == nil { playing = nil }
            client?.send(.playback(id: id, state: .ended))
            if playing == nil { armIdle() }
        }
    }

    private func onInterruption(_ event: AudioInterruption) {
        guard event == .began else { return }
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
        return e.target.utf16.count <= maxReplayChars ? .enabled : .disabled
    }

    /// Runs `body`, then, unless this is a call made from inside another or the controller is shut down, rebuilds
    /// `ui` and reports it if it changed.
    private func handling(_ body: () -> Void) {
        guard !closed else { return }
        depth += 1
        body()
        depth -= 1
        guard depth == 0, !closed else { return }
        var next = ui
        next.playing = playing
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
