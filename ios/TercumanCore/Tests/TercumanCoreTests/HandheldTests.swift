import Foundation
import Testing
@testable import TercumanCore

@Suite struct HandheldTests {
    private func line(_ id: String, _ role: Who, _ lang: Lang, _ text: String, flags: [Flag] = []) -> Line {
        Line(id: id, role: role, lang: lang, text: text, flags: flags, level: .recent, failed: false)
    }

    // MARK: exchanges

    @Test func eachUtteranceIsOneExchangeWithTheArabicAsItsHeadline() throws {
        let dialogue = try HalfViewTests.replay("rent-dialogue")
        let exchanges = handheldExchanges(
            owner: halfLines(dialogue, side: .owner), guest: halfLines(dialogue, side: .guest))
        #expect(exchanges.map(\.id) == ["u1", "u2", "u3", "u4"])
        #expect(exchanges.map(\.role) == [.me, .guest, .me, .guest])
        #expect(exchanges.map(\.headline.lang) == [.ar, .ar, .ar, .ar])
        #expect(exchanges.map { $0.translation?.lang } == [.tr, .tr, .tr, .tr])
        #expect(exchanges[0].headline.text == "مرحبا، البيت لسّا للإيجار؟")
        #expect(exchanges[0].translation?.text == "Merhaba, ev hâlâ kiralık mı?")
        // The owner's sentence replays its Turkish; the guest's its Arabic.
        #expect(exchanges[0].replayTarget?.text == "Merhaba, ev hâlâ kiralık mı?")
        #expect(exchanges[1].replayTarget?.lang == .ar)
        #expect(exchanges.map(\.fixable) == [true, false, true, false])
    }

    @Test func aLineOnOneHalfOnlyKeepsItsPlaceAndIsTheHeadlineAlone() {
        // u2: a guest's sentence on the guest half only (its Arabic not there), between two shared ones; u4: the
        // owner's newest sentence, not translated yet.
        let owner = [line("u1", .me, .ar, "a1"), line("u3", .guest, .ar, "a3"), line("u4", .me, .ar, "a4")]
        let guest = [line("u1", .me, .tr, "t1"), line("u2", .guest, .tr, "t2"), line("u3", .guest, .tr, "t3")]
        let exchanges = handheldExchanges(owner: owner, guest: guest)
        #expect(exchanges.map(\.id) == ["u1", "u2", "u3", "u4"])
        #expect(exchanges[1].headline.text == "t2")
        #expect(exchanges[1].translation == nil)
        #expect(exchanges[1].replayTarget == nil)
        #expect(!exchanges[1].fixable)
        #expect(exchanges[2].headline.text == "a3")
        #expect(exchanges[2].translation?.text == "t3")
        #expect(exchanges[2].replayTarget?.text == "a3")
        #expect(exchanges[3].headline.text == "a4")
        #expect(exchanges[3].translation == nil)
        #expect(exchanges[3].replayTarget == nil)
        #expect(exchanges[3].fixable)
    }

    @Test func guestOnlyLinesAfterTheLastSharedOneComeLast() {
        let owner = [line("u1", .me, .ar, "a1")]
        let guest = [line("u1", .me, .tr, "t1"), line("u2", .guest, .tr, "t2"), line("u3", .guest, .tr, "t3")]
        #expect(handheldExchanges(owner: owner, guest: guest).map(\.id) == ["u1", "u2", "u3"])
        #expect(handheldExchanges(owner: [], guest: []).isEmpty)
    }

    @Test func replayIsEnabledForATranslationOfAtMost2000UnitsWhileReplayIsPossible() {
        func exchange(_ n: Int) -> HandheldExchange {
            HandheldExchange(
                id: "u1", role: .me, mine: line("u1", .me, .ar, "مرحبا"),
                guest: line("u1", .me, .tr, String(repeating: "a", count: n)))
        }
        #expect(exchange(2000).replayEnabled(canReplay: true))
        #expect(!exchange(2001).replayEnabled(canReplay: true))
        #expect(!exchange(10).replayEnabled(canReplay: false))
        let untranslated = HandheldExchange(id: "u1", role: .me, mine: line("u1", .me, .ar, "مرحبا"), guest: nil)
        #expect(!untranslated.replayEnabled(canReplay: true))
    }

    // MARK: the waveform

    @Test func theWaveformShowsTheSpeakerOnlyWhileAVoiceIsHeardOrSpoken() {
        func ui(_ owner: CaptionKind?, _ guest: CaptionKind?, speaker: Who?) -> ConversationUi {
            ConversationUi(
                owner: [], guest: [], ownerCaption: owner.map { Caption(title: "", kind: $0) },
                guestCaption: guest.map { Caption(title: "", kind: $0) }, seam: .idle, speaker: speaker,
                pair: LanguagePair(mine: .ar, guest: .tr), mode: .auto, handheld: true, canReplayForGuest: false,
                fix: nil, ended: nil, canReplay: false)
        }
        #expect(ui(.listening, .translating, speaker: .me).voicedSpeaker == .me)
        #expect(ui(nil, .reading, speaker: .me).voicedSpeaker == .me)
        #expect(ui(.reading, nil, speaker: .guest).voicedSpeaker == .guest)
        #expect(ui(.translating, .translating, speaker: .guest).voicedSpeaker == nil)
        #expect(ui(.idle, .idle, speaker: nil).voicedSpeaker == nil)
        #expect(ui(.paused, .paused, speaker: .me).voicedSpeaker == nil)
    }

    // MARK: the typed word

    @Test func theTypedWordKeepsAtMost200UnitsOfWholeCharacters() {
        #expect(TextLimits.typedFix("العصر") == "العصر")
        #expect(TextLimits.typedFix(String(repeating: "ب", count: 250)) == String(repeating: "ب", count: 200))
        #expect(TextLimits.typedFix(String(repeating: "ب", count: 200)).utf16.count == 200)
        // A character of two units that would end past the limit is left out whole.
        let emoji = String(repeating: "a", count: 199) + "😀"
        #expect(TextLimits.typedFix(emoji) == String(repeating: "a", count: 199))
    }

    @Test func aBlankWordCannotBeConfirmed() {
        #expect(!TextLimits.canConfirmFix(""))
        #expect(!TextLimits.canConfirmFix("   \n"))
        #expect(TextLimits.canConfirmFix(" العصر "))
    }
}
