import Testing
@testable import TercumanCore

@Suite struct ReducerTests {
    let pair = LanguagePair(mine: .ar, guest: .tr)
    let flag = Flag(n: 0, start: 0, end: 3)

    func run(_ msgs: [ServerMsg], from: ConversationState = ConversationState(), pair: LanguagePair? = nil) -> ConversationState {
        let p = pair ?? self.pair
        return msgs.reduce(from) { reduce($0, $1, pair: p) }
    }

    func byId(_ s: ConversationState, _ id: String) throws -> Utterance {
        let found = s.utterances.filter { $0.id == id }
        try #require(found.count == 1)
        return found[0]
    }

    var translatedMe: [ServerMsg] {
        [
            .ready(v: 1, session: "s", maxSeconds: 1800),
            .state(phase: .translating, who: .me),
            .partial(id: "u1", who: .me, lang: .ar, text: "x"),
            .final(id: "u1", who: .me, lang: .ar, text: "كلمة", flags: [flag]),
            .delta(id: "u1", text: "söz"),
            .translated(id: "u1", lang: .tr, text: "söz", flags: [flag]),
            .options(id: "u1", flag: 0, options: ["a", "b"]),
            .partial(id: "u2", who: .guest, lang: .tr, text: "Evet"),
        ]
    }

    @Test func revisedClearsTheTranslationAndStopsNothingElse() throws {
        let before = run(translatedMe + [.audioStart(id: "u1", sampleRate: 24000)])
        #expect(before.playing == "u1")
        let after = reduce(before, .revised(id: "u1", text: "كلمات", flags: [Flag(n: 1, start: 0, end: 5)]), pair: pair)

        let u = try byId(after, "u1")
        #expect(u.target == "")
        #expect(u.targetFlags.isEmpty)
        #expect(u.options.isEmpty)
        #expect(u.translated == false)
        #expect(u.failed == nil)
        #expect(u.source == "كلمات")
        #expect(u.sourceFlags == [Flag(n: 1, start: 0, end: 5)])

        // nothing else moves: the other utterance, phase, who, connection and playing are as before
        #expect(try byId(before, "u2") == byId(after, "u2"))
        var a = after, b = before
        a.utterances = []; b.utterances = []
        #expect(a == b)
        #expect(after.playing == "u1")
        var expected = try byId(before, "u1")
        expected.source = u.source; expected.sourceFlags = u.sourceFlags; expected.target = ""
        expected.targetFlags = []; expected.options = [:]; expected.translated = false; expected.failed = nil
        #expect(u == expected)
    }

    @Test func revisedClearsAnEarlierFailure() throws {
        let s = run(translatedMe + [.error(code: "translation_failed", message: "m", id: "u1", fatal: false),
                                    .revised(id: "u1", text: "y", flags: [])])
        #expect(try byId(s, "u1").failed == nil)
    }

    @Test func deltaForAnUnknownIdIsIgnored() {
        let before = run(translatedMe)
        #expect(reduce(before, .delta(id: "nope", text: "x"), pair: pair) == before)
    }

    @Test func messagesForAnUnknownIdAreIgnoredExceptPartialAndFinal() {
        let before = run([.ready(v: 1, session: "s", maxSeconds: 1)])
        let ignored: [ServerMsg] = [
            .translated(id: "z", lang: .tr, text: "t", flags: []), .options(id: "z", flag: 0, options: ["a"]),
            .revised(id: "z", text: "t", flags: []), .unflagged(id: "z"), .dropped(id: "z", reason: .echo),
            .error(code: "translation_failed", message: "m", id: "z", fatal: false),
            .delta(id: "z", text: "d"),
        ]
        for m in ignored { #expect(reduce(before, m, pair: pair) == before, "\(m)") }
        #expect(reduce(before, .final(id: "z", who: .me, lang: .ar, text: "t", flags: []), pair: pair).utterances.count == 1)
        #expect(reduce(before, .partial(id: "z", who: .me, lang: .ar, text: "t"), pair: pair).utterances.count == 1)
    }

    @Test func fatalErrorSetsOfflineNonFatalMarksTheUtterance() throws {
        let online = run(translatedMe)
        #expect(online.connection == .online)

        let fatal = reduce(online, .error(code: "server_busy", message: "m", id: nil, fatal: true), pair: pair)
        #expect(fatal.connection == .offline)
        #expect(fatal.utterances == online.utterances)

        let marked = reduce(online, .error(code: "tts_failed", message: "m", id: "u1", fatal: false), pair: pair)
        #expect(try byId(marked, "u1").failed == "tts_failed")
        #expect(marked.connection == .online)
        #expect(try byId(marked, "u2").failed == nil)

        let both = reduce(online, .error(code: "x", message: "m", id: "u2", fatal: true), pair: pair)
        #expect(both.connection == .offline)
        #expect(try byId(both, "u2").failed == "x")

        let noId = reduce(online, .error(code: "x", message: "m", id: nil, fatal: false), pair: pair)
        #expect(noId == online)
    }

    @Test func targetLangIsTheOtherLanguageOfThePair() throws {
        let s = run([.partial(id: "a", who: .guest, lang: .tr, text: "x"), .partial(id: "b", who: .me, lang: .ar, text: "y")])
        #expect(try byId(s, "a").targetLang == .ar)
        #expect(try byId(s, "b").targetLang == .tr)
        let en = run([.partial(id: "a", who: .guest, lang: .en, text: "x"), .partial(id: "b", who: .me, lang: .ar, text: "y")],
                     pair: LanguagePair(mine: .ar, guest: .en))
        #expect(try byId(en, "a").targetLang == .ar)
        #expect(try byId(en, "b").targetLang == .en)
    }

    @Test func aLaterPartialThatReAttributesTheUtteranceRecomputesTargetLang() throws {
        let s = run([.partial(id: "u1", who: .me, lang: .ar, text: "x"), .partial(id: "u1", who: .guest, lang: .tr, text: "y")])
        let u = try byId(s, "u1")
        #expect(u.who == .guest)
        #expect(u.sourceLang == .tr)
        #expect(u.targetLang == .ar)
    }

    @Test func aFinalThatReAttributesTheUtteranceRecomputesTargetLang() throws {
        let s = run([.partial(id: "u1", who: .me, lang: .ar, text: "x"), .final(id: "u1", who: .guest, lang: .tr, text: "y", flags: [])])
        let u = try byId(s, "u1")
        #expect(u.who == .guest)
        #expect(u.sourceLang == .tr)
        #expect(u.targetLang == .ar)
    }

    @Test func partialCreatesAtTheEndAndFinalAddsFlags() throws {
        let s = run([
            .partial(id: "a", who: .me, lang: .ar, text: "x"),
            .partial(id: "b", who: .guest, lang: .tr, text: "y"),
            .partial(id: "a", who: .me, lang: .ar, text: "xx"),
            .final(id: "a", who: .me, lang: .ar, text: "xxx", flags: [flag]),
        ])
        #expect(s.utterances.map(\.id) == ["a", "b"])
        #expect(try byId(s, "a").source == "xxx")
        #expect(try byId(s, "a").sourceFlags == [flag])
        #expect(try byId(s, "a").final)
        #expect(try byId(s, "b").final == false)
    }

    @Test func partialAfterFinalOnTheSameIdReopensTheLineAndKeepsItsFlags() throws {
        let s = run([
            .final(id: "a", who: .me, lang: .ar, text: "xxx", flags: [flag]),
            .partial(id: "a", who: .me, lang: .ar, text: "xxxx"),
        ])
        let u = try byId(s, "a")
        #expect(s.utterances.count == 1)
        #expect(u.final == false)
        #expect(u.source == "xxxx")
        #expect(u.sourceFlags == [flag])
    }

    @Test func unflaggedDroppedAudioAndState() throws {
        let s = run(translatedMe + [.unflagged(id: "u1")])
        let u1 = try byId(s, "u1")
        #expect(u1.sourceFlags.isEmpty && u1.targetFlags.isEmpty && u1.options.isEmpty)
        #expect(u1.target == "söz")

        let d = reduce(s, .dropped(id: "u2", reason: .noise), pair: pair)
        #expect(d.utterances.map(\.id) == ["u1"])

        let p = reduce(d, .audioStart(id: "u1", sampleRate: 24000), pair: pair)
        #expect(p.playing == "u1")
        #expect(reduce(p, .audioEnd(id: "u1"), pair: pair).playing == nil)

        let idle = reduce(p, .state(phase: .idle, who: nil), pair: pair)
        #expect(idle.phase == .idle)
        #expect(idle.who == nil)
        #expect(reduce(p, .timing(id: "u1", endpointMs: 1, finalMs: 2, firstTextMs: 3, firstAudioMs: nil), pair: pair) == p)
    }

    @Test func droppedForTheIdThatIsPlayingRemovesTheLineAndLeavesPlaying() {
        let before = run(translatedMe + [.audioStart(id: "u1", sampleRate: 24000)])
        let after = reduce(before, .dropped(id: "u1", reason: .echo), pair: pair)
        #expect(after.utterances.map(\.id) == ["u2"])
        #expect(after.playing == "u1")
    }

    @Test func optionsAreStoredPerFlag() throws {
        let s = run([.partial(id: "a", who: .me, lang: .ar, text: "x"), .options(id: "a", flag: 1, options: ["p"]),
                     .options(id: "a", flag: 0, options: ["q", "r"])])
        #expect(try byId(s, "a").options == [1: ["p"], 0: ["q", "r"]])
    }

    @Test func snapshotJsonHasSortedKeysStringOptionKeysAndExplicitNulls() throws {
        let s = run([.ready(v: 1, session: "s", maxSeconds: 1), .partial(id: "a", who: .me, lang: .ar, text: "x"),
                     .options(id: "a", flag: 2, options: ["p"])])
        let json = s.snapshotJSON()
        let c = try #require(json.range(of: "\"connection\""))
        let ph = try #require(json.range(of: "\"phase\""))
        let pl = try #require(json.range(of: "\"playing\""))
        #expect(c.lowerBound < ph.lowerBound && ph.lowerBound < pl.lowerBound, "\(json)")
        #expect(json.contains("\"options\":{\"2\":[\"p\"]}"), "\(json)")
        #expect(json.contains("\"who\":null") && json.contains("\"playing\":null") && json.contains("\"failed\":null"), "\(json)")
        #expect(json.contains("\"sourceFlags\":[]"))
        #expect(ConversationState().snapshotJSON().contains("\"utterances\":[]"))
        let withFlag = run([.final(id: "a", who: .me, lang: .ar, text: "xxx", flags: [Flag(n: 1, start: 0, end: 3)])]).snapshotJSON()
        #expect(withFlag.contains("\"sourceFlags\":[{\"end\":3,\"n\":1,\"start\":0}]"), "\(withFlag)")
    }

    @Test func snapshotJsonEscapesQuotesAndControlCharacters() throws {
        let s = run([.partial(id: "a", who: .me, lang: .ar, text: "q\"\\/\n\u{1}é")])
        let v = try JSONValue(s.snapshotJSON())
        guard case .array(let us)? = v["utterances"], case .string(let t)? = us.first?["source"] else {
            Issue.record("no source"); return
        }
        #expect(t == "q\"\\/\n\u{1}é")
    }
}
