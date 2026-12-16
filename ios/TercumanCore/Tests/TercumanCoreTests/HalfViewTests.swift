import Foundation
import Testing
@testable import TercumanCore

@Suite struct HalfViewTests {
    let pair = LanguagePair(mine: .ar, guest: .tr)
    let en = LanguagePair(mine: .ar, guest: .en)
    let strings: Strings
    let dialogue: ConversationState

    init() throws {
        strings = try Strings(json: Data(contentsOf: repoRoot.appending(path: "design/strings.json")))
        dialogue = try Self.replay("rent-dialogue")
    }

    /// Replays the server lines of a fixture; stops before the first message for which `stop` holds.
    static func replay(_ name: String, pair: LanguagePair = LanguagePair(mine: .ar, guest: .tr),
                       stopBefore stop: (ServerMsg) -> Bool = { _ in false }) throws -> ConversationState {
        var state = ConversationState()
        for line in try Fixtures.lines(name) where line.dir == "s2c" {
            guard let json = line.msg, let msg = Wire.decodeServer(json) else { continue }
            if stop(msg) { break }
            state = reduce(state, msg, pair: pair)
        }
        return state
    }

    // MARK: lines

    @Test func ownerHalfShowsArabicForBothSpeakersGuestHalfShowsTurkish() {
        #expect(halfLines(dialogue, side: .owner).map(\.text) == [
            "مرحبا، البيت لسّا للإيجار؟", "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر.",
            "ممكن أشوفه اليوم بعد العصر؟", "طبعاً، هل الساعة الخامسة مناسبة لك؟",
        ])
        #expect(halfLines(dialogue, side: .guest).last?.text == "Tabii, beşte olur mu?")
        #expect(halfLines(dialogue, side: .guest).map(\.role) == [.me, .guest, .me, .guest])
        #expect(halfLines(dialogue, side: .owner).map(\.lang) == [.ar, .ar, .ar, .ar])
        #expect(halfLines(dialogue, side: .guest).map(\.lang) == [.tr, .tr, .tr, .tr])
        #expect(halfLines(dialogue, side: .owner).map(\.id) == ["u1", "u2", "u3", "u4"])
    }

    @Test func levelsNewestLiveTwoBeforeRecentTheRestOld() {
        #expect(halfLines(dialogue, side: .owner).map(\.level) == [.old, .recent, .recent, .live])
    }

    @Test func aSingleLineIsLiveAndAnEmptyStateHasNoLines() {
        #expect(halfLines(ConversationState(), side: .owner).isEmpty)
        var one = dialogue
        one.utterances = Array(dialogue.utterances.prefix(1))
        #expect(halfLines(one, side: .guest).map(\.level) == [.live])
    }

    @Test func aLineWithNoTextYetIsNotShownOnThatHalf() throws {
        let partial = try Self.replay("rent-dialogue") { if case .final(let id, _, _, _, _) = $0 { id == "u1" } else { false } }
        let pending = try #require(partial.utterances.first)
        #expect(partial.utterances.count == 1)
        #expect(!pending.source.isEmpty && pending.target.isEmpty && !pending.final)
        #expect(halfLines(partial, side: .owner).map(\.text) == [pending.source])
        #expect(halfLines(partial, side: .guest).isEmpty)

        var more = partial
        more.utterances.append(dialogue.utterances[1])
        let others = halfLines(more, side: .owner)
        #expect(others.count == 2)
        #expect(others.map(\.level) == [.recent, .live])
    }

    @Test func levelsAreCountedOverTheLinesShownOnThatHalf() {
        var s = dialogue
        // u4 is a guest utterance: the owner half shows its target, which is empty, so it is hidden there.
        s.utterances[3].target = ""
        s.utterances[3].targetFlags = []
        #expect(halfLines(s, side: .owner).map(\.id) == ["u1", "u2", "u3"])
        #expect(halfLines(s, side: .owner).map(\.level) == [.recent, .recent, .live])
        #expect(halfLines(s, side: .guest).map(\.id) == ["u1", "u2", "u3", "u4"])
    }

    @Test func flagsFollowTheSideSourceFlagsForTheSpeakersHalfTargetFlagsForTheOther() throws {
        let s = try Self.replay("fix-a-word") { if case .revised = $0 { true } else { false } }
        let u = try #require(s.utterances.first)
        #expect(s.utterances.count == 1)
        #expect(u.who == .me)
        let owner = try #require(halfLines(s, side: .owner).first)
        let guest = try #require(halfLines(s, side: .guest).first)
        #expect(owner.flags == [Flag(n: 0, start: 21, end: 26)])
        #expect(owner.flags == u.sourceFlags)
        #expect(guest.flags == [Flag(n: 0, start: 6, end: 14)])
        #expect(guest.flags == u.targetFlags)
    }

    @Test func aFailedUtteranceIsMarkedFailed() {
        var s = dialogue
        s.utterances[1].failed = "translate_failed"
        #expect(halfLines(s, side: .owner).map(\.failed) == [false, true, false, false])
    }

    // MARK: captions

    func cap(_ phase: Phase, _ who: Who?, _ side: Side, pair: LanguagePair? = nil,
             connection: Connection = .online, ended: EndReason? = nil) -> Caption? {
        statusCaption(ConversationState(connection: connection, phase: phase, who: who), side: side,
                      pair: pair ?? self.pair, strings: strings, ended: ended)
    }

    @Test func captions() {
        #expect(cap(.idle, nil, .owner) == Caption(title: "تكلّم متى شئت", body: "أترجم كلامك إلى التركية فور سماعه.", kind: .idle))
        #expect(cap(.idle, nil, .guest) == Caption(title: "İstediğiniz zaman konuşun", body: "Söylediklerinizi anında Arapçaya çeviririm.", kind: .idle))
        #expect(cap(.hearing, .me, .owner) == Caption(title: "أسمعك…", kind: .listening))
        #expect(cap(.hearing, .me, .guest) == Caption(title: "Çeviriyorum…", kind: .translating))
        #expect(cap(.hearing, .guest, .guest) == Caption(title: "Dinliyorum…", kind: .listening))
        #expect(cap(.hearing, .guest, .owner) == Caption(title: "أترجم…", kind: .translating))
        #expect(cap(.translating, .me, .owner) == Caption(title: "أترجم…", kind: .translating))
        #expect(cap(.translating, .guest, .guest) == Caption(title: "Çeviriyorum…", kind: .translating))
        #expect(cap(.speaking, .me, .owner) == Caption(title: "أقرأ الترجمة…", kind: .reading))
        #expect(cap(.speaking, .me, .guest) == nil)
        #expect(cap(.speaking, .guest, .guest) == Caption(title: "Çeviriyi okuyorum…", kind: .reading))
        #expect(cap(.speaking, .guest, .owner) == nil)
        #expect(cap(.paused, nil, .owner) == Caption(title: "متوقف مؤقتاً", kind: .paused))
        #expect(cap(.paused, nil, .guest) == Caption(title: "Duraklatıldı", kind: .paused))
    }

    @Test func phaseCaptionWhileConnecting() {
        #expect(cap(.idle, nil, .owner, connection: .connecting)?.kind == .idle)
        #expect(cap(.hearing, .me, .owner, connection: .connecting) == Caption(title: "أسمعك…", kind: .listening))
        #expect(cap(.hearing, .guest, .guest, connection: .connecting) == Caption(title: "Dinliyorum…", kind: .listening))
    }

    @Test func noWhoGivesNoCaptionWhereTheWhoDecides() {
        #expect(cap(.hearing, nil, .owner) == nil)
        #expect(cap(.hearing, nil, .guest) == nil)
        #expect(cap(.speaking, nil, .owner) == nil)
        #expect(cap(.speaking, nil, .guest) == nil)
        // translating and paused do not look at who
        #expect(cap(.translating, nil, .owner) == Caption(title: "أترجم…", kind: .translating))
        #expect(cap(.translating, nil, .guest) == Caption(title: "Çeviriyorum…", kind: .translating))
        #expect(cap(.paused, nil, .guest)?.kind == .paused)
    }

    @Test func everyCaptionNamesTheKeyOfItsTitle() {
        for p in [pair, en] {
            for c in [Connection.connecting, .online, .reconnecting, .offline] {
                for phase in [Phase.idle, .hearing, .translating, .speaking, .paused] {
                    for who in [nil, Who.me, .guest] {
                        for ended in [nil, EndReason.other, .limit] {
                            for side in [Side.owner, .guest] {
                                guard let caption = cap(phase, who, side, pair: p, connection: c, ended: ended) else { continue }
                                let lang = side == .owner ? p.mine : p.guest
                                guard let kind = caption.kind else { Issue.record("no kind: \(caption)"); continue }
                                #expect(caption.title == strings.get(kind.key, lang))
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func offlineCaptionWinsOverThePhase() {
        for c in [Connection.reconnecting, .offline] {
            for phase in [Phase.idle, .hearing, .paused, .speaking] {
                #expect(cap(phase, .me, .owner, connection: c) == Caption(title: "لا يوجد اتصال. أحاول من جديد…", kind: .offline))
                #expect(cap(phase, .me, .guest, connection: c) == Caption(title: "Bağlantı yok. Yeniden deniyorum…", kind: .offline))
            }
        }
    }

    @Test func guestEnglishUsesTheEnglishStrings() {
        #expect(cap(.hearing, .guest, .guest, pair: en) == Caption(title: "Listening…", kind: .listening))
        #expect(cap(.idle, nil, .guest, pair: en) == Caption(title: "Speak whenever you like", body: "I translate what you say into Arabic as you speak.", kind: .idle))
        #expect(cap(.idle, nil, .owner, pair: en) == Caption(title: "تكلّم متى شئت", body: "أترجم كلامك إلى الإنجليزية فور سماعه.", kind: .idle))
        #expect(cap(.idle, nil, .guest, pair: en, connection: .reconnecting) == Caption(title: "No connection. Trying again…", kind: .offline))
    }

    @Test func pausedAndOfflineForAnEnglishGuest() {
        #expect(cap(.paused, nil, .guest, pair: en)?.kind == .paused)
        #expect(cap(.paused, nil, .guest, pair: en)?.title == strings.get("status.paused", .en))
        #expect(cap(.paused, nil, .owner, pair: en) == Caption(title: "متوقف مؤقتاً", kind: .paused))
        #expect(cap(.speaking, .guest, .guest, pair: en)?.title == strings.get("status.reading", .en))
        for c in [Connection.reconnecting, .offline] {
            #expect(cap(.hearing, .me, .guest, pair: en, connection: c) == Caption(title: "No connection. Trying again…", kind: .offline))
            #expect(cap(.hearing, .me, .owner, pair: en, connection: c) == Caption(title: "لا يوجد اتصال. أحاول من جديد…", kind: .offline))
        }
    }

    @Test func endedConnectionShowsEndedOrLimitOnBothHalvesInEachHalfsLanguage() {
        for c in [Connection.offline, .reconnecting] {
            #expect(cap(.idle, nil, .owner, connection: c, ended: .other) == Caption(title: "انقطع الاتصال. المس للمحاولة من جديد.", kind: .ended))
            #expect(cap(.idle, nil, .guest, connection: c, ended: .other) == Caption(title: "Bağlantı kesildi. Yeniden denemek için dokunun.", kind: .ended))
            #expect(cap(.hearing, .me, .owner, connection: c, ended: .limit) == Caption(title: "انتهى وقت الترجمة المتاح لهذا اليوم.", kind: .limit))
            #expect(cap(.hearing, .me, .guest, connection: c, ended: .limit) == Caption(title: "Bugünkü çeviri süresi doldu.", kind: .limit))
        }
        #expect(cap(.idle, nil, .guest, pair: en, connection: .offline, ended: .other) == Caption(title: "Disconnected. Tap to try again.", kind: .ended))
        #expect(cap(.idle, nil, .guest, pair: en, connection: .offline, ended: .limit) == Caption(title: "Today's translation time is used up.", kind: .limit))
        #expect(cap(.idle, nil, .owner, pair: en, connection: .offline, ended: .limit) == Caption(title: "انتهى وقت الترجمة المتاح لهذا اليوم.", kind: .limit))
    }

    @Test func endedWinsOverThePhaseWhileOnlineOrConnectingToo() {
        // The Kotlin checks `ended` first, before the connection and the phase.
        for c in [Connection.online, .connecting] {
            for phase in [Phase.idle, .hearing, .speaking, .paused] {
                #expect(cap(phase, .me, .owner, connection: c, ended: .other)?.kind == .ended)
                #expect(cap(phase, .guest, .guest, connection: c, ended: .limit)?.kind == .limit)
            }
        }
        // a speaking half that would show nothing still shows the end
        #expect(cap(.speaking, .guest, .owner, ended: .other) == Caption(title: "انقطع الاتصال. المس للمحاولة من جديد.", kind: .ended))
    }

    @Test func endedForAnEnglishGuestOnBothSides() {
        #expect(cap(.idle, nil, .guest, pair: en, ended: .other)?.title == "Disconnected. Tap to try again.")
        #expect(cap(.idle, nil, .owner, pair: en, ended: .other)?.title == "انقطع الاتصال. المس للمحاولة من جديد.")
    }

    @Test func endedForATurkishGuestOnBothSides() {
        let owner = cap(.idle, nil, .owner, ended: .limit)
        let guest = cap(.idle, nil, .guest, ended: .limit)
        #expect(owner == Caption(title: "انتهى وقت الترجمة المتاح لهذا اليوم.", kind: .limit))
        #expect(guest == Caption(title: "Bugünkü çeviri süresi doldu.", kind: .limit))
    }
}
