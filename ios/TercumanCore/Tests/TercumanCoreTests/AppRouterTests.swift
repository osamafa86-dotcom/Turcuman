import Foundation
import Testing
@testable import TercumanCore

/// A microphone permission; `status` follows the answer as the system's does. By default `request()` answers at once.
/// With `hold`, it suspends until the test calls `resolve`, as the system's dialog does.
@MainActor private final class FakePermission: MicPermission {
    var status: MicStatus
    /// What the user answers when asked, unless held.
    var answer: Bool
    var hold = false
    private(set) var requests = 0
    private var pending: [CheckedContinuation<Bool, Never>] = []

    init(_ status: MicStatus, answer: Bool = true) {
        self.status = status
        self.answer = answer
    }

    func request() async -> Bool {
        requests += 1
        if !hold {
            status = answer ? .granted : .denied
            return answer
        }
        return await withCheckedContinuation { pending.append($0) }
    }

    /// The user answers the held question: the status changes, then `request()` returns.
    func resolve(_ granted: Bool) {
        status = granted ? .granted : .denied
        for waiting in pending { waiting.resume(returning: granted) }
        pending = []
    }
}

/// Lets the task that called `allow()` run until it is waiting for the answer.
@MainActor private func untilAsked(_ permission: FakePermission, requests: Int = 1) async {
    for _ in 0..<100 where permission.requests < requests { await Task.yield() }
    #expect(permission.requests >= requests, "request() was reached")
}

/// The conversation's controller as the router sees it: it records what it was told, in order.
@MainActor private final class FakeConversation: ConversationScreen {
    private(set) var calls: [String] = []
    func onVisible() { calls.append("visible") }
    func onHidden() { calls.append("hidden") }
    func continueSaved(id: Int) { calls.append("continue \(id)") }
}

@MainActor private struct Rig {
    let router: AppRouter
    let permission: FakePermission
    let settings: MemorySettings
    let conversation: FakeConversation
    let opened: Box

    @MainActor final class Box {
        var settingsOpened = 0
        var changes = 0
    }

    var calls: [String] { conversation.calls }
}

/// A router over fakes, with the scene already active unless `active` is false.
@MainActor private func rig(
    onboarded: Bool = true, _ status: MicStatus = .granted, answer: Bool = true, active: Bool = true
) -> Rig {
    let permission = FakePermission(status, answer: answer)
    let settings = MemorySettings(Settings(onboarded: onboarded))
    let conversation = FakeConversation()
    let box = Rig.Box()
    let router = AppRouter(
        settings: settings, permission: permission, conversation: conversation,
        openAppSettings: { box.settingsOpened += 1 }
    )
    router.onChange = { box.changes += 1 }
    if active { router.setActive(true) }
    return Rig(router: router, permission: permission, settings: settings, conversation: conversation, opened: box)
}

@MainActor @Suite struct AppRouterTests {
    // MARK: first launch and Start

    @Test func aFirstLaunchStartsAtWelcomeAndTellsTheConversationNothing() {
        let r = rig(onboarded: false, .granted)
        #expect(r.router.screen == .welcome)
        #expect(r.router.path.isEmpty)
        #expect(r.calls.isEmpty)
        #expect(!r.settings.current.onboarded)
    }

    @Test func aLaterLaunchStartsAtTheConversationAndTellsItItIsVisibleOnce() {
        let r = rig(onboarded: true, .granted)
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
    }

    @Test(arguments: [MicStatus.undetermined, .denied])
    func startLeadsToTheMicrophoneScreenWhenThePermissionIsNotGranted(status: MicStatus) {
        let r = rig(onboarded: false, status)
        r.router.start()
        #expect(r.router.screen == .microphone(inPlace: false))
        #expect(r.settings.current.onboarded)
        #expect(r.calls.isEmpty, "no session and no microphone")
    }

    @Test func startLeadsStraightToTheConversationWhenGrantedAndASecondStartDoesNothing() {
        let r = rig(onboarded: false, .granted)
        r.router.start()
        #expect(r.router.screen == .conversation)
        #expect(r.settings.current.onboarded)
        #expect(r.calls == ["visible"])
        r.router.start()
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
    }

    @Test func startAfterAGrantInSettingsWhileWelcomeWasUpReadsThePermissionAgain() {
        let r = rig(onboarded: false, .undetermined)
        r.permission.status = .granted
        r.router.start()
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
    }

    // MARK: the permission

    @Test func theMainActionFollowsTheStatus() {
        let r = rig(onboarded: false, .undetermined)
        #expect(r.router.micAction == .allow)
        r.permission.status = .denied
        r.router.setActive(false)
        r.router.setActive(true)
        #expect(r.router.micAction == .openSettings)
    }

    @Test func allowAsksWhenUndeterminedAndAGrantOpensTheConversationOnce() async {
        let r = rig(onboarded: false, .undetermined)
        r.router.start()
        await r.router.allow()
        #expect(r.permission.requests == 1)
        #expect(r.router.screen == .conversation)
        #expect(r.router.path.isEmpty)
        #expect(r.calls == ["visible"])
        await r.router.allow()
        #expect(r.permission.requests == 1, "nothing is asked once granted")
        #expect(r.calls == ["visible"])
    }

    @Test func aRefusalKeepsTheMicrophoneScreenAndTheNextPressOpensSettingsWithoutAsking() async {
        let r = rig(onboarded: false, .undetermined, answer: false)
        r.router.start()
        await r.router.allow()
        #expect(r.router.screen == .microphone(inPlace: false))
        #expect(r.router.micAction == .openSettings)
        #expect(r.permission.requests == 1)
        #expect(r.opened.settingsOpened == 0)
        await r.router.allow()
        #expect(r.permission.requests == 1, "request() is not called when denied")
        #expect(r.opened.settingsOpened == 1)
        #expect(r.calls.isEmpty)
    }

    @Test func whenDeniedTheMainActionOpensSettingsAndRequestIsNeverCalled() async {
        let r = rig(onboarded: true, .denied)
        #expect(r.router.screen == .microphone(inPlace: true))
        await r.router.allow()
        await r.router.allow()
        #expect(r.permission.requests == 0)
        #expect(r.opened.settingsOpened == 2)
    }

    @Test func aRefusalInTheConversationsPlaceThenAGrantAfterSettingsOpensTheConversationOnReturn() async {
        let r = rig(onboarded: true, .undetermined, answer: false)
        #expect(r.router.screen == .microphone(inPlace: true))
        await r.router.allow()
        #expect(r.router.micAction == .openSettings)
        await r.router.allow()
        #expect(r.opened.settingsOpened == 1)
        // The user switches the microphone on in Settings and comes back.
        r.router.setActive(false)
        r.permission.status = .granted
        r.router.setActive(true)
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
    }

    @Test func grantedInSettingsWhileTheFirstMicrophoneScreenIsUpOpensTheConversationOnReturn() {
        let r = rig(onboarded: false, .denied)
        r.router.start()
        r.router.setActive(false)
        r.permission.status = .granted
        r.router.setActive(true)
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
    }

    // MARK: events between the request and its answer (the system's dialog makes the scene inactive)

    @Test(arguments: [false, true])
    func theSceneLeavingWhileTheDialogIsUpThenTheAnswerThenTheSceneReturningTellsTheModelOnceAtTheEnd(granted: Bool) async {
        let r = rig(onboarded: true, .undetermined)
        r.permission.hold = true
        let asking = Task { await r.router.allow() }
        await untilAsked(r.permission)
        r.router.setActive(false)
        r.permission.resolve(granted)
        await asking.value
        #expect(r.calls.isEmpty, "the scene is inactive")
        r.router.setActive(true)
        if granted {
            #expect(r.router.screen == .conversation)
            #expect(r.calls == ["visible"])
        } else {
            #expect(r.router.screen == .microphone(inPlace: true))
            #expect(r.router.micAction == .openSettings)
            #expect(r.calls.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func theSceneReturningBeforeTheAnswerReachesTheRouterTellsTheModelOnceNotTwice(granted: Bool) async {
        let r = rig(onboarded: true, .undetermined)
        r.permission.hold = true
        let asking = Task { await r.router.allow() }
        await untilAsked(r.permission)
        r.router.setActive(false)
        // The system's status has changed already; the answer is still on its way.
        r.permission.status = granted ? .granted : .denied
        r.router.setActive(true)
        #expect(r.calls == (granted ? ["visible"] : []))
        r.permission.resolve(granted)
        await asking.value
        #expect(r.calls == (granted ? ["visible"] : []))
        #expect(r.router.screen == (granted ? .conversation : .microphone(inPlace: true)))
        if !granted { #expect(r.router.micAction == .openSettings) }
    }

    @Test func aSecondAllowWhileTheSystemIsAskingDoesNothing() async {
        let r = rig(onboarded: true, .undetermined)
        r.permission.hold = true
        let first = Task { await r.router.allow() }
        await untilAsked(r.permission)
        let second = Task { await r.router.allow() }
        for _ in 0..<20 { await Task.yield() }
        r.permission.resolve(true)
        await first.value
        await second.value
        #expect(r.permission.requests == 1)
        #expect(r.calls == ["visible"])
    }

    @Test func theMainButtonWorksAgainOnceAnAnswerHasBeenHandled() async {
        let r = rig(onboarded: true, .undetermined, answer: false)
        r.permission.hold = true
        let asking = Task { await r.router.allow() }
        await untilAsked(r.permission)
        r.permission.resolve(false)
        await asking.value
        await r.router.allow()
        #expect(r.permission.requests == 1)
        #expect(r.opened.settingsOpened == 1)
    }

    @Test(arguments: [PushedScreen.history, .settings])
    func aScreenPushedBetweenTheRequestAndAGrantKeepsTheModelQuietUntilItCloses(pushed: PushedScreen) async {
        let r = rig(onboarded: false, .undetermined)
        r.permission.hold = true
        r.router.start()
        r.router.later()
        #expect(r.router.screen == .microphone(inPlace: true))
        let asking = Task { await r.router.allow() }
        await untilAsked(r.permission)
        if pushed == .history { r.router.openHistory() } else { r.router.openSettings() }
        r.permission.resolve(true)
        await asking.value
        #expect(r.router.path == [pushed])
        #expect(r.router.screen == .conversation)
        #expect(r.calls.isEmpty, "told nothing while the pushed screen is up")
        r.router.back()
        #expect(r.calls == ["visible"])
    }

    @Test func aRefusalAnsweredWhileAScreenIsPushedLeavesTheMicrophoneScreenWhenItCloses() async {
        let r = rig(onboarded: true, .undetermined)
        r.permission.hold = true
        let asking = Task { await r.router.allow() }
        await untilAsked(r.permission)
        r.router.openSettings()
        r.permission.resolve(false)
        await asking.value
        r.router.back()
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.router.micAction == .openSettings)
        #expect(r.calls.isEmpty)
    }

    @Test func thereIsNoMainActionWhenThePermissionIsGranted() {
        let r = rig(onboarded: true, .granted)
        #expect(r.router.micAction == nil, "no microphone screen is shown then")
        #expect(rig(onboarded: true, .undetermined).router.micAction == .allow)
        #expect(rig(onboarded: true, .denied).router.micAction == .openSettings)
    }

    // MARK: not now

    @Test func notNowShowsTheMicrophoneScreenInPlaceAndHistoryAndSettingsStillOpenAndClose() {
        let r = rig(onboarded: false, .denied)
        r.router.start()
        r.router.later()
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.settings.current.onboarded)

        r.router.openHistory()
        #expect(r.router.path == [.history])
        r.router.back()
        #expect(r.router.path.isEmpty)
        #expect(r.router.screen == .microphone(inPlace: true))

        r.router.openSettings()
        #expect(r.router.path == [.settings])
        r.router.back()
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.calls.isEmpty, "the conversation was never told it is visible, nor hidden")
    }

    @Test func notNowWhenTheStatusHasBecomeGrantedGoesToTheConversation() {
        let r = rig(onboarded: false, .denied)
        r.router.start()
        r.permission.status = .granted
        r.router.later()
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
    }

    // MARK: launch and return

    @Test func aLaunchWithOnboardedAndDeniedShowsTheMicrophoneScreenInTheConversationsPlace() {
        let r = rig(onboarded: true, .denied)
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.router.micAction == .openSettings)
        #expect(r.calls.isEmpty)
        r.router.openHistory()
        r.router.back()
        #expect(r.calls.isEmpty)
    }

    @Test func theConversationIsNotToldItIsVisibleWhileThePermissionIsMissingAndIsToldOnceWhenItArrives() async {
        let r = rig(onboarded: true, .undetermined)
        r.router.setActive(false)
        r.router.setActive(true)
        r.router.setActive(false)
        r.router.setActive(true)
        #expect(r.calls.isEmpty)
        await r.router.allow()
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
    }

    @Test func theSceneGoingToTheBackgroundHidesTheConversationAndReturningShowsItAgain() {
        let r = rig(onboarded: true, .granted)
        r.router.setActive(false)
        #expect(r.calls == ["visible", "hidden"])
        r.router.setActive(false)
        #expect(r.calls == ["visible", "hidden"], "a repeated report changes nothing")
        r.router.setActive(true)
        r.router.setActive(true)
        #expect(r.calls == ["visible", "hidden", "visible"])
    }

    @Test func aPermissionRevokedInTheBackgroundShowsTheMicrophoneScreenOnReturnAndANewGrantListensAgain() {
        let r = rig(onboarded: true, .granted)
        r.router.setActive(false)
        r.permission.status = .denied
        r.router.setActive(true)
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.calls == ["visible", "hidden"], "not told it is visible again")

        r.router.setActive(false)
        r.permission.status = .granted
        r.router.setActive(true)
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible", "hidden", "visible"])
    }

    @Test func aPermissionRevokedWhileTheSceneStaysActiveIsSeenWhenTheSceneBecomesActiveAgain() {
        let r = rig(onboarded: true, .granted)
        r.permission.status = .denied
        r.router.setActive(true)
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.calls == ["visible", "hidden"], "the conversation is stopped, not left listening")
    }

    @Test func theSceneBecomingActiveAfterTheLaunchIsWhatTellsTheConversation() {
        let r = rig(onboarded: true, .granted, active: false)
        #expect(r.calls.isEmpty)
        r.router.setActive(true)
        #expect(r.calls == ["visible"])
    }

    // MARK: pushed screens

    @Test func aPushedScreenHidesTheConversationAndClosingItShowsItAgain() {
        let r = rig(onboarded: true, .granted)
        r.router.openHistory()
        #expect(r.router.path == [.history])
        #expect(r.calls == ["visible", "hidden"])
        r.router.openSaved(4)
        #expect(r.router.path == [.history, .saved(4)])
        r.router.back()
        #expect(r.router.path == [.history])
        #expect(r.calls == ["visible", "hidden"])
        r.router.back()
        #expect(r.router.path.isEmpty)
        #expect(r.calls == ["visible", "hidden", "visible"])

        r.router.openSettings()
        r.router.back()
        #expect(r.calls == ["visible", "hidden", "visible", "hidden", "visible"])
    }

    @Test func closingAPushedScreenReadsThePermissionBeforeTheConversationIsToldItIsVisible() {
        let r = rig(onboarded: true, .granted)
        r.router.openSettings()
        r.permission.status = .denied
        r.router.back()
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.calls == ["visible", "hidden"])
    }

    @Test func theSceneInTheBackgroundOverAPushedScreenTellsTheConversationNothingMore() {
        let r = rig(onboarded: true, .granted)
        r.router.openHistory()
        r.router.setActive(false)
        r.router.setActive(true)
        #expect(r.calls == ["visible", "hidden"])
        #expect(r.router.path == [.history])
    }

    @Test func pushRulesHistoryAndSettingsOnlyFromTheConversationsPlaceSavedOnlyOverHistoryNoRepeats() {
        let welcome = rig(onboarded: false, .granted)
        welcome.router.openHistory()
        welcome.router.openSettings()
        welcome.router.openSaved(1)
        welcome.router.back()
        #expect(welcome.router.path.isEmpty)

        let mic = rig(onboarded: false, .denied)
        mic.router.start()
        mic.router.openHistory()
        mic.router.openSettings()
        #expect(mic.router.path.isEmpty, "the first microphone screen has no controls row")

        let r = rig(onboarded: true, .granted)
        r.router.openSaved(1)
        #expect(r.router.path.isEmpty)
        r.router.openHistory()
        r.router.openHistory()
        r.router.openSettings()
        #expect(r.router.path == [.history])
        r.router.openSaved(2)
        r.router.openSaved(3)
        #expect(r.router.path == [.history, .saved(2)], "a saved screen is not stacked on another")
        r.router.back()
        r.router.back()
        r.router.back()
        #expect(r.router.path.isEmpty)
        #expect(r.calls == ["visible", "hidden", "visible"])
    }

    @Test func laterAndStartAreIgnoredWhereTheyDoNotBelong() {
        let r = rig(onboarded: true, .granted)
        r.router.start()
        r.router.later()
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible"])
        let w = rig(onboarded: false, .denied)
        w.router.later()
        #expect(w.router.screen == .welcome)
        #expect(!w.settings.current.onboarded)
    }

    // MARK: a saved conversation continued

    @Test func continuingASavedConversationReturnsToTheRootAndAsksTheControllerOnce() {
        let r = rig(onboarded: true, .granted)
        r.router.openHistory()
        r.router.openSaved(7)
        r.router.continueSaved(7)
        #expect(r.router.path.isEmpty)
        #expect(r.router.screen == .conversation)
        #expect(r.calls == ["visible", "hidden", "continue 7", "visible"], "asked while hidden, then shown")

        // Away and back, and the scene around it.
        r.router.openHistory()
        r.router.back()
        r.router.setActive(false)
        r.router.setActive(true)
        #expect(r.calls.filter { $0 == "continue 7" }.count == 1)
    }

    @Test func continuingWithoutThePermissionStillAsksOnceAndStaysOnTheMicrophoneScreen() {
        let r = rig(onboarded: true, .denied)
        r.router.openHistory()
        r.router.openSaved(3)
        r.router.continueSaved(3)
        #expect(r.router.path.isEmpty)
        #expect(r.router.screen == .microphone(inPlace: true))
        #expect(r.calls == ["continue 3"])
    }

    @Test func continueIsIgnoredWhenNoSavedScreenIsOpen() {
        let r = rig(onboarded: true, .granted)
        r.router.continueSaved(7)
        #expect(r.calls == ["visible"])
        r.router.openHistory()
        r.router.continueSaved(7)
        #expect(r.router.path == [.history])
        #expect(r.calls == ["visible", "hidden"])
    }

    // MARK: change notifications

    @Test func onChangeFiresForEachChangeOfWhatTheScreensShowAndNotForNoChange() async {
        let r = rig(onboarded: false, .undetermined)
        let before = r.opened.changes
        r.router.start()
        #expect(r.opened.changes == before + 1)
        r.router.start()
        r.router.setActive(true)
        #expect(r.opened.changes == before + 1)
        await r.router.allow()
        #expect(r.opened.changes == before + 2, "one change: the conversation appears")
        r.router.openHistory()
        #expect(r.opened.changes == before + 3)
    }
}
