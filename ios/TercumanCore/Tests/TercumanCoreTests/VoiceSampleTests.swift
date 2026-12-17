import Foundation
import Testing
@testable import TercumanCore

private let ready = #"{"type":"ready","v":1,"session":"s","maxSeconds":1800}"#
private func audioStart(_ id: String) -> String { #"{"type":"audio.start","id":"\#(id)","sampleRate":24000}"# }

/// A connection that records what is sent and delivers the events the test chooses.
@MainActor private final class SampleTransport: Transport {
    private var onEvent: (@MainActor (TransportEvent) -> Void)?
    private(set) var texts: [String] = []
    private(set) var closed = false

    func open(onEvent: @escaping @MainActor (TransportEvent) -> Void) {
        self.onEvent = onEvent
        onEvent(.opened)
    }

    func send(text: String) -> Bool {
        texts.append(text)
        return true
    }

    func send(binary: Data) -> Bool { true }
    func close() { closed = true }
    func emit(_ event: TransportEvent) { onEvent?(event) }

    var sent: [ClientMsg] { texts.compactMap(TestDecode.client) }
}

/// One voice sample with fakes for everything around it, on virtual time.
@MainActor private final class Rig {
    let scheduler = ManualScheduler()
    let player = FakePlayer()
    let route = FakeRoute()
    let settings: MemorySettings
    let slot = SessionSlot()
    private(set) var transports: [SampleTransport] = []
    private(set) var sample: VoiceSample!

    init(guest: Lang = .tr, settings: Settings = Settings()) {
        self.settings = MemorySettings(settings)
        sample = VoiceSample(
            guest: guest, mineText: "A", guestText: "T",
            newSession: { [unowned self] hello, pair, initial in
                SessionClient(
                    newTransport: { [unowned self] in
                        let t = SampleTransport()
                        transports.append(t)
                        return t
                    },
                    hello: hello, pair: pair, initial: initial, scheduler: scheduler, jitter: { 1.0 }
                )
            },
            slot: slot, player: player, route: route, settings: self.settings, scheduler: scheduler
        )
    }

    var last: SampleTransport { transports.last! }

    func serve(_ json: String...) { json.forEach { last.emit(.text($0)) } }

    var speaks: [ClientMsg] { last.sent.filter { if case .speak = $0 { true } else { false } } }
}

@MainActor @Suite struct VoiceSampleTests {
    @Test func playsTheGuestLanguageThenArabic() {
        let rig = Rig(settings: Settings(voice: .womanClear, rate: 1.15))
        rig.sample.play()
        rig.serve(ready)
        #expect(rig.last.sent.first == .hello(mine: .ar, guest: .tr, mode: .ptt, speak: true, voice: .womanClear, rate: 1.15))
        #expect(rig.speaks == [.speak(id: "r1", text: "T", lang: .tr)])
        rig.player.report(.started("r1"))
        rig.player.report(.ended("r1"))
        #expect(rig.speaks.last == .speak(id: "r2", text: "A", lang: .ar))
    }

    @Test func sampleUsesTheGuestLanguageAsSet() {
        let rig = Rig(guest: .en)
        rig.sample.play()
        rig.serve(ready)
        #expect(rig.speaks.first == .speak(id: "r1", text: "T", lang: .en))
    }

    @Test func playAgainReplacesTheSampleWithTheNewVoice() {
        let rig = Rig()
        rig.sample.play()
        rig.serve(ready)
        rig.player.report(.started("r1"))
        let first = rig.last
        let stops = rig.player.stopAlls
        rig.settings.update { $0.voice = .manCalm }
        rig.sample.play()
        #expect(first.closed)
        #expect(rig.player.handled.contains(.stop(id: "r1")) || rig.player.stopAlls > stops)
        #expect(rig.transports.count == 2)
        #expect(rig.last.sent.first == .hello(mine: .ar, guest: .tr, mode: .ptt, speak: true, voice: .manCalm, rate: 1.0))
        // The first sample's late audio and its second half go nowhere.
        let handled = rig.player.handled.count
        first.emit(.text(audioStart("r1")))
        #expect(rig.player.handled.count == handled)
        #expect(first.sent.filter { if case .speak = $0 { true } else { false } }.count == 1)
    }

    @Test func shutDownSilencesAndCloses() {
        let rig = Rig()
        rig.sample.play()
        rig.serve(ready)
        rig.player.report(.started("r1"))
        rig.sample.shutDown()
        #expect(rig.last.closed)
        let stops = rig.player.stopAlls
        let releases = rig.route.releases
        rig.sample.shutDown()
        #expect(rig.transports.count == 1)
        #expect(rig.player.stopAlls == stops)
        #expect(rig.route.releases == releases)
        #expect(rig.speaks.count == 1)
    }
}
