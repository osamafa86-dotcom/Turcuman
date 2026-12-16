// Debug builds only: none of this file is compiled into a release build.
#if DEBUG
import Foundation
import SwiftUI
import TercumanCore

/// The launch argument with which the UI tests (`TercumanUITests`) start the app: it shows the conversation screen fed
/// with a fixed state, and builds no container (no socket, no microphone, no audio session).
enum UITestLaunch {
    static let argument = "--ui-test-conversation"

    static func isRequested(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains(argument)
    }

    /// The fixed state: one sentence of the owner on both halves, whose whole text is its one flag (so the centre
    /// of its text is the flagged word), the guest's chip and speaker, the seam idle.
    static let ui = ConversationUi(
        owner: [Line(id: "u1", role: .me, lang: .ar, text: "القصر", flags: [Flag(n: 1, start: 0, end: 5)], level: .live, failed: false)],
        guest: [Line(id: "u1", role: .me, lang: .tr, text: "Saray", flags: [Flag(n: 1, start: 0, end: 5)], level: .live, failed: false)],
        ownerCaption: nil, guestCaption: nil, seam: .idle, speaker: nil, pair: LanguagePair(mine: .ar, guest: .tr),
        mode: .auto, handheld: false, canReplayForGuest: true, fix: nil, ended: nil, canReplay: true
    )
}

/// `ConversationView` over `UITestLaunch.ui`, with a label (identifier `ui-test.last-action`) that counts the actions
/// received and names the last one: `0 none`, then `1 openGuestLanguage`, `2 openFix u1 1`, ... The label takes no
/// touches. Test-only text, never in a release build.
struct UITestConversationScreen: View {
    let strings: Strings
    @State private var count = 0
    @State private var last = "none"

    var body: some View {
        ConversationView(ui: UITestLaunch.ui, strings: strings, actions: actions)
            .overlay(alignment: .topLeading) {
                Text(verbatim: "\(count) \(last)")
                    .font(.caption)
                    .padding(.horizontal, Tokens.space[4])
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("ui-test.last-action")
            }
    }

    private var actions: ConversationActions {
        ConversationActions(
            toggleListening: { record("toggleListening") },
            openHistory: { record("openHistory") },
            openSettings: { record("openSettings") },
            openMyLanguage: { record("openMyLanguage") },
            openGuestLanguage: { record("openGuestLanguage") },
            toggleLayout: { record("toggleLayout") },
            replayForGuest: { record("replayForGuest") },
            openFix: { id, flag in record("openFix \(id) \(flag)") }
        )
    }

    private func record(_ action: String) {
        count += 1
        last = action
    }
}
#endif
