import Foundation
import Network
import os

// Servers on this machine for the transport's tests: they listen on a free port and are reached at 127.0.0.1 only.

/// What a server saw, in order, from any thread.
final class ServerLog: Sendable {
    private let lock = OSAllocatedUnfairLock<[String]>(initialState: [])

    func add(_ entry: String) { lock.withLock { $0.append(entry) } }

    var entries: [String] { lock.withLock { $0 } }
}

/// Waits until `condition` holds, looking every 20 ms, for at most `timeout`; answers whether it held.
@MainActor func eventually(within timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition() {
        if clock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

/// The port `listener` was given, once it is ready.
private func port(of listener: NWListener) async throws -> UInt16 {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    while clock.now < deadline {
        if let port = listener.port, port.rawValue != 0 { return port.rawValue }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw LocalServerError.notReady
}

enum LocalServerError: Error { case notReady }

/// A WebSocket server (Network's `NWProtocolWebSocket`) for one client at a time. It logs what it receives — "open",
/// "text <text>", "binary <bytes>", "close <code>", "ping", "pong", and "ended" when the socket goes away without a
/// close frame — and sends what the test asks for.
final class WebSocketServer: Sendable {
    let log = ServerLog()
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.websocket-server")
    private let connection = OSAllocatedUnfairLock<NWConnection?>(initialState: nil)

    /// `answerPings` false: the server never answers a ping (a connection that has gone silent).
    init(answerPings: Bool = true) throws {
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = answerPings
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        listener = try NWListener(using: parameters, on: .any)
        let log = log
        let queue = queue
        let connection = connection
        listener.newConnectionHandler = { c in
            connection.withLock { $0 = c }
            c.stateUpdateHandler = { state in
                switch state {
                case .ready: log.add("open")
                case .failed: log.add("ended")
                default: break
                }
            }
            c.start(queue: queue)
            Self.receive(on: c, log: log)
        }
        listener.start(queue: queue)
    }

    /// `ws://127.0.0.1:<port>/v1/session`, once the server is listening.
    func url() async throws -> URL {
        let number = try await port(of: listener)
        return URL(string: "ws://127.0.0.1:\(number)/v1/session")!
    }

    func send(text: String) { send(Data(text.utf8), opcode: .text) }

    func send(binary: Data) { send(binary, opcode: .binary) }

    /// Closes with `code`, private codes (4000-4999) included.
    func close(code: UInt16) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .close)
        metadata.closeCode = code >= 4000 ? .privateCode(code) : .protocolCode(.normalClosure)
        send(nil, metadata: metadata)
    }

    /// Pings the client; logs "pong" when its answer arrives.
    func ping() {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
        let log = log
        metadata.setPongHandler(queue) { error in
            log.add(error == nil ? "pong" : "pong failed")
        }
        send(Data("are you there".utf8), metadata: metadata)
    }

    func stop() {
        connection.withLock { $0?.cancel() }
        listener.cancel()
    }

    private func send(_ data: Data, opcode: NWProtocolWebSocket.Opcode) {
        send(data, metadata: NWProtocolWebSocket.Metadata(opcode: opcode))
    }

    private func send(_ data: Data?, metadata: NWProtocolWebSocket.Metadata) {
        let context = NWConnection.ContentContext(identifier: "frame", metadata: [metadata])
        let c = connection.withLock { $0 }
        c?.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    private static func receive(on c: NWConnection, log: ServerLog) {
        c.receiveMessage { content, context, _, error in
            guard error == nil,
                  let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                    as? NWProtocolWebSocket.Metadata else {
                log.add("ended") // the client's end of the socket went away without a close frame
                return
            }
            let data = content ?? Data()
            switch metadata.opcode {
            case .text: log.add("text " + String(decoding: data, as: UTF8.self))
            case .binary: log.add("binary " + data.map { String($0) }.joined(separator: ","))
            case .close:
                log.add("close \(code(metadata.closeCode))")
                return
            case .ping: log.add("ping")
            default: break
            }
            receive(on: c, log: log)
        }
    }

    private static func code(_ code: NWProtocolWebSocket.CloseCode) -> Int {
        switch code {
        case let .protocolCode(defined): return Int(defined.rawValue)
        case let .applicationCode(value): return Int(value)
        case let .privateCode(value): return Int(value)
        @unknown default: return -1
        }
    }
}

/// A plain TCP server that reads one HTTP request head per connection, logs it, and writes `answer` (nothing, when
/// nil: an upgrade that gets no answer).
final class HTTPAnswerServer: Sendable {
    let requests = ServerLog()
    private let listener: NWListener
    private let queue = DispatchQueue(label: "test.http-server")
    private let connections = OSAllocatedUnfairLock<[NWConnection]>(initialState: [])

    init(answer: String?) throws {
        listener = try NWListener(using: .tcp, on: .any)
        let requests = requests
        let queue = queue
        let connections = connections
        listener.newConnectionHandler = { c in
            connections.withLock { $0.append(c) }
            c.start(queue: queue)
            Self.readHead(of: c, after: Data()) { head in
                requests.add(head)
                guard let answer else { return }
                c.send(content: Data(answer.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        listener.start(queue: queue)
    }

    /// An HTTP answer with `status` and no body.
    static func status(_ status: Int, _ reason: String) -> String {
        "HTTP/1.1 \(status) \(reason)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
    }

    func url() async throws -> URL {
        let number = try await port(of: listener)
        return URL(string: "ws://127.0.0.1:\(number)/v1/session")!
    }

    func stop() {
        connections.withLock { $0.forEach { $0.cancel() } }
        listener.cancel()
    }

    private static func readHead(of c: NWConnection, after received: Data, then done: @escaping @Sendable (String) -> Void) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { content, _, isComplete, error in
            var data = received
            if let content { data.append(content) }
            if let end = data.range(of: Data("\r\n\r\n".utf8)) {
                done(String(decoding: data[..<end.lowerBound], as: UTF8.self))
            } else if error == nil && !isComplete {
                readHead(of: c, after: data, then: done)
            }
        }
    }
}

/// A port with nothing listening on it: one the system gave a listener a moment ago.
func unusedPort() async throws -> UInt16 {
    let listener = try NWListener(using: .tcp, on: .any)
    listener.newConnectionHandler = { $0.cancel() } // a listener without one never becomes ready
    listener.start(queue: DispatchQueue(label: "test.unused-port"))
    let free = try await port(of: listener)
    listener.cancel()
    try await Task.sleep(for: .milliseconds(100))
    return free
}
