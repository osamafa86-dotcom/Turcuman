import XCTest

/// The app's real navigation with the history, saved-conversation and settings screens, in its debug-only UI-test
/// state (`--ui-test-navigation --ui-test-seeded`, `UITestNavigationLaunch` in the app): onboarded, the permission
/// granted, a stand-in for the conversation (its history and settings buttons), and two saved conversations in a
/// SwiftData store in memory. Real taps and real swipes.
final class NavigationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Conversation → history → a saved conversation → back → back → settings → back, by the back buttons; then history
    /// → the saved conversation → the system's edge swipe back → history, and back. The edge is the leading edge of the
    /// simulator's language (UIKit's): the left for a left-to-right language, the right otherwise. On the root a swipe
    /// from that edge does nothing, and the stack still answers afterwards.
    @MainActor
    func testHistoryASavedConversationAndSettingsByTheBackButtonsAndOnceByTheSwipeBack() throws {
        let strings = try Self.arabicStrings()
        let app = Self.launched()
        let history = app.buttons["conversation.history"]
        XCTAssertTrue(history.waitForExistence(timeout: 15), "the conversation's history button")
        let back = app.buttons[try XCTUnwrap(strings["a11y.back"])]
        let row = Self.row(in: app, containing: "مرحبا، البيت لسّا للإيجار؟")
        let continueButton = app.buttons[try XCTUnwrap(strings["saved.continue"])]

        // By the back buttons.
        history.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the saved conversation's row in history")
        row.tap()
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5), "the saved conversation")
        XCTAssertFalse(app.navigationBars.firstMatch.exists, "the system's navigation bar stays hidden")
        back.tap()
        XCTAssertTrue(waitForNonExistence(continueButton), "the saved conversation is gone")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "back in history")
        back.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 5), "back at the conversation")
        XCTAssertTrue(waitForNonExistence(back), "no pushed screen is left")

        app.buttons["conversation.settings"].tap()
        let hint = app.staticTexts[try XCTUnwrap(strings["settings.mode.hint"])]
        XCTAssertTrue(hint.waitForExistence(timeout: 5), "settings")
        back.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 5), "back at the conversation")
        XCTAssertTrue(waitForNonExistence(back), "no pushed screen is left")

        // Once by the swipe back.
        history.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(continueButton.waitForExistence(timeout: 5))
        let before = Self.gateReport(app)
        swipeBack(app)
        if !waitForNonExistence(continueButton) {
            // A second, slower drag from the same edge (a synthesized touch at the very edge is not always taken as
            // one): what it proves is the same, that an edge swipe pops the screen.
            let afterFirst = Self.gateReport(app)
            swipeBack(app, slowly: true)
            XCTAssertTrue(
                waitForNonExistence(continueButton),
                "the swipe back did not leave the saved conversation (\(Self.edgeName)); the gate saw before: "
                    + "\(before); after the first drag: \(afterFirst); after the second: \(Self.gateReport(app))")
        }
        XCTAssertTrue(row.waitForExistence(timeout: 5), "back in history after the swipe")
        XCTAssertTrue(back.exists, "history's own back button")
        back.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 5), "back at the conversation")

        // On the root the same swipe does nothing, and nothing freezes.
        swipeBack(app)
        XCTAssertTrue(history.exists, "still the conversation")
        XCTAssertFalse(back.exists)
        history.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the stack still answers after a swipe on the root")
        back.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        app.terminate()
    }

    /// A history row's own swipe still works with the swipe back in place: swiped towards its leading edge (to the
    /// right in this right-to-left screen) it shows the delete action on the left, and the delete removes it.
    @MainActor
    func testAHistoryRowsSwipeStillDeletesIt() throws {
        let strings = try Self.arabicStrings()
        let app = Self.launched()
        let history = app.buttons["conversation.history"]
        XCTAssertTrue(history.waitForExistence(timeout: 15))
        history.tap()
        let row = Self.row(in: app, containing: "وين أقرب صيدلية؟")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the second conversation's row")
        let rowFrame = row.frame
        row.swipeRight()
        let delete = app.buttons[try XCTUnwrap(strings["a11y.delete"])]
        if delete.waitForExistence(timeout: 2) {
            XCTAssertLessThan(delete.frame.midX, rowFrame.midX, "the delete action is on the left: \(delete.frame)")
            delete.tap()
        }
        XCTAssertTrue(waitForNonExistence(row), "the row was not deleted by its swipe")
        XCTAssertTrue(Self.row(in: app, containing: "مرحبا، البيت لسّا للإيجار؟").exists, "the other row stays")
        app.terminate()
    }

    // MARK: - Helpers

    @MainActor
    private static func launched() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-navigation", "--ui-test-seeded"]
        app.launch()
        return app
    }

    @MainActor
    private static func row(in app: XCUIApplication, containing title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// Whether the simulator's language is written right to left: UIKit's swipe back then starts at the right edge.
    private static var languageIsRightToLeft: Bool {
        Locale.Language(identifier: Locale.preferredLanguages.first ?? "en").characterDirection == .rightToLeft
    }

    private static var edgeName: String {
        "from the \(languageIsRightToLeft ? "right" : "left") edge, language \(Locale.preferredLanguages.first ?? "?")"
    }

    @MainActor
    private static func gateReport(_ app: XCUIApplication) -> String {
        let report = app.staticTexts["ui-test.swipe"]
        return report.exists ? report.label : "no report"
    }

    /// A drag from the leading edge of the simulator's language towards the other side of the screen: from the very
    /// edge at the default speed, or (`slowly`) from just inside it, held a moment first and slower.
    @MainActor
    private func swipeBack(_ app: XCUIApplication, slowly: Bool = false) {
        let rtl = Self.languageIsRightToLeft
        let inset = slowly ? 0.01 : 0.0
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: rtl ? 1 - inset : inset, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: rtl ? 0.2 : 0.8, dy: 0.5))
        if slowly {
            start.press(forDuration: 0.3, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        } else {
            start.press(forDuration: 0.05, thenDragTo: end)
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
