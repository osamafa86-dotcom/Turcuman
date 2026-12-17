import Foundation
import Testing
@testable import TercumanCore

/// A client on a connection that does nothing; enough to hold the slot.
@MainActor private func client() -> SessionClient {
    SessionClient(newTransport: { IdleTransport() }, hello: { .bye }, pair: { LanguagePair(mine: .ar, guest: .tr) }, scheduler: ManualScheduler())
}

@MainActor private final class IdleTransport: Transport {
    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {}
    func send(text: String) -> Bool { true }
    func send(binary: Data) -> Bool { true }
    func close() {}
}

@MainActor @Suite struct SessionSlotLostTests {
    @Test func theHolderIsStoppedAndThenToldOnceWhenAnotherClientTakesTheSlot() {
        let slot = SessionSlot()
        let a = client(), b = client(), c = client()
        a.start()
        var lost: [String] = []
        slot.take(a) {
            lost.append("a \(a.state.connection)")
        }
        #expect(lost.isEmpty)
        slot.take(b) { lost.append("b") }
        #expect(lost == ["a offline"]) // stopped before told
        slot.take(c)
        #expect(lost == ["a offline", "b"])
    }

    @Test func takingTheSlotAgainWithTheHolderCallsNothing() {
        let slot = SessionSlot()
        let a = client()
        a.start()
        var lost = 0
        slot.take(a) { lost += 1 }
        slot.take(a)
        slot.take(a) { lost += 10 }
        #expect(lost == 0)
        #expect(a.state.connection == .connecting)
        slot.take(client())
        #expect(lost == 1)
    }

    @Test func aReleasedHolderIsNeitherStoppedNorTold() {
        let slot = SessionSlot()
        let a = client()
        var lost = 0
        slot.take(a) { lost += 1 }
        a.start()
        slot.release(a)
        slot.take(client())
        #expect(lost == 0)
        #expect(a.state.connection == .connecting)
    }

    @Test func releasingAClientThatDoesNotHoldTheSlotChangesNothing() {
        let slot = SessionSlot()
        let a = client(), b = client()
        var lost = 0
        slot.take(a) { lost += 1 }
        slot.release(b)
        slot.take(b)
        #expect(lost == 1)
    }
}
