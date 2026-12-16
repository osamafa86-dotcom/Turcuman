import Foundation
import Testing
@testable import Tercuman
import TercumanCore

/// What a transport reported, in order, as text: "opened", "text …", "binary …", "closed …", "failed …".
@MainActor final class Reports {
    private(set) var list: [String] = []
    /// The transports under test, kept alive for the test's length (a transport nobody holds reports nothing).
    var kept: [URLSessionTransport] = []

    func add(_ event: TransportEvent) {
        switch event {
        case .opened: list.append("opened")
        case let .text(text): list.append("text \(text)")
        case let .binary(data): list.append("binary " + data.map { String($0) }.joined(separator: ","))
        case let .closed(code): list.append("closed \(code)")
        case let .failed(status): list.append("failed \(status.map { String($0) } ?? "nil")")
        }
    }
}

private let token = "made-up-token"
private let installId = "00000000-0000-4000-8000-000000000000"

/// `URLSessionTransport` against servers on this machine (127.0.0.1 only): a WebSocket `NWListener` for frames, pings
/// and close codes; a plain TCP listener that writes an HTTP answer for refused upgrades, the upgrade's headers and an
/// upgrade that is never answered; a port with nothing behind it for a network failure. They prove the four things
/// about `URLSessionWebSocketTask` that could not be read from documentation: it answers the server's pings by itself,
/// the status of a refused upgrade can be read, private close codes arrive as sent, and `Authorization` is sent on the
/// upgrade.
@MainActor
@Suite(.serialized)
struct URLSessionTransportTests {
    let reports = Reports()

    private func connect(_ url: URL?, openTimeout: Duration = URLSessionTransport.defaultOpenTimeout,
                         pingInterval: Duration = URLSessionTransport.defaultPingInterval) -> URLSessionTransport {
        let t = URLSessionTransport(
            url: url, token: token, installId: installId, openTimeout: openTimeout, pingInterval: pingInterval
        )
        let reports = reports
        reports.kept.append(t)
        t.open { reports.add($0) }
        return t
    }

    /// Waits a moment and answers whether the reports are still `expected`: nothing more arrived.
    private func staysAt(_ expected: [String], for quiet: Duration = .seconds(1)) async -> Bool {
        try? await Task.sleep(for: quiet)
        return reports.list == expected
    }

    // MARK: - The upgrade

    @Test func theUpgradeCarriesAuthorizationAndTheInstallIdAndARefusalReportsItsStatus401() async throws {
        let server = try HTTPAnswerServer(answer: HTTPAnswerServer.status(401, "Unauthorized"))
        defer { server.stop() }
        let t = connect(try await server.url())
        #expect(await eventually { reports.list == ["failed 401"] })
        let head = try #require(server.requests.entries.first)
        let lines = head.components(separatedBy: "\r\n")
        #expect(lines.first == "GET /v1/session HTTP/1.1")
        let headers = lines.dropFirst().map { $0.lowercased() }
        #expect(headers.contains("authorization: bearer \(token)"))
        #expect(headers.contains("x-install-id: \(installId)"))
        #expect(headers.contains("upgrade: websocket"))
        #expect(!t.send(text: "x"))
        #expect(await staysAt(["failed 401"]))
    }

    @Test func aRefusedUpgradeReportsItsStatus503() async throws {
        let server = try HTTPAnswerServer(answer: HTTPAnswerServer.status(503, "Service Unavailable"))
        defer { server.stop() }
        _ = connect(try await server.url())
        #expect(await eventually { reports.list == ["failed 503"] })
        #expect(await staysAt(["failed 503"]))
    }

    @Test func aServerThatIsNotThereIsANetworkFailure() async throws {
        let port = try await unusedPort()
        _ = connect(URL(string: "ws://127.0.0.1:\(port)/v1/session")!)
        #expect(await eventually { reports.list == ["failed nil"] })
        #expect(await staysAt(["failed nil"]))
    }

    @Test func noAddressFailsWith404WithoutAConnection() async {
        let t = connect(nil)
        #expect(await eventually { reports.list == ["failed 404"] })
        #expect(!t.send(text: "x"))
        #expect(!t.send(binary: Data([1])))
    }

    @Test func anUpgradeThatGetsNoAnswerFailsAtTheOpenTimeoutOnce() async throws {
        let server = try HTTPAnswerServer(answer: nil)
        defer { server.stop() }
        let started = ContinuousClock.now
        _ = connect(try await server.url(), openTimeout: .milliseconds(500))
        #expect(await eventually { reports.list == ["failed nil"] })
        let took = ContinuousClock.now - started
        #expect(took >= .milliseconds(500) && took < .milliseconds(4500), "failed after \(took)")
        #expect(await staysAt(["failed nil"]))
    }

    @Test func closeBeforeTheUpgradeIsAnsweredReportsNothing() async throws {
        let server = try HTTPAnswerServer(answer: nil)
        defer { server.stop() }
        let t = connect(try await server.url())
        #expect(await eventually { !server.requests.entries.isEmpty })
        t.close()
        #expect(await staysAt([], for: .seconds(2)))
    }

    @Test func theDefaultTimesAreFifteenSecondsToOpenAndAPingEveryTwentySeconds() {
        #expect(URLSessionTransport.defaultOpenTimeout == .seconds(15))
        #expect(URLSessionTransport.defaultPingInterval == .seconds(20))
    }

    // MARK: - An open socket

    @Test func framesGoEachWayInOrderAndCloseSends1000AndReportsNothingAfter() async throws {
        let server = try WebSocketServer()
        defer { server.stop() }
        let t = connect(try await server.url())
        #expect(await eventually { reports.list == ["opened"] })
        server.send(text: #"{"type":"ready"}"#)
        server.send(binary: Data([1, 2, 3]))
        server.send(text: "second")
        #expect(await eventually { reports.list.count == 4 })
        #expect(reports.list == ["opened", #"text {"type":"ready"}"#, "binary 1,2,3", "text second"])

        #expect(t.send(text: #"{"type":"pause"}"#))
        #expect(t.send(binary: Data([4, 5])))
        #expect(await eventually { server.log.entries.count >= 3 })
        #expect(server.log.entries == ["open", #"text {"type":"pause"}"#, "binary 4,5"])

        t.close()
        #expect(!t.send(text: "after"))
        #expect(await eventually { server.log.entries.last == "close 1000" })
        #expect(await staysAt(["opened", #"text {"type":"ready"}"#, "binary 1,2,3", "text second"]))
    }

    @Test func theServersPingIsAnsweredByTheTask() async throws {
        let server = try WebSocketServer()
        defer { server.stop() }
        _ = connect(try await server.url())
        #expect(await eventually { reports.list == ["opened"] })
        server.ping()
        #expect(await eventually { server.log.entries.contains("pong") })
        #expect(reports.list == ["opened"])
    }

    @Test(arguments: [UInt16(4400), 4401, 4408, 4409, 4429])
    func aPrivateCloseCodeFromTheServerIsReportedOnceAsSent(code: UInt16) async throws {
        let server = try WebSocketServer()
        defer { server.stop() }
        _ = connect(try await server.url())
        #expect(await eventually { reports.list == ["opened"] })
        server.close(code: code)
        #expect(await eventually { reports.list.count == 2 })
        #expect(reports.list == ["opened", "closed \(code)"])
        #expect(await staysAt(["opened", "closed \(code)"]))
    }

    @Test func aNormalCloseFromTheServerIsReportedAs1000() async throws {
        let server = try WebSocketServer()
        defer { server.stop() }
        _ = connect(try await server.url())
        #expect(await eventually { reports.list == ["opened"] })
        server.close(code: 1000)
        #expect(await eventually { reports.list == ["opened", "closed 1000"] })
    }

    @Test func aPingWithNoAnswerFailsTheConnectionOnce() async throws {
        let server = try WebSocketServer(answerPings: false)
        defer { server.stop() }
        _ = connect(try await server.url(), pingInterval: .milliseconds(300))
        #expect(await eventually { reports.list == ["opened"] })
        #expect(await eventually { reports.list == ["opened", "failed nil"] })
        #expect(await staysAt(["opened", "failed nil"]))
    }

    @Test func answeredPingsKeepTheConnection() async throws {
        let server = try WebSocketServer()
        defer { server.stop() }
        let t = connect(try await server.url(), pingInterval: .milliseconds(200))
        #expect(await eventually { reports.list == ["opened"] })
        #expect(await staysAt(["opened"], for: .milliseconds(1500)))
        #expect(t.send(text: "still here"))
        #expect(await eventually { server.log.entries.contains("text still here") })
        t.close()
    }

    @Test func anOpenSocketThatStaysQuietLongerThanTheOpenTimeoutIsNotClosedByIt() async throws {
        let server = try WebSocketServer()
        defer { server.stop() }
        let t = connect(try await server.url(), openTimeout: .milliseconds(300))
        #expect(await eventually { reports.list == ["opened"] })
        #expect(await staysAt(["opened"], for: .milliseconds(1200)))
        server.send(text: "late")
        #expect(await eventually { reports.list == ["opened", "text late"] })
        #expect(t.send(text: "answer"))
        #expect(await eventually { server.log.entries.contains("text answer") })
        t.close()
    }
}
