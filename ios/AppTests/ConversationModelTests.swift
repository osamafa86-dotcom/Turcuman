import Foundation
import Observation
import os
import Testing
@testable import Tercuman
import TercumanCore

// Server messages: `me` speaks Arabic, the guest Turkish. The texts only need to be distinct.
private func final(_ id: String, _ text: String, flags: String = "[]") -> String {
    #"{"type":"final","id":"\#(id)","who":"me","lang":"ar","text":"\#(text)","flags":\#(flags)}"#
}
private func translated(_ id: String, _ text: String) -> String {
    #"{"type":"translated","id":"\#(id)","lang":"tr","text":"\#(text)","flags":[]}"#
}
private func options(_ id: String, _ flag: Int, _ a: String, _ b: String) -> String {
    #"{"type":"options","id":"\#(id)","flag":\#(flag),"options":["\#(a)","\#(b)"]}"#
}

/// `ConversationModel` over a real `ConversationController` with fakes for the phone: the model shows what the
/// controller's `ui` says after every change, and each of its methods reaches the controller.
@MainActor
struct ConversationModelTests {
    let factory: TransportFactory
    let route: FakeRoute
    let mic: FakeMic
    let settings: MemorySettings
    let history: MemoryHistoryStore
    let hidden: HiddenLog
    let controller: ConversationController
    let model: ConversationModel

    init() throws {
        let strings = try AppContainer.bundledStrings()
        let scheduler = ClockScheduler()
        let factory = TransportFactory()
        let route = FakeRoute()
        let mic = FakeMic()
        let settings = MemorySettings()
        let history = MemoryHistoryStore()
        let hidden = HiddenLog()
        let controller = ConversationController(
            newSession: { hello, pair, initial in
                SessionClient(
                    newTransport: { factory.make("00000000-0000-4000-8000-000000000000") },
                    hello: hello, pair: pair, initial: initial, scheduler: scheduler
                )
            },
            slot: SessionSlot(), mic: mic, player: PCMPlayer(sink: FakeSink(), scheduler: scheduler), route: route,
            settings: settings, history: history, strings: strings, clock: { Date() }
        )
        model = ConversationModel(controller: controller, aroundHidden: { work in
            hidden.entries.append("begin")
            work()
            hidden.entries.append("end, last sent: \(factory.last?.types.last ?? "nothing")")
        })
        self.factory = factory
        self.route = route
        self.mic = mic
        self.settings = settings
        self.history = history
        self.hidden = hidden
        self.controller = controller
    }

    /// The model's fields as one `ConversationUi`.
    private var mirrored: ConversationUi {
        ConversationUi(
            owner: model.owner, guest: model.guest, ownerCaption: model.ownerCaption, guestCaption: model.guestCaption,
            seam: model.seam, speaker: model.speaker, pair: model.pair, mode: model.mode, handheld: model.handheld,
            canReplayForGuest: model.canReplayForGuest, fix: model.fix, ended: model.ended, canReplay: model.canReplay
        )
    }

    private func serve(_ texts: String...) throws {
        let t = try #require(factory.last)
        for text in texts { t.emit(.text(text)) }
    }

    private func online() throws {
        model.onVisible()
        try #require(factory.last).emit(.opened)
        try serve(readyText)
    }

    @Test func theModelStartsAsTheControllersUi() {
        #expect(mirrored == controller.ui)
        #expect(model.seam == .off)
        #expect(model.owner.isEmpty)
    }

    @Test func everyChangeOfTheControllersUiIsMirrored() throws {
        try online()
        #expect(mirrored == controller.ui)
        #expect(model.seam == .idle)
        #expect(model.canReplay)

        try serve(final("u1", "kitab qalam"), translated("u1", "kitap kalem"))
        #expect(mirrored == controller.ui)
        #expect(!model.owner.isEmpty)
        #expect(model.canReplayForGuest)

        model.toggleListening()
        #expect(mirrored == controller.ui)
        #expect(model.seam == .paused)

        try #require(factory.last).emit(.closed(code: 4401))
        #expect(mirrored == controller.ui)
        #expect(model.ended == .other)
        #expect(model.seam == .off)
    }

    @Test func aFieldIsWrittenOnlyWhenItsValueChanged() throws {
        try online()
        let seamChanged = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking({ _ = model.seam }, onChange: { seamChanged.withLock { $0 = true } })
        model.setHandheld(true) // changes `handheld` only
        #expect(model.handheld)
        #expect(!seamChanged.withLock { $0 })
        model.toggleListening() // pauses: the seam changes
        #expect(seamChanged.withLock { $0 })
    }

    @Test func onHiddenRunsInsideTheBackgroundTaskAndSendsPauseThere() throws {
        try online()
        #expect(route.acquired && mic.running)
        model.onHidden()
        #expect(hidden.entries == ["begin", "end, last sent: pause"])
        #expect(!route.acquired && !mic.running)
        #expect(mirrored == controller.ui)
        model.onVisible()
        #expect(route.acquired && mic.running)
        #expect(factory.last?.types.last == "resume")
    }

    @Test func theFixSheetIsForwardedBothWays() throws {
        try online()
        try serve(final("u1", "kitab qalam", flags: #"[{"n":0,"start":6,"end":11}]"#), options("u1", 0, "galam", "kalam"))
        model.openFix(id: "u1", flag: 0)
        #expect(model.fix == FixUi(id: "u1", flag: 0, heard: "qalam", options: ["galam", "kalam"]))
        model.dismissFix()
        #expect(model.fix == nil)
        model.openFix(id: "u1", flag: 0)
        model.chooseFix("kalam")
        #expect(model.fix == nil)
        #expect(factory.last?.texts.last == Wire.encodeClient(.fix(id: "u1", flag: 0, replacement: "kalam")))
        model.openFix(id: "u1", flag: 0)
        model.keepWord()
        #expect(model.fix == nil)
        #expect(factory.last?.texts.last == Wire.encodeClient(.keep(id: "u1", flag: 0)))
    }

    @Test func replayAndReplayForGuestAreForwarded() throws {
        try online()
        try serve(final("u1", "kitab qalam"), translated("u1", "kitap kalem"))
        model.replayForGuest()
        #expect(factory.last?.texts.last == Wire.encodeClient(.speak(id: "r1", text: "kitap kalem", lang: .tr)))
        model.replay(text: "kitab", lang: .ar)
        #expect(factory.last?.texts.last == Wire.encodeClient(.speak(id: "r2", text: "kitab", lang: .ar)))
    }

    @Test func talkIsForwardedInPushToTalkMode() throws {
        settings.update { $0.mode = .ptt }
        try online()
        #expect(model.mode == .ptt)
        model.talk(.guest, down: true)
        #expect(factory.last?.texts.last == Wire.encodeClient(.ptt(who: .guest, down: true)))
        model.talk(.guest, down: false)
        #expect(factory.last?.texts.last == Wire.encodeClient(.ptt(who: .guest, down: false)))
    }

    @Test func theGuestLanguageAndHandheldReachTheSettings() throws {
        try online()
        let first = try #require(factory.last)
        model.setGuestLanguage(.en)
        #expect(settings.current.guest == .en)
        #expect(model.pair == LanguagePair(mine: .ar, guest: .en))
        #expect(first.closed)
        #expect(factory.made.count == 2)
        model.setHandheld(true)
        #expect(settings.current.layoutHandheld)
        #expect(model.handheld)
    }

    @Test func continueSavedThroughConversationScreenShowsTheSavedLines() throws {
        let id = try history.save(
            id: nil, startedAt: Date(timeIntervalSince1970: 1_000_000), pair: LanguagePair(mine: .ar, guest: .en),
            exchanges: [SavedExchange(who: .me, source: "kitab", target: "book")]
        )
        let screen: any ConversationScreen = model
        screen.onVisible()
        screen.continueSaved(id: id)
        #expect(model.pair == LanguagePair(mine: .ar, guest: .en))
        #expect(model.owner.map(\.id) == ["h/1"])
        #expect(mirrored == controller.ui)
    }
}

/// Discarding the model shuts its controller down: the session says `bye` and closes, the audio is let go.
@MainActor
struct ConversationModelLifetimeTests {
    @Test func aDiscardedModelShutsItsControllerDown() throws {
        let factory = TransportFactory()
        let route = FakeRoute()
        let mic = FakeMic()
        let scheduler = ClockScheduler()
        var model: ConversationModel? = ConversationModel(
            controller: ConversationController(
                newSession: { hello, pair, initial in
                    SessionClient(
                        newTransport: { factory.make("00000000-0000-4000-8000-000000000000") },
                        hello: hello, pair: pair, initial: initial, scheduler: scheduler
                    )
                },
                slot: SessionSlot(), mic: mic, player: PCMPlayer(sink: FakeSink(), scheduler: scheduler), route: route,
                settings: MemorySettings(), history: MemoryHistoryStore(), strings: try AppContainer.bundledStrings(),
                clock: { Date() }
            ),
            aroundHidden: { $0() }
        )
        model?.onVisible()
        let t = try #require(factory.last)
        t.emit(.opened)
        t.emit(.text(readyText))
        #expect(route.acquired && mic.running)
        model = nil
        #expect(t.types.last == "bye")
        #expect(t.closed)
        #expect(!route.acquired && !mic.running)
    }

    @Test func theAppsBackgroundTaskRunsTheWorkAtOnce() {
        var ran = false
        ConversationModel.inBackgroundTask { ran = true }
        #expect(ran)
    }
}

/// What the test's `aroundHidden` saw.
@MainActor final class HiddenLog {
    var entries: [String] = []
}
