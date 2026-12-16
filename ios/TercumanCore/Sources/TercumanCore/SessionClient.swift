// The conversation over a reconnecting connection (spec section 5, "Connection" and "Recording").
import Foundation

public enum TransportEvent: Equatable, Sendable {
    case opened, text(String), binary(Data), closed(code: Int)
    /// The connection could not be opened or broke without a close frame: `httpStatus` is the status of a refused
    /// upgrade, or nil for a network failure.
    case failed(httpStatus: Int?)
}

/// One WebSocket to the engine. All calls and all events are on the main actor, events in the order they happened.
///
/// A transport may report an event from inside any of its methods (`open`, `send` or `close`), for example a
/// failure noticed while sending: the client is made for that. It treats a failure reported from inside `send` as
/// the end of that connection, and it stops listening to a transport before it sends its last frame (`bye`) and
/// before it calls `close()`, so whatever that transport reports from then on is ignored. A transport must not
/// call the client's methods itself. After `close()` it sends no frame; it may still report its own close or
/// failure, which the client ignores.
@MainActor public protocol Transport: AnyObject {
    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void)
    /// True when the text was accepted for sending.
    @discardableResult func send(text: String) -> Bool
    @discardableResult func send(binary: Data) -> Bool
    func close()
}

/// Time, injected. `now` only ever grows.
@MainActor public protocol Scheduler: AnyObject {
    var now: Duration { get }
    /// Runs `work` on the main actor once `delay` has passed, unless the returned work is cancelled first.
    func after(_ delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork
}

@MainActor public protocol ScheduledWork: AnyObject {
    func cancel()
}

/// What the player does; every `chunk` belongs to the utterance of the `start` before it.
public enum AudioEvent: Equatable, Sendable {
    case start(id: String, sampleRate: Int)
    case chunk(id: String, pcm: Data)
    case end(id: String)
    /// Go quiet at once: `revised` for the playing `id`, or (`id` nil) `pause` sent or the connection ended.
    case stop(id: String?)
}

/// The scheduler the app uses: `Task.sleep` on the main actor, measured on the continuous (monotonic) clock.
@MainActor public final class ClockScheduler: Scheduler {
    private let clock = ContinuousClock()
    private let origin: ContinuousClock.Instant

    public init() {
        origin = clock.now
    }

    /// Time since this scheduler was made.
    public var now: Duration { origin.duration(to: clock.now) }

    public func after(_ delay: Duration, _ work: @escaping @MainActor () -> Void) -> any ScheduledWork {
        let scheduled = Work()
        // The task holds `scheduled` until it ends, so work that nobody keeps a handle to still runs.
        scheduled.task = Task { @MainActor in
            try? await Task.sleep(for: delay, clock: .continuous)
            guard !scheduled.done else { return }
            scheduled.done = true
            work()
        }
        return scheduled
    }

    private final class Work: ScheduledWork {
        var task: Task<Void, Never>?
        /// Run or cancelled; checked on the main actor after the sleep, so a cancel always wins over a late wake.
        var done = false

        func cancel() {
            done = true
            task?.cancel()
            task = nil
        }
    }
}

/// The conversation over a reconnecting connection (spec section 5, "Connection" and "Recording"), as the
/// Android client's `SessionClient`.
///
/// Synchronous and on the main actor: it is driven by calls and transport events and reports by callbacks.
///
/// What an observer may rely on:
/// - Callbacks run only once the call or event that caused them has been handled in full, so `state` and `ended`
///   read from inside a callback are already final for it (the screen is archived when `onEnded` is told the
///   connection ended; `ended` is set when `onState` is told `offline`).
/// - Then, in this order: `onState`, if `state` differs from the value last reported; `onEnded`, if `ended`
///   differs from the value last reported; `onAudio` for each audio event not yet reported, in the order the
///   events happened. Each value and each audio event is reported once.
/// - A callback may call back into the client (`start`, `stop`, `send`, `setVisible`, `sendAudio`). What that
///   call changes is reported at once, from inside the call, before the outer callback returns; the remaining
///   outer callbacks then run with arguments that may already be superseded. So the argument of a callback is
///   the value at the time it was reported; after calling back in, read `state` and `ended`, which are always
///   current, rather than keep the argument.
@MainActor public final class SessionClient {
    public private(set) var state: ConversationState
    /// Not nil while the connection has ended and is not retried; `start()` begins a new session.
    public private(set) var ended: EndReason?
    /// Server texts that could not be decoded and were ignored.
    public private(set) var undecoded: Int = 0

    /// After every change of `state`.
    public var onState: (@MainActor (ConversationState) -> Void)?
    /// After every change of `ended`.
    public var onEnded: (@MainActor (EndReason?) -> Void)?
    public var onAudio: (@MainActor (AudioEvent) -> Void)?

    private let newTransport: @MainActor () -> any Transport
    private let hello: @MainActor () -> ClientMsg
    private let pair: @MainActor () -> LanguagePair
    private let scheduler: any Scheduler
    private let jitter: @MainActor () -> Double
    private let onTiming: @MainActor (ServerMsg) -> Void

    private var started = false
    private var visible = true
    /// The connection in use; events from any other transport are from one the client abandoned.
    private var transport: (any Transport)?
    /// Connections that reached `.opened`; the `n` of archived ids.
    private var opened = 0
    /// Index into `delays` of the next back-off delay.
    private var nextDelay = 0
    private var retry: (any ScheduledWork)?
    /// Restarts the back-off once a connection has stayed online long enough.
    private var steady: (any ScheduledWork)?
    /// The utterance that binary frames belong to, between `audio.start` and `audio.end`.
    private var audioId: String?

    // What the callbacks have been told, and what they are still to be told.
    private var reportedState: ConversationState
    private var reportedEnded: EndReason?
    private var pendingAudio: [AudioEvent] = []
    private var depth = 0

    private static let delays: [Int64] = [500, 1000, 2000, 4000, 8000]
    private static let steadyTime: Duration = .seconds(10)

    public init(
        newTransport: @escaping @MainActor () -> any Transport,
        hello: @escaping @MainActor () -> ClientMsg,
        pair: @escaping @MainActor () -> LanguagePair,
        initial: [Utterance] = [],
        scheduler: any Scheduler,
        jitter: @escaping @MainActor () -> Double = { Double.random(in: 0.8...1.2) },
        onTiming: @escaping @MainActor (ServerMsg) -> Void = { _ in }
    ) {
        self.newTransport = newTransport
        self.hello = hello
        self.pair = pair
        self.scheduler = scheduler
        self.jitter = jitter
        self.onTiming = onTiming
        state = ConversationState(utterances: initial)
        reportedState = state
    }

    /// Opens a connection, unless the client is already started and its connection has not ended.
    public func start() {
        handling {
            if started && ended == nil { return }
            started = true
            ended = nil
            nextDelay = 0
            state.connection = .connecting
            if visible { connect() }
        }
    }

    /// Says `bye` if online, archives the screen and closes; nothing reconnects until `start()`.
    public func stop() {
        handling {
            guard started else { return }
            started = false
            cancelRetry()
            guard let t = transport else {
                state.connection = .offline
                return
            }
            let sayBye = isOnline
            // Abandon the transport first: an event it reports from inside `send` or `close` is then ignored.
            endConnection(.offline)
            if sayBye { t.send(text: Wire.encodeClient(.bye)) }
            t.close()
        }
    }

    /// Whether the conversation screen is visible. While hidden an open connection stays open, but a connection
    /// that ends is not replaced; when visible again a started client without a connection connects at once.
    public func setVisible(_ visible: Bool) {
        handling {
            guard self.visible != visible else { return }
            self.visible = visible
            if !visible {
                cancelRetry()
            } else if started && ended == nil && transport == nil {
                connect()
            }
        }
    }

    /// Sends `msg` if online (after `ready`); false otherwise, or when the transport does not take it. Nothing is
    /// queued. Sending `pause` silences the player at once.
    @discardableResult public func send(_ msg: ClientMsg) -> Bool {
        var sent = false
        handling {
            guard let t = transport, isOnline else { return }
            if msg == .pause { pendingAudio.append(.stop(id: nil)) }
            sent = t.send(text: Wire.encodeClient(msg))
        }
        return sent
    }

    /// Sends one microphone frame if online; dropped silently otherwise.
    public func sendAudio(_ frame: Data) {
        guard let t = transport, isOnline else { return }
        t.send(binary: frame)
    }

    private var isOnline: Bool { state.connection == .online }

    private func connect() {
        cancelRetry()
        let t = newTransport()
        transport = t
        t.open { [weak self, weak t] event in
            guard let self, let t else { return }
            self.handling { self.handle(event, from: t) }
        }
    }

    private func handle(_ event: TransportEvent, from t: any Transport) {
        guard t === transport else { return }
        switch event {
        case .opened:
            opened += 1
            t.send(text: Wire.encodeClient(hello()))
        case let .text(text):
            onServerText(text)
        case let .binary(pcm):
            if let id = audioId { pendingAudio.append(.chunk(id: id, pcm: pcm)) }
        case let .closed(code):
            onEnding(Self.ending(closeCode: code))
        case let .failed(httpStatus):
            onEnding(Self.ending(httpStatus: httpStatus))
        }
    }

    private func onServerText(_ text: String) {
        guard let msg = Wire.decodeServer(text) else {
            undecoded += 1
            return
        }
        switch msg {
        case .timing:
            onTiming(msg)
            return
        case .ready:
            steady?.cancel()
            steady = scheduler.after(Self.steadyTime) { [weak self] in
                guard let self else { return }
                self.handling { self.nextDelay = 0 }
            }
        case let .audioStart(id, sampleRate):
            audioId = id
            pendingAudio.append(.start(id: id, sampleRate: sampleRate))
        case let .audioEnd(id):
            audioId = nil
            pendingAudio.append(.end(id: id))
        case let .error(_, _, _, fatal):
            if fatal { // offline from here on, even before the close arrives
                steady?.cancel()
                steady = nil
            }
        case let .revised(id, _, _):
            if state.playing == id { pendingAudio.append(.stop(id: id)) }
        default:
            break
        }
        state = reduce(state, msg, pair: pair())
    }

    private func onEnding(_ ending: Ending) {
        switch ending {
        case .drop:
            endConnection(.reconnecting)
            guard visible else { return }
            let base = Self.delays[min(nextDelay, Self.delays.count - 1)]
            let delay = Duration.milliseconds(Int64((Double(base) * jitter()).rounded()))
            nextDelay += 1
            retry = scheduler.after(delay) { [weak self] in
                guard let self else { return }
                self.handling {
                    self.retry = nil
                    // Only a started, visible client that is waiting for its next connection reconnects.
                    guard self.started, self.ended == nil, self.visible, self.transport == nil else { return }
                    self.connect()
                }
            }
        case .atOnce:
            endConnection(.reconnecting)
            if visible { connect() }
        case let .ended(reason):
            ended = reason
            endConnection(.offline)
        }
    }

    /// Abandons the connection, archives the screen and silences the player.
    private func endConnection(_ next: Connection) {
        transport = nil
        steady?.cancel()
        steady = nil
        audioId = nil
        state.connection = next
        state.phase = .idle
        state.who = nil
        state.playing = nil
        state.utterances = Self.archive(state.utterances, n: opened)
        pendingAudio.append(.stop(id: nil))
    }

    private func cancelRetry() {
        retry?.cancel()
        retry = nil
    }

    /// Runs `body`, then, unless this is a call made from inside another, tells the callbacks what changed.
    private func handling(_ body: () -> Void) {
        depth += 1
        body()
        depth -= 1
        guard depth == 0 else { return }
        if state != reportedState {
            reportedState = state
            onState?(state)
        }
        if ended != reportedEnded {
            reportedEnded = ended
            onEnded?(ended)
        }
        while !pendingAudio.isEmpty {
            let event = pendingAudio.removeFirst()
            onAudio?(event)
        }
    }

    private enum Ending: Equatable {
        case drop, atOnce
        case ended(EndReason)
    }

    private static let endedCloseCodes: Set<Int> = [4400, 4401, 4409, 1002, 1003, 1007, 1008, 1009, 1010]
    private static let endedHTTPStatuses: Set<Int> = [400, 401, 403, 404, 426]

    private static func ending(closeCode code: Int) -> Ending {
        if code == 4408 { return .atOnce }
        if code == 4429 { return .ended(.limit) }
        return endedCloseCodes.contains(code) ? .ended(.other) : .drop
    }

    private static func ending(httpStatus: Int?) -> Ending {
        guard let httpStatus, endedHTTPStatuses.contains(httpStatus) else { return .drop }
        return .ended(.other)
    }

    /// A new session numbers its utterances from `u1` again: lines of the live session that are final get the id
    /// `<n>/<id>` and lose what the new session cannot fix; lines that are not final are removed. Ids that already
    /// hold a `/` (archived or saved lines) are kept as they are.
    static func archive(_ utterances: [Utterance], n: Int) -> [Utterance] {
        utterances.compactMap { u in
            if u.id.contains("/") { return u }
            guard u.final else { return nil }
            var archived = u
            archived.id = "\(n)/\(u.id)"
            archived.sourceFlags = []
            archived.targetFlags = []
            archived.options = [:]
            return archived
        }
    }
}
