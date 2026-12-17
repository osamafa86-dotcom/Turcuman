import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// The conversation screen's sheets, push-to-talk and handheld mode drawn full screen (402×874 pt, the status bar and
/// the home indicator as safe-area insets), each compared by eye with its reference frame of design/reference/ios/
/// and the Android golden of the same name. Which sheet is open and which talk button is down are the screen's own
/// state, given here as its initial values.
@MainActor
struct SheetsSnapshotTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    /// Frame 06 (Figma 12:335): heard القصر, the chips العصر الظهر أكتبها بنفسي, the button الكلمة صحيحة.
    @Test func fixAWord() throws {
        let screen = ConversationView(ui: try ConversationSamples.fixUi(strings: s), strings: s, actions: .inert)
        assertViewSnapshot("fix_a_word", of: screen, layout: .screen, mode: .ink)
    }

    /// A57, Plan Review Focus 5: the same at Dynamic Type `.xxxLarge`: the chips wrap rather than cut their text, and
    /// the sheet scrolls under its handle.
    @Test func fixAWordXxxLarge() throws {
        let screen = ConversationView(ui: try ConversationSamples.fixUi(strings: s), strings: s, actions: .inert)
        assertViewSnapshot("fix_a_word_xxxLarge", of: screen, layout: .screen, mode: .ink, dynamicType: .xxxLarge)
    }

    /// Frame 07 (Figma 12:474): Arabic selected; the guest languages Turkish (selected) and English; the "more" line.
    @Test func languagesMine() throws {
        let ui = ConversationSamples.ui(
            try ConversationSamples.replayed("rent-dialogue"), seam: .idle, canReplayForGuest: true, strings: s)
        let screen = ConversationView(ui: ui, strings: s, actions: .inert, languages: .mine)
        assertViewSnapshot("languages_mine", of: screen, layout: .screen, mode: .ink)
    }

    /// Frame 08 (Figma 12:623): inside the turned guest half, in Turkish: Türkçe (selected), English, the "more" line.
    @Test func languagesGuest() throws {
        let ui = ConversationSamples.ui(
            try ConversationSamples.replayed("rent-dialogue"), seam: .idle, canReplayForGuest: true, strings: s)
        let screen = ConversationView(ui: ui, strings: s, actions: .inert, languages: .guest)
        assertViewSnapshot("languages_guest", of: screen, layout: .screen, mode: .ink)
    }

    /// Frame 09 (Figma 13:634): the seam Off, a talk button on each half, the owner's held ("release" in coral), the
    /// guest's at rest ("hold" in Turkish).
    @Test func pushToTalk() throws {
        let screen = ConversationView(ui: try ConversationSamples.pttUi(strings: s), strings: s, actions: .inert, held: .me)
        assertViewSnapshot("push_to_talk", of: screen, layout: .screen, mode: .ink)
    }

    /// Frame 10 (Figma 13:784), in Ink (spec §5, A7): the exchanges, the newest Live, the guest's translation being
    /// read; the listen button over the waveform in the guest's colour.
    @Test func handheld() throws {
        let screen = ConversationView(ui: try ConversationSamples.handheldUi(strings: s), strings: s, actions: .inert)
        assertViewSnapshot("handheld", of: screen, layout: .screen, mode: .ink)
    }

    /// Not drawn in Figma (A26): handheld with push-to-talk, the owner's button held.
    @Test func handheldPtt() throws {
        var ui = try ConversationSamples.pttUi(strings: s)
        ui.handheld = true
        let screen = ConversationView(ui: ui, strings: s, actions: .inert, held: .me)
        assertViewSnapshot("handheld_ptt", of: screen, layout: .screen, mode: .ink)
    }
}
