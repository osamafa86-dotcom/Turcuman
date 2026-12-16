// One WebSocket to the engine over `URLSessionWebSocketTask` (spec section 3; the core's `Transport`).
import Foundation
import os
import TercumanCore

/// The engine's address, `wss://<host><path>`, from the build values `EngineHost` and `EnginePath`.
enum EngineAddress {
    /// The address, or nil when `host` is blank or is not a bare host name (with an optional port), or `path` does not
    /// start with "/".
    static func url(host: String, path: String) -> URL? {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host.unicodeScalars.allSatisfy(hostCharacters.contains),
              path.isEmpty || path.hasPrefix("/"),
              let url = URL(string: "wss://\(host)\(path)"),
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    private static let hostCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-:"
    )
}

/// One WebSocket to the engine: `url` with `Authorization: Bearer <token>` and `X-Install-Id: <installId>` on the
/// upgrade. One instance is one connection.
///
/// Events reach `onEvent` on the main actor, in the order the socket delivered them: `opened`, then `text` and
/// `binary`, then exactly one of `closed(code:)` (the server sent a close frame: its code, private codes included,
/// whatever URLSession reported first, and only after every frame sent before it) and `failed(httpStatus:)` (a refused
/// upgrade with its HTTP status; nil for a network failure with no close frame, a connection that does not open within
/// `openTimeout`, or a ping with no answer by the next one). No address: `failed(404)`,
/// which the client treats as ended, so a build without an engine host neither crashes nor retries. After `close()`
/// nothing is reported.
@MainActor final class URLSessionTransport: Transport {
    static let defaultOpenTimeout: Duration = .seconds(15)
    static let defaultPingInterval: Duration = .seconds(20)
    /// What `open` reports when there is no address.
    static let noAddressStatus = 404

    private let url: URL?
    private let token: String
    private let installId: String
    private let openTimeout: Duration
    private let pingInterval: Duration

    private var onEvent: (@MainActor (TransportEvent) -> Void)?
    private var relay: Relay?
    /// The connection's own session; also let go of by `deinit`, for a transport dropped without `close()`.
    private let session = SessionHolder()
    private var task: URLSessionWebSocketTask?
    private var opened = false
    /// Closed, failed or `close()` called: nothing more is reported or sent.
    private var finished = false
    private var openTimer: Task<Void, Never>?
    private var pinger: Task<Void, Never>?
    private var awaitingPong = false

    // How the connection ends. Once the server's close frame has arrived, the one terminal event is
    // `closed(code:)` with its code, whatever URLSession reports first (the close, a failed send, ping or receive);
    // and it is reported only once the receive side is drained, so every frame sent before the close is delivered
    // before it. A failure with no close frame is `failed(nil)`.
    /// Something said the connection is going: a close, a completion, or a failed send, ping or receive.
    private var ending = false
    /// The server's close code, from `didCloseWith`.
    private var serverCloseCode: Int?
    /// A receive has failed: no message can follow.
    private var receiveDone = false
    /// The task has completed, with the status of its HTTP response if it got one.
    private var completed = false
    private var completedStatus: Int?
    /// Decides with what is known if the signals above do not all come.
    private var settleTimer: Task<Void, Never>?
    static let settleTimeout: Duration = .seconds(2)

    #if DEBUG
    /// Tests only: the name of every signal from the socket, in the order it reaches the main actor.
    var onSignalForTesting: (@MainActor (String) -> Void)?

    /// Tests only: takes `onEvent` as `open` does, without a socket, for `signalForTesting`.
    func startForTesting(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        self.onEvent = onEvent
    }

    /// Tests only: handles `name` as if the socket had signalled it, in any order URLSession might use: "opened",
    /// "text <text>", "binary", "receiveFailed", "closed <code>", "completed <status or nil>", "pong", "pongFailed",
    /// "sendFailed".
    func signalForTesting(_ name: String) {
        guard let signal = Signal(testName: name) else { return assertionFailure("unknown signal \(name)") }
        handle(signal)
    }
    #endif

    init(
        url: URL?, token: String, installId: String, openTimeout: Duration = defaultOpenTimeout,
        pingInterval: Duration = defaultPingInterval
    ) {
        self.url = url
        self.token = token
        self.installId = installId
        self.openTimeout = openTimeout
        self.pingInterval = pingInterval
    }

    deinit {
        session.invalidate(cancellingTasks: true)
    }

    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        guard self.onEvent == nil, relay == nil, !finished else { return } // one connection per instance
        self.onEvent = onEvent
        let relay = Relay { [weak self] signal in
            Self.onMain { self?.handle(signal) }
        }
        self.relay = relay
        guard let url else {
            relay.forward(.noAddress)
            return
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(installId, forHTTPHeaderField: "X-Install-Id")
        let configuration = URLSessionConfiguration.default
        // The open timeout below bounds the upgrade; an open socket may stay quiet while nobody speaks.
        configuration.timeoutIntervalForRequest = 24 * 60 * 60
        // One serial queue for the delegate and the task's completion handlers, so the hops to the main actor keep
        // the socket's order.
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: relay, delegateQueue: queue)
        let task = session.webSocketTask(with: request)
        self.session.hold(session)
        self.task = task
        openTimer = Task { @MainActor [weak self, openTimeout] in
            try? await Task.sleep(for: openTimeout)
            guard !Task.isCancelled, let self, !self.opened, !self.finished else { return }
            self.fail()
        }
        task.resume()
        listen() // a receive is always pending, so control frames (the server's pings) are read
    }

    @discardableResult func send(text: String) -> Bool { send(.string(text)) }

    @discardableResult func send(binary: Data) -> Bool { send(.data(binary)) }

    /// Closes with 1000 (an upgrade still under way is cancelled); nothing is reported afterwards.
    func close() {
        guard !finished else { return }
        finished = true
        onEvent = nil
        stopTimers()
        if opened {
            task?.cancel(with: .normalClosure, reason: nil)
        } else {
            task?.cancel()
        }
        session.invalidate(cancellingTasks: false)
    }

    // MARK: - The socket, on the main actor

    private func send(_ message: URLSessionWebSocketTask.Message) -> Bool {
        guard opened, !finished, !ending, let task, let relay else { return false }
        task.send(message) { [relay] error in
            if error != nil { relay.forward(.sendFailed) }
        }
        return true
    }

    private func listen() {
        guard !finished, let task, let relay else { return }
        task.receive { [relay] result in
            switch result {
            case let .success(.string(text)): relay.forward(.text(text))
            case let .success(.data(data)): relay.forward(.binary(data))
            case .success: relay.forward(.receiveFailed)
            case .failure: relay.forward(.receiveFailed)
            }
        }
    }

    private func handle(_ signal: Signal) {
        #if DEBUG
        onSignalForTesting?(signal.name)
        #endif
        guard !finished else { return }
        switch signal {
        case .opened:
            markOpened()
        case let .text(text):
            markOpened()
            report(.text(text))
            listen()
        case let .binary(data):
            markOpened()
            report(.binary(data))
            listen()
        case .receiveFailed:
            receiveDone = true
            beginEnding()
        case let .closed(code):
            serverCloseCode = code
            beginEnding()
        case let .completed(httpStatus):
            completed = true
            completedStatus = httpStatus
            beginEnding()
        case let .pong(answered):
            if answered { awaitingPong = false } else { beginEnding() }
        case .sendFailed:
            beginEnding()
        case .noAddress:
            finish(.failed(httpStatus: Self.noAddressStatus))
        case .invalidated:
            break
        }
    }

    private func markOpened() {
        guard !opened else { return }
        opened = true
        openTimer?.cancel()
        openTimer = nil
        pinger = Task { @MainActor [weak self, pingInterval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: pingInterval)
                guard !Task.isCancelled, let self else { return }
                self.ping()
            }
        }
        report(.opened)
    }

    /// The connection is going: from now on nothing is sent, and the terminal event is reported as soon as it is
    /// known (`settle`), or after `settleTimeout` with what is known then.
    private func beginEnding() {
        if !ending {
            ending = true
            pinger?.cancel()
            pinger = nil
            settleTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.settleTimeout)
                guard !Task.isCancelled, let self else { return }
                self.settle(force: true)
            }
        }
        settle(force: false)
    }

    /// Reports the terminal event once it is known. Before the socket opened no message can come: the completion
    /// decides (a refused upgrade's status, or a network failure). After, it waits until a receive has failed (every
    /// frame before the close has been delivered) and the close code or the completion is known.
    private func settle(force: Bool) {
        guard !finished else { return }
        let code = serverCloseCode ?? task.flatMap { $0.closeCode == .invalid ? nil : $0.closeCode.rawValue }
        if !opened {
            guard completed || force else { return }
            if let code {
                finish(.closed(code: code))
            } else if let status = completedStatus, status != 101 {
                finish(.failed(httpStatus: status))
            } else {
                fail()
            }
            return
        }
        guard force || (receiveDone && (code != nil || completed)) else { return }
        if let code { finish(.closed(code: code)) } else { fail() }
    }

    /// Pings; a ping still unanswered when the next one is due fails the connection: the socket is gone without a close
    /// frame (a close frame would have begun the ending, which stops the pings).
    private func ping() {
        guard !finished, !ending, let task, let relay else { return }
        if awaitingPong { return fail() }
        awaitingPong = true
        task.sendPing { [relay] error in
            relay.forward(.pong(answered: error == nil))
        }
    }

    private func report(_ event: TransportEvent) {
        onEvent?(event)
    }

    private func fail() {
        finish(.failed(httpStatus: nil))
    }

    /// Reports `event`, the last one, and lets the socket go.
    private func finish(_ event: TransportEvent) {
        finished = true
        stopTimers()
        if case let .closed(code) = event {
            // Answer the server's close (URLSession may already have); a code it does not know is answered with 1000.
            task?.cancel(with: URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure, reason: nil)
            session.invalidate(cancellingTasks: false)
        } else {
            task?.cancel()
            session.invalidate(cancellingTasks: true)
        }
        let onEvent = self.onEvent
        self.onEvent = nil
        onEvent?(event)
    }

    private func stopTimers() {
        settleTimer?.cancel()
        settleTimer = nil
        openTimer?.cancel()
        openTimer = nil
        pinger?.cancel()
        pinger = nil
    }

    /// Runs `work` on the main actor after everything already queued there: signals from the one serial delegate
    /// queue keep their order.
    private nonisolated static func onMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(work) }
    }
}

/// What the socket did, as it reaches the main actor.
private enum Signal: Sendable {
    case opened
    case text(String)
    case binary(Data)
    case receiveFailed
    case closed(Int)
    /// The task completed; `httpStatus` is the status of its HTTP response, if it got one.
    case completed(httpStatus: Int?)
    case pong(answered: Bool)
    case sendFailed
    case noAddress
    /// The session has been invalidated (it lets go of its delegate).
    case invalidated

    #if DEBUG
    init?(testName: String) {
        let parts = testName.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "opened": self = .opened
        case "text": self = .text(rest)
        case "binary": self = .binary(Data(rest.utf8))
        case "receiveFailed": self = .receiveFailed
        case "closed":
            guard let code = Int(rest) else { return nil }
            self = .closed(code)
        case "completed": self = .completed(httpStatus: Int(rest))
        case "pong": self = .pong(answered: true)
        case "pongFailed": self = .pong(answered: false)
        case "sendFailed": self = .sendFailed
        default: return nil
        }
    }
    #endif

    var name: String {
        switch self {
        case .opened: "opened"
        case .text: "text"
        case .binary: "binary"
        case .receiveFailed: "receiveFailed"
        case let .closed(code): "closed \(code)"
        case let .completed(status): "completed \(status.map { String($0) } ?? "nil")"
        case let .pong(answered): answered ? "pong" : "pongFailed"
        case .sendFailed: "sendFailed"
        case .noAddress: "noAddress"
        case .invalidated: "invalidated"
        }
    }
}

/// The session's delegate: it only forwards what the socket did. It holds no state, so it is `Sendable`.
private final class Relay: NSObject, URLSessionWebSocketDelegate, Sendable {
    let forward: @Sendable (Signal) -> Void

    init(_ forward: @escaping @Sendable (Signal) -> Void) {
        self.forward = forward
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        forward(.opened)
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?
    ) {
        forward(.closed(closeCode.rawValue))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        forward(.completed(httpStatus: (task.response as? HTTPURLResponse)?.statusCode))
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        forward(.invalidated)
    }
}

/// The transport's session, held where a nonisolated `deinit` can reach it; invalidated once.
private final class SessionHolder: Sendable {
    private let session = OSAllocatedUnfairLock<URLSession?>(initialState: nil)

    func hold(_ session: URLSession) {
        self.session.withLock { $0 = session }
    }

    /// Invalidates the session if it is still held: `cancellingTasks` cancels what is under way, otherwise the
    /// tasks finish first (a close frame still goes out).
    func invalidate(cancellingTasks: Bool) {
        guard let s = session.withLock({ (held: inout URLSession?) -> URLSession? in
            defer { held = nil }
            return held
        }) else { return }
        if cancellingTasks { s.invalidateAndCancel() } else { s.finishTasksAndInvalidate() }
    }
}

/// Printing, dumping or reflecting a transport never shows the token or the address.
extension URLSessionTransport: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    nonisolated var description: String { "URLSessionTransport(url: redacted, token: redacted)" }

    nonisolated var debugDescription: String { description }

    nonisolated var customMirror: Mirror {
        Mirror(self, children: ["url": "redacted", "token": "redacted"], displayStyle: .class)
    }
}
