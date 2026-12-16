import XCTest

/// Real touches at screen positions on the conversation screen, in the app's debug-only UI-test state (the launch
/// argument `--ui-test-conversation`, `UITestLaunch` in the app): the screen fed with a fixed state, no container.
/// The app writes the count of actions received and the last one into the label `ui-test.last-action`
/// (`0 none`, `1 openGuestLanguage`, ...). The app is launched once for the whole class.
final class ConversationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Case 1: a tap at the on-screen position of the guest's language chip, in the turned half, calls the guest's
    /// language action once, and not the owner's.
    @MainActor
    func test1_aTapOnTheGuestChipInTheTurnedHalfOpensTheGuestLanguageOnce() throws {
        let screen = try ConversationScreenDriver.launched()
        let chip = screen.element("chip.guest")
        // The turned half: the chip, at the guest's leading edge and by the seam, shows at the right of the screen,
        // in the upper half, under the line between the halves.
        XCTAssertGreaterThan(chip.frame.midX, screen.size.width / 2, "chip at \(chip.frame)")
        XCTAssertLessThan(chip.frame.midY, screen.centre, "chip at \(chip.frame)")
        XCTAssertGreaterThan(chip.frame.midY, screen.centre - 100, "chip at \(chip.frame)")
        let before = screen.count
        screen.tap(at: CGPoint(x: chip.frame.midX, y: chip.frame.midY))
        screen.expectAction(before + 1, "openGuestLanguage")
        screen.expectNothingMore(after: before + 1)
    }

    /// Cases 2 and 3: a tap on the flagged word of the owner's line calls `openFix` with that line and flag; the same
    /// tap on the matching line of the guest half calls nothing, and neither does a tap beside the owner's word.
    @MainActor
    func test2_aTapOnAFlaggedWordOpensTheFixOnTheOwnerHalfOnly() throws {
        let screen = try ConversationScreenDriver.launched()
        let owner = screen.element("line.owner.u1")
        let guest = screen.element("line.guest.u1")
        XCTAssertGreaterThan(owner.frame.minY, screen.centre, "owner line at \(owner.frame)")
        XCTAssertLessThan(guest.frame.maxY, screen.centre, "guest line at \(guest.frame)")

        let before = screen.count
        screen.tap(at: ConversationScreenDriver.onTheWord(owner.frame))
        screen.expectAction(before + 1, "openFix u1 1")

        screen.tap(at: ConversationScreenDriver.onTheWord(guest.frame))
        screen.expectNothingMore(after: before + 1)

        // Beside the word, on the same line: 40 pt from the screen's left edge, the far end of the owner's line from
        // where its short Arabic text starts (its element's frame is the marker and the text alone).
        XCTAssertGreaterThan(owner.frame.minX, 100, "owner line at \(owner.frame)")
        screen.tap(at: CGPoint(x: 40, y: owner.frame.midY))
        screen.expectNothingMore(after: before + 1)
    }

    /// Case 4: a tap on the seam, at the line between the halves, calls `toggleListening`.
    @MainActor
    func test3_aTapOnTheSeamTogglesListening() throws {
        let screen = try ConversationScreenDriver.launched()
        let seam = screen.element("seam")
        // Between the two controls rows, 44 pt from each chip's centre.
        let guestChip = screen.element("chip.guest").frame
        let ownerChip = screen.element("chip.owner").frame
        XCTAssertEqual(seam.frame.midY - guestChip.midY, 44, accuracy: 2, "seam at \(seam.frame), chip at \(guestChip)")
        XCTAssertEqual(ownerChip.midY - seam.frame.midY, 44, accuracy: 2, "seam at \(seam.frame), chip at \(ownerChip)")
        let before = screen.count
        screen.tap(at: CGPoint(x: seam.frame.midX, y: seam.frame.midY))
        screen.expectAction(before + 1, "toggleListening")
        screen.expectNothingMore(after: before + 1)
    }
}

/// The app in its UI-test state, launched once for all the tests of the class.
@MainActor
private struct ConversationScreenDriver {
    private static var running: XCUIApplication?

    let app: XCUIApplication

    static func launched() throws -> ConversationScreenDriver {
        if let app = running, app.state == .runningForeground {
            return ConversationScreenDriver(app: app)
        }
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-conversation"]
        app.launch()
        running = app
        let driver = ConversationScreenDriver(app: app)
        XCTAssertTrue(driver.label.waitForExistence(timeout: 20), "the UI-test conversation screen is not shown")
        return driver
    }

    /// The window's size in points.
    var size: CGSize { app.windows.firstMatch.frame.size }

    /// The line between the halves, where the seam is centred.
    var centre: CGFloat { element("seam").frame.midY }

    var label: XCUIElement { app.staticTexts["ui-test.last-action"] }

    func element(_ identifier: String) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no element \(identifier)")
        return element
    }

    /// The number of actions the app has received.
    var count: Int {
        Int(label.label.split(separator: " ").first ?? "") ?? -1
    }

    /// A touch at `point`, in the screen's points.
    func tap(at point: CGPoint) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: point.x, dy: point.y))
            .tap()
    }

    /// Waits for the label to read `count` and `action`.
    func expectAction(_ count: Int, _ action: String, file: StaticString = #filePath, line: UInt = #line) {
        let expected = "\(count) \(action)"
        XCTAssertTrue(
            label.wait(for: \.label, toEqual: expected, timeout: 5),
            "expected \"\(expected)\", the app says \"\(label.label)\"", file: file, line: line)
    }

    /// No further action arrives within a second.
    func expectNothingMore(after count: Int, file: StaticString = #filePath, line: UInt = #line) {
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(self.count, count, "the app says \"\(label.label)\"", file: file, line: line)
    }

    /// A point on the flagged word of a line whose whole text is that one word: 14 pt into the text from its start,
    /// at the middle of the line. The text starts 24 pt from the line's leading edge (the 12 pt marker and the 12 pt
    /// gap); the owner's Arabic line starts at its right, and so does the guest's turned Turkish line on the screen.
    static func onTheWord(_ line: CGRect) -> CGPoint {
        CGPoint(x: line.maxX - 24 - 14, y: line.midY)
    }
}
