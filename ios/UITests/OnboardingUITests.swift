import XCTest

/// The app's real navigation on a first launch, in its debug-only UI-test state (the launch argument
/// `--ui-test-navigation`, `UITestNavigationLaunch` in the app): settings in memory, a microphone permission the system
/// has not asked for and refuses when asked, no conversation. Real taps from Welcome to the microphone screen, and
/// from there to the pushed screens and back. The system's own permission dialog is not driven: the test stops at the
/// app's screens.
final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testFirstLaunchWelcomeStartThenTheMicrophoneScreen() throws {
        let strings = try Self.arabicStrings()
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-navigation"]
        app.launch()

        // Welcome, then Start.
        let start = app.buttons["welcome.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15), "Welcome's Start")
        XCTAssertEqual(start.label, strings["welcome.start"])
        XCTAssertTrue(app.staticTexts[try XCTUnwrap(strings["welcome.title"])].exists, "welcome.title")
        start.tap()

        // The microphone screen after Welcome: the main button asks, "not now" under it, no controls row.
        let main = app.buttons["mic.main"]
        XCTAssertTrue(main.waitForExistence(timeout: 5), "the microphone screen's main button")
        XCTAssertEqual(main.label, strings["mic.allow"])
        XCTAssertTrue(app.staticTexts[try XCTUnwrap(strings["mic.title"])].exists, "mic.title")
        let later = app.buttons["mic.later"]
        XCTAssertTrue(later.exists, "mic.later")
        XCTAssertFalse(app.buttons["mic.history"].exists)

        // Asked, the (fake) permission is refused: the main button now opens Settings.
        main.tap()
        let openSettings = NSPredicate(format: "label == %@", try XCTUnwrap(strings["mic.openSettings"]))
        expectation(for: openSettings, evaluatedWith: main)
        waitForExpectations(timeout: 5)

        // Not now: the microphone screen in the conversation's place, with history and settings, without "not now".
        later.tap()
        let history = app.buttons["mic.history"]
        XCTAssertTrue(history.waitForExistence(timeout: 5), "the history button of the screen in place")
        XCTAssertFalse(app.buttons["mic.later"].exists)
        XCTAssertTrue(app.buttons["mic.settings"].exists)

        // History, then a swipe back from the screen's leading edge.
        let back = app.buttons[try XCTUnwrap(strings["a11y.back"])]
        history.tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the pushed screen's back button")
        swipeBack(app, back: back)
        XCTAssertTrue(history.waitForExistence(timeout: 5), "back at the microphone screen after the swipe")
        XCTAssertTrue(waitForNonExistence(back), "the pushed screen is gone")

        // Settings, then its back button.
        app.buttons["mic.settings"].tap()
        XCTAssertTrue(back.waitForExistence(timeout: 5), "the pushed screen's back button")
        back.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 5), "back at the microphone screen")
        XCTAssertTrue(waitForNonExistence(back), "the pushed screen is gone")
        app.terminate()
    }

    /// A swipe back from the leading edge: the right edge in a right-to-left app, the left edge otherwise. The app's
    /// direction is not known here, so the right edge is tried first and the left only if the screen is still there.
    @MainActor
    private func swipeBack(_ app: XCUIApplication, back: XCUIElement) {
        for (from, to) in [(0.995, 0.4), (0.005, 0.6)] {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
            if waitForNonExistence(back) { return }
        }
    }

    @MainActor
    private func waitForNonExistence(_ element: XCUIElement) -> Bool {
        let gone = NSPredicate(format: "exists == false")
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: gone, object: element)], timeout: 3) == .completed
    }

    /// The Arabic of design/strings.json, found from this file's own path (this file is directly in ios/UITests/).
    private static func arabicStrings() throws -> [String: String] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("design/strings.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let entries = try XCTUnwrap(object as? [String: [String: String]])
        return entries.compactMapValues { $0["ar"] }
    }
}
