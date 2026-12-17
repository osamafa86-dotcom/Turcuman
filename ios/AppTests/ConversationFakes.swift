import Foundation
@testable import Tercuman
import TercumanCore

// Fakes for what touches the phone, for the hosted tests of the model and the container. They keep the core's
// contracts as the core's own test fakes do.

/// A connection the test drives: it records the frames sent and whether it was closed.
@MainActor final class FakeTransport: Transport {
    let installId: String
    private(set) var texts: [String] = []
    private(set) var closed = false
    private var onEvent: (@MainActor (TransportEvent) -> Void)?

    init(installId: String) {
        self.installId = installId
    }

    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        self.onEvent = onEvent
    }

    func send(text: String) -> Bool {
        guard !closed else { return false }
        texts.append(text)
        return true
    }

    func send(binary: Data) -> Bool { !closed }

    func close() { closed = true }

    func emit(_ event: TransportEvent) { onEvent?(event) }

    /// The `type` of each text sent.
    var types: [String] {
        texts.compactMap { text in
            (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])?["type"] as? String
        }
    }
}

/// Makes `FakeTransport`s and keeps them, newest last.
@MainActor final class TransportFactory {
    private(set) var made: [FakeTransport] = []

    func make(_ installId: String) -> any Transport {
        let t = FakeTransport(installId: installId)
        made.append(t)
        return t
    }

    var last: FakeTransport? { made.last }
}

@MainActor final class FakeMic: Mic {
    var onStopped: (@MainActor () -> Void)?
    private(set) var running = false

    func start(onFrame: @escaping @MainActor (Data) -> Void) -> Bool {
        running = true
        return true
    }

    func stop() { running = false }
}

@MainActor final class FakeSink: PCMSink {
    private(set) var canPlay = false
    func open(sampleRate: Int) { canPlay = true }
    func write(_ pcm: Data) {}
    func framesPlayed() -> Int64 { 0 }
    func flush() {}
    func release() { canPlay = false }
}

@MainActor final class FakeRoute: AudioRoute {
    var onInterruption: (@MainActor (AudioInterruption) -> Void)?
    private(set) var acquired = false

    func acquire() -> Bool {
        acquired = true
        return true
    }

    func release() { acquired = false }
}

/// A fresh `UserDefaults` suite, removed again by `remove()`.
@MainActor final class ScratchDefaults {
    let name = "tercuman.tests.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: name)!
    }

    func remove() {
        defaults.removePersistentDomain(forName: name)
    }
}

/// The server's `ready`.
let readyText = #"{"type":"ready","v":1,"session":"s","maxSeconds":1800}"#
