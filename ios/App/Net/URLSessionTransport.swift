// One WebSocket to the engine over `URLSessionWebSocketTask` (spec section 3; the core's `Transport`).
import Foundation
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
/// `binary`, then at most one of `closed(code:)` (a close from the server, with its code, private codes included) and
/// `failed(httpStatus:)` (a refused upgrade with its HTTP status; nil for a network failure, a connection that does not
/// open within `openTimeout`, a ping with no answer by the next one, or a send that failed). No address: `failed(404)`,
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
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var opened = false
    /// Closed, failed or `close()` called: nothing more is reported or sent.
    private var finished = false
    private var openTimer: Task<Void, Never>?
    private var pinger: Task<Void, Never>?
    private var awaitingPong = false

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
        self.session = session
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
        session?.finishTasksAndInvalidate()
    }

    // MARK: - The socket, on the main actor

    private func send(_ message: URLSessionWebSocketTask.Message) -> Bool {
        guard opened, !finished, let task, let relay else { return false }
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
            break // the delegate reports the close or the failure
        case let .closed(code):
            finish(.closed(code: code))
        case let .completed(httpStatus):
            if let task, task.closeCode != .invalid {
                finish(.closed(code: task.closeCode.rawValue))
            } else if !opened, let httpStatus, httpStatus != 101 {
                finish(.failed(httpStatus: httpStatus))
            } else {
                fail()
            }
        case let .pong(answered):
            if answered { awaitingPong = false } else { fail() }
        case .sendFailed:
            fail()
        case .noAddress:
            finish(.failed(httpStatus: Self.noAddressStatus))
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

    /// Pings; a ping still unanswered when the next one is due fails the connection.
    private func ping() {
        guard !finished, let task, let relay else { return }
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
            session?.finishTasksAndInvalidate()
        } else {
            task?.cancel()
            session?.invalidateAndCancel()
        }
        let onEvent = self.onEvent
        self.onEvent = nil
        onEvent?(event)
    }

    private func stopTimers() {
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
}
