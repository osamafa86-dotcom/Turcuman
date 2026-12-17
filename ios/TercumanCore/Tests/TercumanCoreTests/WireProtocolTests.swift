import Foundation
import Testing
@testable import TercumanCore

private func sameJSON(_ a: String, _ b: String) throws -> Bool { try JSONValue(a) == JSONValue(b) }

/// The first server line of one type in one fixture file, decoded.
private func fixtureServer(_ type: String, in file: String) throws -> ServerMsg {
    let line = try #require(try Fixtures.allLines().first {
        $0.file == file && $0.dir == "s2c" && $0.msg != nil && (try? JSONValue($0.msg!))?["type"] == .string(type)
    })
    return try #require(Wire.decodeServer(line.msg!))
}

@Suite struct WireProtocolTests {
    @Test func everyServerLineOfEveryFixtureDecodes() throws {
        let lines = try Fixtures.allLines()
        #expect(Set(lines.map(\.file)).count == 7)
        for line in lines where line.dir == "s2c" && line.msg != nil { #expect(Wire.decodeServer(line.msg!) != nil, "\(line.msg!)") }
    }

    @Test func everyClientLineReencodesToTheSameJSON() throws {
        let clientLines = try Fixtures.allLines().filter { $0.dir == "c2s" }
        #expect(!clientLines.isEmpty)
        for line in clientLines {
            let msg = try #require(TestDecode.client(line.msg!))
            // The fixtures keep the two old names, which the engine still accepts; the app sends the new ones.
            let sent = line.msg!.replacingOccurrences(of: #""voice":"calm""#, with: #""voice":"man-calm""#)
                .replacingOccurrences(of: #""voice":"clear""#, with: #""voice":"woman-clear""#)
            #expect(try sameJSON(Wire.encodeClient(msg), sent), "\(line.msg!)")
        }
    }

    @Test func fixtureLinesDecodeToTheirValues() throws {
        #expect(try fixtureServer("partial", in: "rent-dialogue.jsonl") == .partial(id: "u1", who: .me, lang: .ar, text: "مرحبا،"))
        #expect(try fixtureServer("delta", in: "rent-dialogue.jsonl") == .delta(id: "u1", text: "Merhaba, ev hâlâ "))
        #expect(try fixtureServer("translated", in: "rent-dialogue.jsonl")
                == .translated(id: "u1", lang: .tr, text: "Merhaba, ev hâlâ kiralık mı?", flags: []))
        #expect(try fixtureServer("revised", in: "fix-a-word.jsonl") == .revised(id: "u1", text: "ممكن أشوفه اليوم بعد العصر؟", flags: []))
        #expect(try fixtureServer("unflagged", in: "keep-a-word.jsonl") == .unflagged(id: "u1"))
    }

    @Test func unknownTypeUnknownFieldMalformed() {
        #expect(Wire.decodeServer(#"{"type":"future","x":1}"#) == nil)
        #expect(Wire.decodeServer(#"{"type":"unflagged","id":"u1","extra":true}"#) == .unflagged(id: "u1"))
        #expect(Wire.decodeServer("{") == nil)
        #expect(Wire.decodeServer("[]") == nil)
        #expect(Wire.decodeServer(#"{"id":"u1"}"#) == nil)
    }

    @Test func voiceNamesOldAndNew() {
        #expect(Voice(name: "calm") == .manCalm)
        #expect(Voice(name: "clear") == .womanClear)
        #expect(Voice(name: "woman-calm") == .womanCalm)
        #expect(Voice(name: "loud") == nil)
    }

    @Test func helloCarriesEveryFieldOfTheSpec() throws {
        let json = Wire.encodeClient(.hello(mine: .ar, guest: .tr, mode: .auto, speak: true, voice: .manCalm, rate: 1))
        #expect(try sameJSON(json, #"{"type":"hello","v":1,"mine":"ar","guest":"tr","mode":"auto","speak":true,"voice":"man-calm","rate":1}"#))
    }

    @Test func configOmitsAbsentFieldsAndNeverWritesNull() throws {
        #expect(try sameJSON(Wire.encodeClient(.config(guest: .en)), #"{"type":"config","guest":"en"}"#))
        #expect(Wire.encodeClient(.config(guest: .en)).contains("null") == false)
        #expect(try sameJSON(Wire.encodeClient(.config()), #"{"type":"config"}"#))
        #expect(try sameJSON(Wire.encodeClient(.config(guest: .tr, mode: .ptt, speak: false, voice: .womanClear, rate: 0.85)),
                             #"{"type":"config","guest":"tr","mode":"ptt","speak":false,"voice":"woman-clear","rate":0.85}"#))
    }

    @Test func timingDecodesWithAndWithoutFirstAudioMs() {
        #expect(Wire.decodeServer(#"{"type":"timing","id":"u1","endpointMs":1200,"finalMs":1500,"firstTextMs":1900,"firstAudioMs":2400}"#)
                == .timing(id: "u1", endpointMs: 1200, finalMs: 1500, firstTextMs: 1900, firstAudioMs: 2400))
        #expect(Wire.decodeServer(#"{"type":"timing","id":"u2","endpointMs":10,"finalMs":20,"firstTextMs":30}"#)
                == .timing(id: "u2", endpointMs: 10, finalMs: 20, firstTextMs: 30, firstAudioMs: nil))
    }

    @Test func remainingClientMessagesEncodeToTheExactSpecJSON() throws {
        let cases: [(ClientMsg, String)] = [
            (.playback(id: "u1", state: .started), #"{"type":"playback","id":"u1","state":"started"}"#),
            (.playback(id: "u1", state: .ended), #"{"type":"playback","id":"u1","state":"ended"}"#),
            (.speak(id: "r1", text: "مرحبا", lang: .ar), #"{"type":"speak","id":"r1","text":"مرحبا","lang":"ar"}"#),
            (.fix(id: "u1", flag: 0, replacement: "قصر"), #"{"type":"fix","id":"u1","flag":0,"replacement":"قصر"}"#),
            (.keep(id: "u1", flag: 0), #"{"type":"keep","id":"u1","flag":0}"#),
            (.ptt(who: .guest, down: true), #"{"type":"ptt","who":"guest","down":true}"#),
            (.ptt(who: .me, down: false), #"{"type":"ptt","who":"me","down":false}"#),
            (.pause, #"{"type":"pause"}"#),
            (.resume, #"{"type":"resume"}"#),
            (.bye, #"{"type":"bye"}"#),
        ]
        for (msg, expected) in cases { #expect(try sameJSON(Wire.encodeClient(msg), expected), "\(expected)") }
    }

    @Test func serverMessagesDecodeToTheExpectedValues() {
        #expect(Wire.decodeServer(#"{"type":"ready","v":1,"session":"s1","maxSeconds":1800}"#) == .ready(v: 1, session: "s1", maxSeconds: 1800))
        #expect(Wire.decodeServer(#"{"type":"state","phase":"hearing","who":"me"}"#) == .state(phase: .hearing, who: .me))
        #expect(Wire.decodeServer(#"{"type":"state","phase":"idle"}"#) == .state(phase: .idle, who: nil))
        #expect(Wire.decodeServer(#"{"type":"final","id":"u1","who":"me","lang":"ar","text":"x","flags":[{"n":0,"start":1,"end":2}]}"#)
                == .final(id: "u1", who: .me, lang: .ar, text: "x", flags: [Flag(n: 0, start: 1, end: 2)]))
        #expect(Wire.decodeServer(#"{"type":"options","id":"u1","flag":0,"options":["a","b"]}"#) == .options(id: "u1", flag: 0, options: ["a", "b"]))
        #expect(Wire.decodeServer(#"{"type":"audio.start","id":"u1","sampleRate":24000}"#) == .audioStart(id: "u1", sampleRate: 24000))
        #expect(Wire.decodeServer(#"{"type":"audio.end","id":"u1"}"#) == .audioEnd(id: "u1"))
        #expect(Wire.decodeServer(#"{"type":"dropped","id":"u1","reason":"echo"}"#) == .dropped(id: "u1", reason: .echo))
        #expect(Wire.decodeServer(#"{"type":"error","code":"bad_message","message":"m","fatal":true}"#)
                == .error(code: "bad_message", message: "m", id: nil, fatal: true))
        #expect(Wire.decodeServer(#"{"type":"error","code":"tts_failed","message":"m","id":"u1","fatal":false}"#)
                == .error(code: "tts_failed", message: "m", id: "u1", fatal: false))
    }

    @Test func anUnknownErrorCodeDecodesWithTheCodeKept() {
        #expect(Wire.decodeServer(#"{"type":"error","code":"from_the_future","message":"m","fatal":true}"#)
                == .error(code: "from_the_future", message: "m", id: nil, fatal: true))
    }

    @Test func anUnknownEnumValueMakesTheMessageUndecodable() {
        #expect(Wire.decodeServer(#"{"type":"state","phase":"dancing"}"#) == nil)
        #expect(Wire.decodeServer(#"{"type":"partial","id":"u1","who":"me","lang":"de","text":"x"}"#) == nil)
        #expect(Wire.decodeServer(#"{"type":"dropped","id":"u1","reason":"cosmic"}"#) == nil)
    }

    @Test func optionsDecodeWithAnyNumberOfStrings() {
        #expect(Wire.decodeServer(#"{"type":"options","id":"u1","flag":0,"options":["a","b","c"]}"#)
                == .options(id: "u1", flag: 0, options: ["a", "b", "c"]))
        #expect(Wire.decodeServer(#"{"type":"options","id":"u1","flag":0,"options":["a","b"]}"#)
                == .options(id: "u1", flag: 0, options: ["a", "b"]))
        #expect(Wire.decodeServer(#"{"type":"options","id":"u1","flag":1,"options":[]}"#)
                == .options(id: "u1", flag: 1, options: []))
    }

    @Test func translatedAndRevisedDecodeNonEmptyFlagLists() {
        #expect(Wire.decodeServer(#"{"type":"translated","id":"u1","lang":"tr","text":"Bugün saraydan sonra görebilir miyim?","flags":[{"n":0,"start":6,"end":14},{"n":1,"start":21,"end":29}]}"#)
                == .translated(id: "u1", lang: .tr, text: "Bugün saraydan sonra görebilir miyim?",
                               flags: [Flag(n: 0, start: 6, end: 14), Flag(n: 1, start: 21, end: 29)]))
        #expect(Wire.decodeServer(#"{"type":"revised","id":"u1","text":"ممكن أشوفه اليوم بعد القصر؟","flags":[{"n":0,"start":21,"end":26},{"n":1,"start":6,"end":11}]}"#)
                == .revised(id: "u1", text: "ممكن أشوفه اليوم بعد القصر؟",
                            flags: [Flag(n: 0, start: 21, end: 26), Flag(n: 1, start: 6, end: 11)]))
    }

    @Test func substringOfAFlagNeverTraps() {
        let text = "ممكن أشوفه اليوم بعد القصر؟"
        #expect(text.substring(Flag(n: 0, start: 21, end: 26)) == "القصر")
        #expect("😀 saraydan".substring(Flag(n: 0, start: 3, end: 11)) == "saraydan")
        #expect("abcdefgh".substring(Flag(n: 0, start: 5, end: 3)) == nil)     // reversed
        #expect("abc".substring(Flag(n: 0, start: -1, end: 2)) == nil)         // negative start
        #expect("abc".substring(Flag(n: 0, start: 2, end: 9)) == nil)          // end past the text
        #expect("abc".substring(Flag(n: 0, start: 1, end: 1)) == "")           // empty flag
        #expect("abc".substring(Flag(n: 0, start: 3, end: 3)) == "")           // empty flag at the end
    }

    @Test func flagOffsetsAreUTF16() {
        let text = "ممكن أشوفه اليوم بعد القصر؟"
        #expect(text.substring(utf16: 21..<26) == "القصر")
        #expect("😀 saraydan".substring(utf16: 3..<11) == "saraydan")      // emoji is two UTF-16 units
        #expect("abc".substring(utf16: 2..<9) == nil)                       // out of range is nil, not a trap
        #expect("abc".substring(utf16: -1..<2) == nil)
        #expect("abc".substring(utf16: 3..<3) == "")
    }

    @Test func aFlagEdgeBetweenALetterAndItsCombiningMarkStaysThere() {
        let text = "e\u{301}x"   // e, combining acute, x
        #expect(text.substring(utf16: 0..<1)?.unicodeScalars.count == 1)
        #expect(text.substring(utf16: 1..<3)?.unicodeScalars.count == 2)
    }
}
