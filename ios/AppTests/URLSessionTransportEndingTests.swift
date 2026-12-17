import Foundation
import Testing
@testable import Tercuman
import TercumanCore

/// How a connection ends, whatever order URLSession reports things in: the transport is fed the socket's signals
/// directly (`signalForTesting`), in orders the runner did not produce but the platform does not rule out. Once the
/// server's close frame has arrived the one terminal event is `closed` with its code, after every frame sent before
/// it; a failure without a close frame is `failed(nil)`; there is exactly one terminal event.
@MainActor
struct URLSessionTransportEndingTests {
    let reports = Reports()
    let transport = URLSessionTransport(
        url: URL(string: "ws://127.0.0.1:9/v1/session"), token: "made-up-token",
        installId: "00000000-0000-4000-8000-000000000000"
    )

    init() {
        let reports = reports
        transport.startForTesting { reports.add($0) }
    }

    private func feed(_ signals: String...) {
        for s in signals { transport.signalForTesting(s) }
    }

    @Test func aSendErrorBeforeTheCloseStillReportsTheServersCode() {
        feed("opened", "sendFailed", "receiveFailed", "closed 4429", "completed 101")
        #expect(reports.list == ["opened", "closed 4429"])
    }

    @Test func aPingErrorBeforeTheCloseStillReportsTheServersCode() {
        feed("opened", "pongFailed", "closed 4401", "receiveFailed", "completed 101")
        #expect(reports.list == ["opened", "closed 4401"])
    }

    @Test func framesStillBufferedWhenTheCloseArrivesAreDeliveredBeforeIt() {
        feed("opened", "closed 4429", "text a", "text b", "receiveFailed", "completed 101")
        #expect(reports.list == ["opened", "text a", "text b", "closed 4429"])
    }

    @Test func theOrderSeenOnTheRunnerReportsTheServersCode() {
        feed("opened", "receiveFailed", "closed 4409", "completed 101")
        #expect(reports.list == ["opened", "closed 4409"])
    }

    @Test func aDropWithoutACloseFrameIsANetworkFailure() {
        feed("opened", "receiveFailed", "completed nil")
        #expect(reports.list == ["opened", "failed nil"])
    }

    @Test func aFailedSendWithNothingAfterItFailsOnceAfterTheSettleTime() async {
        feed("opened", "sendFailed")
        #expect(!transport.send(text: "x")) // nothing more is sent once the connection is going
        #expect(await eventually(within: .seconds(5)) {
            reports.list == ["opened", "failed nil"]
        })
        try? await Task.sleep(for: .milliseconds(300))
        #expect(reports.list == ["opened", "failed nil"])
    }

    @Test func thereIsExactlyOneTerminalEvent() {
        feed("opened", "receiveFailed", "closed 4400", "completed 101", "closed 4429", "completed nil", "text late")
        #expect(reports.list == ["opened", "closed 4400"])
    }

    @Test func aRefusedUpgradeReportsItsStatusWhicheverComesFirst() {
        feed("receiveFailed", "completed 401")
        #expect(reports.list == ["failed 401"])
    }
}
