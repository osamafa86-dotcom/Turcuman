// Debug builds only: none of this file is compiled into a release build.
#if DEBUG
import Foundation
import SwiftUI
import TercumanCore

/// The launch argument with which the UI tests (`TercumanUITests`) start the app: it shows the conversation screen fed
/// with a fixed state, and builds no container (no socket, no microphone, no audio session). With `pttArgument` too
/// the state is in push-to-talk mode; with `fixArgument` the fix sheet of the owner's flagged word is open.
enum UITestLaunch {
    static let argument = "--ui-test-conversation"
    static let pttArgument = "--ui-test-ptt"
    static let fixArgument = "--ui-test-fix"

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

    /// The state the arguments ask for.
    static func requested(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> ConversationUi {
        var ui = ui
        if arguments.contains(pttArgument) {
            ui.mode = .ptt
            ui.seam = .off
        }
        if arguments.contains(fixArgument) {
            ui.fix = FixUi(id: "u1", flag: 1, heard: "القصر", options: ["العصر", "الظهر"])
        }
        return ui
    }
}

/// `ConversationView` over `UITestLaunch.requested(_:)`, with a label (identifier `ui-test.last-action`) that counts the
/// actions received and names the last one: `0 none`, then `1 talk guest true`, `2 openFix u1 1`, ..., and a label
/// (identifier `ui-test.actions`) with every action received, in order, joined by ` | `. Like the model, it closes the
/// fix sheet on a choice, on `keepWord` and on `dismissFix`. The labels take no touches. Test-only text, never in a
/// release build.
struct UITestConversationScreen: View {
    let strings: Strings
    @State private var ui = UITestLaunch.requested()
    @State private var log: [String] = []

    var body: some View {
        ConversationView(ui: ui, strings: strings, actions: actions)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "\(log.count) \(log.last ?? "none")")
                        .accessibilityIdentifier("ui-test.last-action")
                    Text(verbatim: log.joined(separator: " | "))
                        .lineLimit(1)
                        .accessibilityIdentifier("ui-test.actions")
                }
                .font(.caption)
                .padding(.horizontal, Tokens.space[4])
                .allowsHitTesting(false)
            }
    }

    private var actions: ConversationActions {
        ConversationActions(
            toggleListening: { record("toggleListening") },
            openHistory: { record("openHistory") },
            openSettings: { record("openSettings") },
            toggleLayout: { record("toggleLayout") },
            replayForGuest: { record("replayForGuest") },
            openFix: { id, flag in record("openFix \(id) \(flag)") },
            talk: { who, down in record("talk \(who == .me ? "me" : "guest") \(down)") },
            chooseFix: { word in
                record("chooseFix \(word)")
                ui.fix = nil
            },
            keepWord: {
                record("keepWord")
                ui.fix = nil
            },
            dismissFix: {
                record("dismissFix")
                ui.fix = nil
            },
            setGuestLanguage: { lang in record("setGuestLanguage \(lang.rawValue)") },
            replay: { _, lang in record("replay \(lang.rawValue)") }
        )
    }

    private func record(_ action: String) {
        log.append(action)
    }
}
#endif
