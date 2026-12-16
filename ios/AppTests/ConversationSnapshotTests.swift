import Foundation
import SwiftUI
import TercumanCore
import Testing
@testable import Tercuman

/// The conversation screen drawn full screen (402×874 pt, the status bar and the home indicator as safe-area insets),
/// each compared by eye with its reference frame of design/reference/ios/ and the Android golden of the same name.
@MainActor
struct ConversationSnapshotTests {
    private let s: Strings

    init() throws {
        s = try AppContainer.bundledStrings()
    }

    private func screen(_ ui: ConversationUi) -> ConversationView {
        ConversationView(ui: ui, strings: s, actions: .inert)
    }

    /// Frame 03 (Figma 10:2): nothing said yet, the idle hint on both halves.
    @Test func ready() {
        let ui = ConversationSamples.ui(ConversationState(connection: .online), seam: .idle, strings: s)
        assertViewSnapshot("ready", of: screen(ui), layout: .screen, mode: .ink)
    }

    /// Frame 04 (Figma 10:150): the owner is saying his third sentence; the guest's half says it is translating.
    @Test func iSpeak() throws {
        let state = try ConversationSamples.replayed("rent-dialogue") { $0.contains("\"partial\"") && $0.contains("\"u3\"") }
        let ui = ConversationSamples.ui(state, seam: .me, canReplayForGuest: true, strings: s)
        assertViewSnapshot("i_speak", of: screen(ui), layout: .screen, mode: .ink)
    }

    /// Frame 05 (Figma 10:292): the whole rent dialogue while the guest's reply is read to the owner. The owner half
    /// shows no caption then (the spec's table, A50), although the frame draws one.
    @Test func guestReplies() throws {
        var state = try ConversationSamples.replayed("rent-dialogue")
        state.phase = .speaking
        state.who = .guest
        let ui = ConversationSamples.ui(state, seam: .guest, canReplayForGuest: true, strings: s)
        assertViewSnapshot("guest_replies", of: screen(ui), layout: .screen, mode: .ink)
    }

    /// Idle with lines on the screen (A51): each half shows the idle title alone, as a small status row over its
    /// newest line.
    @Test func idleWithLines() throws {
        let ui = ConversationSamples.ui(
            try ConversationSamples.replayed("rent-dialogue"), seam: .idle, canReplayForGuest: true, strings: s)
        assertViewSnapshot("idle_with_lines", of: screen(ui), layout: .screen, mode: .ink)
    }

    /// The connection is retried: the lines stay (archived), the seam is Off, both halves say so; replay is off.
    @Test func offline() throws {
        var state = try ConversationSamples.replayed("rent-dialogue")
        state.connection = .reconnecting
        state.phase = .idle
        state.who = nil
        state.utterances = state.utterances.map { u in
            var u = u
            u.id = "1/\(u.id)"
            u.sourceFlags = []
            u.targetFlags = []
            return u
        }
        let ui = ConversationSamples.ui(state, seam: .off, strings: s)
        assertViewSnapshot("offline", of: screen(ui), layout: .screen, mode: .ink)
    }

    /// The connection has ended: both captions are buttons that start a new session (A10); the seam is Off.
    @Test func ended() throws {
        var state = try ConversationSamples.replayed("rent-dialogue")
        state.connection = .offline
        let ui = ConversationSamples.ui(state, seam: .off, ended: .other, strings: s)
        assertViewSnapshot("ended", of: screen(ui), layout: .screen, mode: .ink)
    }

    /// Plan Review Focus 5: twelve utterances at Dynamic Type `.xxxLarge`; nothing clipped or overlapping, the phone
    /// number whole on both halves, the flag on its word. The long Turkish word is the newest line (Live).
    @Test func long() {
        let ui = ConversationSamples.ui(
            ConversationSamples.twelveState, seam: .guest, canReplayForGuest: true, strings: s)
        assertViewSnapshot("long", of: screen(ui), layout: .screen, mode: .ink, dynamicType: .xxxLarge)
    }
}
