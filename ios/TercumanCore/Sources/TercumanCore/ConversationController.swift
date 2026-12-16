// The conversation screen's logic (spec section 5, "Controls", "Status caption", "Connection", "Recording", "History").
import Foundation

/// The seam between the halves: idle; me and guest while that person is heard, translated or voiced; paused; off
/// (push-to-talk, or not online).
public enum SeamState: CaseIterable, Sendable { case idle, me, guest, paused, off }

public struct FixUi: Equatable, Sendable {
    public let id: String
    public let flag: Int
    public let heard: String
    public let options: [String]

    public init(id: String, flag: Int, heard: String, options: [String]) {
        self.id = id
        self.flag = flag
        self.heard = heard
        self.options = options
    }
}

public struct ConversationUi: Equatable, Sendable {
    public var owner: [Line]
    public var guest: [Line]
    public var ownerCaption: Caption?
    public var guestCaption: Caption?
    public var seam: SeamState
    public var speaker: Who?
    public var pair: LanguagePair
    public var mode: ListenMode
    public var handheld: Bool
    public var canReplayForGuest: Bool
    public var fix: FixUi?
    public var ended: EndReason?
    public var canReplay: Bool

    public init(
        owner: [Line], guest: [Line], ownerCaption: Caption?, guestCaption: Caption?, seam: SeamState, speaker: Who?,
        pair: LanguagePair, mode: ListenMode, handheld: Bool, canReplayForGuest: Bool, fix: FixUi?, ended: EndReason?,
        canReplay: Bool
    ) {
        self.owner = owner
        self.guest = guest
        self.ownerCaption = ownerCaption
        self.guestCaption = guestCaption
        self.seam = seam
        self.speaker = speaker
        self.pair = pair
        self.mode = mode
        self.handheld = handheld
        self.canReplayForGuest = canReplayForGuest
        self.fix = fix
        self.ended = ended
        self.canReplay = canReplay
    }
}

public typealias SessionFactory = @MainActor (
    _ hello: @escaping @MainActor () -> ClientMsg,
    _ pair: @escaping @MainActor () -> LanguagePair,
    _ initial: [Utterance]
) -> SessionClient

/// The conversation screen's logic, as the Android client's `ConversationViewModel`: it owns the session client of the
/// conversation on screen and decides, from what the user does and what the phone and the network do, when to listen,
/// pause, resume, save, replay and reconnect.
///
/// Synchronous and on the main actor; it reports through `onChange`, called with the new `ui` once a call or event
/// has been handled in full and only when `ui` changed. The session is **held** — `pause` sent, microphone and player
/// stopped — while the user has paused, the screen is hidden, an audio interruption is in progress, the microphone or
/// the audio route could not be had, or the connection has ended; the connection is kept while held. It sets the
/// callbacks of the microphone and settings it is given when it is made, and those of the player and the route each
/// time it takes the session slot (ruling I37); call `shutDown()` when it is discarded.
@MainActor public final class ConversationController {
    /// What the screen draws; current once a call or event has been handled.
    public private(set) var ui: ConversationUi
    /// After every change of `ui`.
    public var onChange: (@MainActor (ConversationUi) -> Void)?

    /// What is on the screen: one session client, its language pair, and where it is saved.
    private final class Conversation {
        let pair: LanguagePair
        var client: SessionClient!
        var startedAt: Date?
        var savedId: Int?
        var seen = ConversationState()
        var wasOnline = false
        /// Its saved copy was deleted from the history: it is never saved again (A34).
        var deleted = false

        init(pair: LanguagePair, startedAt: Date?, savedId: Int?) {
            self.pair = pair
            self.startedAt = startedAt
            self.savedId = savedId
        }
    }

    private let newSession: SessionFactory
    private let slot: SessionSlot
    private let mic: any Mic
    private let player: any Player
    private let route: any AudioRoute
    private let settingsSource: any SettingsSource
    private let history: any HistoryStore
    private let strings: Strings
    private let clock: @MainActor () -> Date
    private let onUndecoded: @MainActor (Int) -> Void

    private var settings: Settings
    private var conversation: Conversation?

    // Why the session is held (see the class comment); "ended" is read from the client.
    private var hidden = true
    private var hiddenAt: Date?
    private var userPaused = false
    private var interrupted = false
    private var noMicrophone = false

    /// Route acquired, microphone running and `resume` sent.
    private var running = false
    /// The route was acquired and not released by us since (it may have let go by itself; that is harmless).
    private var acquired = false
    /// The push-to-talk button that is down; forgotten when the session becomes held or the connection drops.
    private var pressed: Who?
    /// The open fix sheet: utterance id and flag.
    private var fixTarget: (id: String, flag: Int)?
    private var replays = 0
    /// The values the engine has: those of the last `hello`, then of each `config`.
    private var engineHas: Settings?
    private var undecoded = 0
    /// After `shutDown()` nothing reaches the controller.
    private var closed = false
    private var depth = 0

    private static let maxReplayChars = 2000
    private static let maxFixChars = 200
    private static let newConversationAfter: TimeInterval = 30 * 60

    public init(
        newSession: @escaping SessionFactory, slot: SessionSlot, mic: any Mic, player: any Player, route: any AudioRoute,
        settings: any SettingsSource, history: any HistoryStore, strings: Strings,
        clock: @escaping @MainActor () -> Date, onUndecoded: @escaping @MainActor (Int) -> Void = { _ in }
    ) {
        self.newSession = newSession
        self.slot = slot
        self.mic = mic
        self.player = player
        self.route = route
        settingsSource = settings
        self.history = history
        self.strings = strings
        self.clock = clock
        self.onUndecoded = onUndecoded
        self.settings = settings.current
        ui = Self.build(nil, settings: settings.current, strings: strings, running: false, fix: nil)
        mic.onStopped = { [weak self] in
            guard let self else { return }
            handling { onMicStopped() }
        }
        settings.onChange = { [weak self] next in
            guard let self else { return }
            handling { onSettings(next) }
        }
        handling {
            let pair = LanguagePair(mine: .ar, guest: self.settings.guest)
            startConversation(pair: pair, initial: [], startedAt: nil, savedId: nil)
        }
    }

    // MARK: - Screen

    /// The conversation screen is visible. A conversation deleted from the history meanwhile is cleared without being
    /// saved again (A34); one hidden for 30 minutes or more is saved and cleared; otherwise the session resumes, unless
    /// the user had paused. Nothing happens while the screen is already visible.
    public func onVisible() {
        handling {
            guard hidden else { return }
            let at = hiddenAt
            hidden = false
            hiddenAt = nil
            interrupted = false
            noMicrophone = false
            guard let current = conversation else { return }
            if isDeleted(current) {
                newConversation(pair: current.pair, saveOld: false)
            } else if let at, clock().timeIntervalSince(at) >= Self.newConversationAfter {
                newConversation(pair: current.pair)
            } else {
                show(current)
            }
        }
    }

    /// The conversation screen is no longer visible: pause, keep the connection, save. Nothing happens while the screen
    /// is already hidden.
    public func onHidden() {
        handling {
            guard !hidden else { return }
            hidden = true
            hiddenAt = clock()
            guard let current = conversation else { return }
            current.client.setVisible(false)
            reconcile()
            save(current)
        }
    }

    // MARK: - Controls

    /// The seam, the handheld listen button and the ended caption. Ended: a new session. Not online (connecting or
    /// reconnecting): nothing, so a pause set before a drop survives it and none is set during it (A47). Auto mode:
    /// pause when running; when held for any reason, resume. Push-to-talk: nothing (the seam is Off).
    public func toggleListening() {
        handling {
            guard let current = conversation else { return }
            if current.client.ended != nil {
                clearHolds()
                takeSlot(current.client)
                current.client.start()
                reconcile()
            } else if current.client.state.connection != .online {
                return
            } else if settings.mode == .auto {
                if running { userPaused = true } else { clearHolds() }
                reconcile()
            }
        }
    }

    /// A push-to-talk button of `who` went down or up; sent only in push-to-talk mode and while online. The seam is
    /// Off in that mode, so a press on a session held only by an interruption or a missing microphone first resumes
    /// it, as a seam tap would (A46); if that works the press counts.
    public func talk(_ who: Who, down: Bool) {
        handling {
            guard let current = conversation, settings.mode == .ptt else { return }
            if down {
                if pressed != nil { return }
                if !running && heldOnlyByAudio(current) {
                    clearHolds()
                    reconcile()
                }
                guard running else { return }
                if current.client.send(.ptt(who: who, down: true)) { pressed = who }
            } else if pressed == who {
                pressed = nil
                current.client.send(.ptt(who: who, down: false))
            }
        }
    }

    /// Opens the fix sheet for a flag of a live utterance; archived and saved lines have none.
    public func openFix(id: String, flag: Int) {
        handling {
            guard let current = conversation, Self.fixUi(current.client.state, id: id, flag: flag) != nil else { return }
            fixTarget = (id, flag)
        }
    }

    /// Sends `replacement` (trimmed) for the open flag and closes the sheet once it is accepted for sending; a blank
    /// or too long text is not taken, and offline the sheet and the typed word stay (A58).
    public func chooseFix(_ replacement: String) {
        handling {
            guard let (id, flag) = fixTarget else { return }
            let text = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.utf16.count <= Self.maxFixChars else { return }
            if conversation?.client.send(.fix(id: id, flag: flag, replacement: text)) == true { fixTarget = nil }
        }
    }

    /// The flagged word was right: `keep`, and the sheet closes once that is accepted for sending; offline it stays
    /// open (A58).
    public func keepWord() {
        handling {
            guard let (id, flag) = fixTarget else { return }
            if conversation?.client.send(.keep(id: id, flag: flag)) == true { fixTarget = nil }
        }
    }

    public func dismissFix() {
        handling { fixTarget = nil }
    }

    /// A new guest language begins a new conversation (the last guest must not read it) and is kept in settings.
    public func setGuestLanguage(_ lang: Lang) {
        handling {
            guard let current = conversation, lang != current.pair.guest, lang != current.pair.mine else { return }
            newConversation(pair: LanguagePair(mine: current.pair.mine, guest: lang))
            settingsSource.update { $0.guest = lang }
        }
    }

    public func setHandheld(_ on: Bool) {
        handling { settingsSource.update { $0.layoutHandheld = on } }
    }

    /// Speaks `text` in `lang` again with the next replay id; only while replay is enabled and for 2000 characters
    /// at most.
    public func replay(text: String, lang: Lang) {
        handling {
            guard let current = conversation, canReplay(current), text.utf16.count <= Self.maxReplayChars else { return }
            replays += 1
            current.client.send(.speak(id: "r\(replays)", text: text, lang: lang))
        }
    }

    /// Replays the latest translation for the guest, whether or not it was voiced.
    public func replayForGuest() {
        handling {
            guard let current = conversation, let latest = Self.latestForGuest(current.client.state) else { return }
            replay(text: latest.target, lang: latest.targetLang)
        }
    }

    /// Shows saved conversation `id`: the conversation on screen is saved and ends, the saved lines come first (ids
    /// `h/1`, `h/2`, …), the saved pair is used and kept in settings, and what follows is saved into `id` with its saved
    /// start time. Nothing happens when the store has no such conversation or cannot be read.
    public func continueSaved(id: Int) {
        handling {
            guard let saved = try? history.conversation(id: id),
                  let exchanges = try? history.exchanges(id: id) else { return }
            let pair = LanguagePair(mine: saved.mine, guest: saved.guest)
            let initial = exchanges.enumerated().map { i, e in Self.seeded("h/\(i + 1)", e, pair: pair) }
            newConversation(pair: pair, initial: initial, startedAt: saved.startedAt, savedId: id)
            settingsSource.update { $0.guest = saved.guest }
        }
    }

    /// Ends the session and lets go of the microphone, player and route; nothing reaches the controller afterwards.
    public func shutDown() {
        handling {
            if let current = conversation {
                current.client.stop()
                slot.release(current.client)
            }
            if running {
                running = false
                mic.stop()
                player.stopAll()
            }
            if acquired {
                acquired = false
                route.release()
            }
        }
        closed = true
    }

    // MARK: - Events

    private func onSettings(_ next: Settings) {
        let previous = settings
        settings = next
        guard let current = conversation else { return }
        if next.guest != previous.guest && next.guest != current.pair.guest {
            newConversation(pair: LanguagePair(mine: current.pair.mine, guest: next.guest))
            return
        }
        if next.mode != previous.mode {
            pressed = nil
            if next.mode == .ptt { userPaused = false } // nothing on that screen could undo it
            reconcile()
        }
        sendConfig(current)
    }

    private func onPlayback(_ event: PlaybackEvent) {
        switch event {
        case let .started(id): conversation?.client.send(.playback(id: id, state: .started))
        case let .ended(id): conversation?.client.send(.playback(id: id, state: .ended))
        }
    }

    private func onInterruption(_ event: AudioInterruption) {
        interrupted = event == .began
        reconcile()
    }

    /// The microphone stopped by itself and could not be started again: held until the next `onVisible` or the
    /// user's tap.
    private func onMicStopped() {
        guard running else { return }
        noMicrophone = true
        reconcile()
    }

    private func onState(_ c: Conversation, _ state: ConversationState) {
        guard conversation === c else { return }
        if c.startedAt == nil && !state.utterances.isEmpty { c.startedAt = clock() }
        let before = c.seen
        c.seen = state
        let online = state.connection == .online
        if online && !c.wasOnline {
            if !running { c.client.send(.pause) } // a new connection starts unpaused on the engine
            sendConfig(c)
        }
        if !online && c.wasOnline { pressed = nil }
        c.wasOnline = online
        if Self.newlyTranslated(before, state) { save(c) }
        if c.client.undecoded > undecoded {
            undecoded = c.client.undecoded
            onUndecoded(undecoded)
        }
    }

    // MARK: - Conversation

    private func startConversation(pair: LanguagePair, initial: [Utterance], startedAt: Date?, savedId: Int?) {
        let c = Conversation(pair: pair, startedAt: startedAt, savedId: savedId)
        let fallback = settings
        c.client = newSession(
            { [weak self] in
                self?.hello(pair) ?? .hello(
                    mine: pair.mine, guest: pair.guest, mode: fallback.mode, speak: fallback.speak, voice: fallback.voice,
                    rate: fallback.rate
                )
            },
            { pair },
            initial
        )
        c.seen = c.client.state
        conversation = c
        undecoded = 0
        c.client.onState = { [weak self, weak c] state in
            guard let self, let c else { return }
            self.handling { self.onState(c, state) }
        }
        c.client.onEnded = { [weak self, weak c] _ in
            guard let self, let c else { return }
            self.handling { if self.conversation === c { self.reconcile() } }
        }
        c.client.onAudio = { [weak self, weak c] event in
            guard let self, let c else { return }
            self.handling { if self.conversation === c { self.player.handle(event) } }
        }
        if hidden { c.client.setVisible(false) } else { show(c) }
    }

    /// Saves and ends the conversation on screen (unless `saveOld` is false), and begins a new one in its place.
    private func newConversation(
        pair: LanguagePair, initial: [Utterance] = [], startedAt: Date? = nil, savedId: Int? = nil, saveOld: Bool = true
    ) {
        if let old = conversation {
            if saveOld { save(old) }
            if running {
                running = false
                mic.stop()
                player.stopAll() // its `ended` still goes to the old session
            }
            conversation = nil // what the old client reports from here on is ignored
            old.client.stop()
            slot.release(old.client)
        }
        pressed = nil
        fixTarget = nil
        engineHas = nil
        // A conversation begun while the screen is hidden has been out of sight from now on (ruling I32).
        hiddenAt = hidden ? clock() : nil
        startConversation(pair: pair, initial: initial, startedAt: startedAt, savedId: savedId)
    }

    /// Whether the conversation's saved copy was deleted from the history; once found, `c` stays marked as deleted. A
    /// store that cannot be read deletes nothing.
    private func isDeleted(_ c: Conversation) -> Bool {
        if c.deleted { return true }
        guard let id = c.savedId else { return false }
        do {
            c.deleted = try history.conversation(id: id) == nil
        } catch {
            return false
        }
        return c.deleted
    }

    /// The screen shows `c`: it holds the slot, it is visible, and it is started unless its connection has ended.
    private func show(_ c: Conversation) {
        takeSlot(c.client)
        c.client.setVisible(true)
        if c.client.ended == nil { c.client.start() }
        reconcile()
    }

    /// Takes the session slot for `client` and, with it, the phone's audio: the player's and the route's listeners are
    /// this controller's from here on (ruling I37). Always before the route is acquired or the microphone started. A
    /// client stopped by another taker needs no callback: the screen is hidden then, and `onVisible` takes the slot
    /// again.
    private func takeSlot(_ client: SessionClient) {
        slot.take(client)
        player.onEvent = { [weak self] event in
            guard let self else { return }
            handling { onPlayback(event) }
        }
        route.onInterruption = { [weak self] event in
            guard let self else { return }
            handling { onInterruption(event) }
        }
    }

    private func hello(_ pair: LanguagePair) -> ClientMsg {
        let s = settings
        engineHas = s
        return .hello(mine: pair.mine, guest: pair.guest, mode: s.mode, speak: s.speak, voice: s.voice, rate: s.rate)
    }

    /// While online: one `config` with the values that differ from what the engine has.
    private func sendConfig(_ c: Conversation) {
        guard let has = engineHas, c.client.state.connection == .online else { return }
        let s = settings
        let config = ClientMsg.config(
            mode: s.mode != has.mode ? s.mode : nil,
            speak: s.speak != has.speak ? s.speak : nil,
            voice: s.voice != has.voice ? s.voice : nil,
            rate: s.rate != has.rate ? s.rate : nil
        )
        guard config != .config() else { return }
        if c.client.send(config) { engineHas = s }
    }

    // MARK: - Holding

    /// Asked only in push-to-talk mode with the session not running. Then the only condition to test is that the
    /// connection is online; the Kotlin's other conditions cannot change what happens:
    /// - the user's pause cannot be set in push-to-talk mode (switching to it clears the pause);
    /// - an ended connection is never online;
    /// - a hidden screen stays held, since `reconcile` holds it whatever the other reasons;
    /// - a visible, online session with nothing else holding it is held by an interruption or a missing microphone,
    ///   because `reconcile` either starts it or records a missing microphone.
    private func heldOnlyByAudio(_ c: Conversation) -> Bool {
        c.client.state.connection == .online
    }

    /// Replay controls are enabled: online and not held.
    private func canReplay(_ c: Conversation) -> Bool {
        running && c.client.state.connection == .online
    }

    private func clearHolds() {
        userPaused = false
        interrupted = false
        noMicrophone = false
    }

    /// Brings the microphone, player, route and the engine's pause in line with why the session is held. An
    /// interruption alone keeps the route acquired (the route reports its end, or has let go by itself: A43); any
    /// other reason releases it, and no end of an interruption can come after that.
    private func reconcile() {
        guard let c = conversation else { return }
        let ended = c.client.ended != nil
        let ownHold = userPaused || hidden || noMicrophone || ended
        if ownHold { interrupted = false }
        if ownHold || interrupted {
            if running {
                running = false
                pressed = nil
                if !ended { c.client.send(.pause) }
                mic.stop()
                player.stopAll()
            }
            if ownHold && acquired {
                acquired = false
                route.release()
            }
            return
        }
        if running { return }
        guard route.acquire() else { return failToListen(c) }
        acquired = true
        guard mic.start(onFrame: { [weak self] frame in self?.onFrame(frame) }) else { return failToListen(c) }
        running = true
        c.client.send(.resume)
    }

    /// No microphone or no audio route: held until the next `onVisible` or the user's tap.
    private func failToListen(_ c: Conversation) {
        noMicrophone = true
        c.client.send(.pause)
        reconcile()
    }

    /// Frames go to the session in both modes: the engine closes a session that gets no audio for 120 s.
    private func onFrame(_ frame: Data) {
        guard !closed, running else { return }
        conversation?.client.sendAudio(frame)
    }

    // MARK: - Saving

    /// Saves `c` when saving is on and it has a translated utterance: every line with both texts, in order. The first
    /// save gives the id later ones use. Synchronous; a save that fails changes nothing and the next one tries again.
    private func save(_ c: Conversation) {
        guard settings.saveHistory, !isDeleted(c) else { return } // a deleted conversation is never written back (A34)
        let exchanges = c.client.state.utterances
            .filter { $0.translated && !$0.source.isEmpty && !$0.target.isEmpty }
            .map { SavedExchange(who: $0.who, source: $0.source, target: $0.target) }
        guard !exchanges.isEmpty else { return }
        let startedAt = c.startedAt ?? clock()
        if let id = try? history.save(id: c.savedId, startedAt: startedAt, pair: c.pair, exchanges: exchanges) {
            c.savedId = id
        }
    }

    // MARK: - What the screen shows

    /// Runs `body`, then, unless this is a call made from inside another or the controller is shut down, rebuilds
    /// `ui` and reports it if it changed.
    private func handling(_ body: () -> Void) {
        guard !closed else { return }
        depth += 1
        body()
        depth -= 1
        guard depth == 0, !closed else { return }
        var fix: FixUi?
        if let target = fixTarget, let c = conversation {
            fix = Self.fixUi(c.client.state, id: target.id, flag: target.flag)
        }
        if fix == nil { fixTarget = nil } // its flag has gone
        let next = Self.build(conversation, settings: settings, strings: strings, running: running, fix: fix)
        guard next != ui else { return }
        ui = next
        onChange?(next)
    }

    private static func build(
        _ c: Conversation?, settings s: Settings, strings: Strings, running: Bool, fix: FixUi?
    ) -> ConversationUi {
        let state = c?.client.state ?? ConversationState()
        let ended = c?.client.ended
        let pair = c?.pair ?? LanguagePair(mine: .ar, guest: s.guest)
        let replayable = running && state.connection == .online
        let latest = latestForGuest(state)
        return ConversationUi(
            owner: halfLines(state, side: .owner),
            guest: halfLines(state, side: .guest),
            ownerCaption: statusCaption(state, side: .owner, pair: pair, strings: strings, ended: ended),
            guestCaption: statusCaption(state, side: .guest, pair: pair, strings: strings, ended: ended),
            seam: seam(state, mode: s.mode, ended: ended, running: running),
            speaker: speaker(state),
            pair: pair,
            mode: s.mode,
            handheld: s.layoutHandheld,
            canReplayForGuest: replayable && latest.map { $0.target.utf16.count <= maxReplayChars } == true,
            fix: fix,
            ended: ended,
            canReplay: replayable
        )
    }

    private static func seam(_ state: ConversationState, mode: ListenMode, ended: EndReason?, running: Bool) -> SeamState {
        if mode == .ptt || state.connection != .online || ended != nil { return .off }
        if !running || state.phase == .paused { return .paused }
        if state.phase == .idle { return .idle }
        switch state.who {
        case nil: return .idle
        case .me?: return .me
        case .guest?: return .guest
        }
    }

    private static func speaker(_ state: ConversationState) -> Who? {
        switch state.phase {
        case .hearing, .translating, .speaking: return state.who
        case .idle, .paused: return nil
        }
    }

    /// The latest utterance of `me` with a translation, voiced or not.
    private static func latestForGuest(_ state: ConversationState) -> Utterance? {
        state.utterances.last { $0.who == .me && $0.translated && !$0.target.isEmpty }
    }

    /// A saved exchange as a final, translated line of the new session.
    private static func seeded(_ id: String, _ e: SavedExchange, pair: LanguagePair) -> Utterance {
        let (source, target) = e.who == .me ? (pair.mine, pair.guest) : (pair.guest, pair.mine)
        return Utterance(
            id: id, who: e.who, sourceLang: source, source: e.source, final: true,
            targetLang: target, target: e.target, translated: true
        )
    }

    /// Whether an utterance of the live session got its translation since `before`.
    private static func newlyTranslated(_ before: ConversationState, _ after: ConversationState) -> Bool {
        after.utterances.contains { u in
            !u.id.contains("/") && u.translated && !before.utterances.contains { $0.id == u.id && $0.translated }
        }
    }

    /// The sheet for flag `flag` of live utterance `id`, or nil if that flag is not (or no longer) there.
    private static func fixUi(_ state: ConversationState, id: String, flag: Int) -> FixUi? {
        if id.contains("/") { return nil }
        guard let u = state.utterances.first(where: { $0.id == id }),
              let range = u.sourceFlags.first(where: { $0.n == flag }),
              range.start < range.end,
              let word = u.source.substring(range) else { return nil }
        return FixUi(id: id, flag: flag, heard: String(word), options: u.options[flag] ?? [])
    }
}
