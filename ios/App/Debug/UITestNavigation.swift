// Debug builds only: none of this file is compiled into a release build.
#if DEBUG
import Foundation
import SwiftUI
import TercumanCore

/// The launch argument with which the UI tests (`TercumanUITests`) start the app's real navigation, with no container,
/// so no socket, no microphone and no audio session.
///
/// - `--ui-test-navigation` alone: as on a first launch, over a permission that is never granted, settings kept in
///   memory, an empty history and no conversation.
/// - with `--ui-test-seeded` too: onboarded, the permission granted, a stand-in for the conversation (its history and
///   settings buttons), and a SwiftData store in memory holding two saved conversations, so that history, a saved
///   conversation and settings can be walked. Its replay controller never opens a session: the audio route refuses.
enum UITestNavigationLaunch {
    static let argument = "--ui-test-navigation"
    static let seededArgument = "--ui-test-seeded"

    static func isRequested(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains(argument)
    }

    static func isSeeded(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        arguments.contains(seededArgument)
    }

    /// The router over `MemorySettings`, `UITestPermission` and `UITestNoConversation`, and the pushed screens over a
    /// history store (seeded or empty) and audio that never plays; opening the app's page in Settings does nothing, so
    /// the test stays in the app.
    @MainActor static func navigation(seeded: Bool = isSeeded()) -> NavigationModel {
        let settings = MemorySettings(Settings(onboarded: seeded))
        let history: any HistoryStore = seeded ? seededHistory() : MemoryHistoryStore()
        let scheduler = ClockScheduler()
        return NavigationModel(
            router: AppRouter(
                settings: settings, permission: UITestPermission(granted: seeded),
                conversation: UITestNoConversation(), openAppSettings: {}
            ),
            screens: PushedScreens(
                history: history, settings: settings,
                newSession: { hello, pair, initial in
                    SessionClient(
                        newTransport: { URLSessionTransport(url: nil, token: "", installId: "") },
                        hello: hello, pair: pair, initial: initial, scheduler: scheduler)
                },
                slot: SessionSlot(), player: UITestSilentPlayer(), route: UITestNoRoute(), scheduler: scheduler,
                copy: { _ in }, share: { _ in })
        )
    }

    /// Two saved conversations: the rent dialogue (today, Turkish) and a question at the chemist's (yesterday,
    /// English). Test data, not interface copy.
    @MainActor private static func seededHistory() -> any HistoryStore {
        guard let store = try? SwiftDataHistoryStore.inMemory() else { return MemoryHistoryStore() }
        let now = Date()
        _ = try? store.save(
            id: nil, startedAt: now.addingTimeInterval(-26 * 3600), pair: LanguagePair(mine: .ar, guest: .en),
            exchanges: [SavedExchange(who: .me, source: "وين أقرب صيدلية؟", target: "Where is the nearest pharmacy?")])
        _ = try? store.save(
            id: nil, startedAt: now.addingTimeInterval(-600), pair: LanguagePair(mine: .ar, guest: .tr),
            exchanges: [
                SavedExchange(who: .me, source: "مرحبا، البيت لسّا للإيجار؟", target: "Merhaba, ev hâlâ kiralık mı?"),
                SavedExchange(
                    who: .guest, source: "Evet, hâlâ kiralık. Aylık yirmi beş bin lira.",
                    target: "نعم، ما زال للإيجار. خمسة وعشرون ألف ليرة في الشهر."),
            ])
        return store
    }
}

/// A permission whose status the launch chose: granted, or one the system has not asked for and that, asked, is
/// refused, after which only Settings could give it.
@MainActor final class UITestPermission: MicPermission {
    private(set) var status: MicStatus

    init(granted: Bool = false) {
        status = granted ? .granted : .undetermined
    }

    func request() async -> Bool {
        status = .denied
        return false
    }
}

/// No conversation: told nothing it acts on.
@MainActor final class UITestNoConversation: ConversationScreen {
    func onVisible() {}
    func onHidden() {}
    func continueSaved(id: Int) {}
}

/// A player that plays nothing.
@MainActor final class UITestSilentPlayer: Player {
    var onEvent: (@MainActor (PlaybackEvent) -> Void)?
    func handle(_ event: AudioEvent) {}
    func stopAll() {}
}

/// An audio route the system always refuses: a replay opens no session.
@MainActor final class UITestNoRoute: AudioRoute {
    var onInterruption: (@MainActor (AudioInterruption) -> Void)?
    func acquire() -> Bool { false }
    func release() {}
}

/// `AppNavigation` over `UITestNavigationLaunch.navigation()`. In the seeded launch the conversation's place shows
/// a stand-in with the conversation's history and settings buttons (`conversation.history`,
/// `conversation.settings`). The label `ui-test.swipe` says what the swipe back's gate last saw (a diagnostic for the
/// UI tests).
struct UITestNavigationScreen: View {
    let navigation: NavigationModel
    let strings: Strings

    var body: some View {
        AppNavigation(navigation: navigation, strings: strings) { router in
            UITestConversationStandIn(strings: strings, router: router)
        }
        .overlay(alignment: .top) {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                Text(verbatim: navigation.swipeBack.report)
                    .font(.system(size: 4))
                    .accessibilityIdentifier("ui-test.swipe")
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The conversation's place in the seeded launch: its history and settings buttons, as the owner half has them.
private struct UITestConversationStandIn: View {
    let strings: Strings
    let router: AppRouter

    var body: some View {
        HStack(spacing: 0) {
            IconButton(icon: "history", tonal: false, label: strings.get("history.title", .ar)) { router.openHistory() }
                .accessibilityIdentifier("conversation.history")
            IconButton(icon: "settings", tonal: false, label: strings.get("settings.title", .ar)) { router.openSettings() }
                .accessibilityIdentifier("conversation.settings")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.layoutDirection, .rightToLeft)
        .systemThemeScope()
    }
}
#endif
