import XCTest

/// Real touches at screen positions on the conversation screen, in the app's debug-only UI-test state (the launch
/// argument `--ui-test-conversation`, `UITestLaunch` in the app): the screen fed with a fixed state, no container.
/// The app writes the count of actions received and the last one into the label `ui-test.last-action`
/// (`0 none`, `1 talk guest true`, ...), and every action in order into `ui-test.actions`. The app is launched once for
/// each set of launch arguments (`--ui-test-ptt`: push-to-talk mode; `--ui-test-fix`: the fix sheet open).
final class ConversationUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// Case 1: a tap at the on-screen position of the guest's language chip, in the turned half, opens the guest's
    /// language sheet there (the screen's own state: no action leaves the screen). A tap on the sheet leaves it open; a
    /// tap outside it, on the scrim, closes it.
    @MainActor
    func test1_theGuestChipOpensItsSheetWhichATapOutsideClosesAndATapOnItDoesNot() throws {
        let screen = try ConversationScreenDriver.launched()
        let chip = screen.element("chip.guest")
        // The turned half: the chip, at the guest's leading edge and by the seam, shows at the right of the screen,
        // in the upper half, under the line between the halves.
        XCTAssertGreaterThan(chip.frame.midX, screen.size.width / 2, "chip at \(chip.frame)")
        XCTAssertLessThan(chip.frame.midY, screen.centre, "chip at \(chip.frame)")
        XCTAssertGreaterThan(chip.frame.midY, screen.centre - 100, "chip at \(chip.frame)")
        let before = screen.count
        screen.tap(at: CGPoint(x: chip.frame.midX, y: chip.frame.midY))
        let sheet = screen.element("sheet")
        // The guest's sheet rises from the guest's outer edge: on the screen it hangs from the top, above the chip.
        XCTAssertLessThan(sheet.frame.maxY, chip.frame.minY, "sheet at \(sheet.frame), chip at \(chip.frame)")
        XCTAssertLessThan(sheet.frame.minY, 120, "sheet at \(sheet.frame)")

        // On the sheet, at its handle (the guest's top of the sheet, the screen's lower edge of it): it stays.
        screen.tap(at: CGPoint(x: sheet.frame.midX, y: sheet.frame.maxY - 8))
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(sheet.exists, "a tap on the sheet closed it")

        // On the scrim, between the sheet and the controls row: it closes.
        let gap = chip.frame.minY - sheet.frame.maxY
        XCTAssertGreaterThan(gap, 16, "no scrim between the sheet \(sheet.frame) and the chip \(chip.frame)")
        screen.tap(at: CGPoint(x: screen.size.width / 2, y: sheet.frame.maxY + gap / 2))
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "a tap on the scrim left the sheet open")
        screen.expectNothingMore(after: before)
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

extension ConversationUITests {
    /// Push-to-talk: a hold on the guest's talk button that slides off it and lifts there sends exactly one
    /// `talk(.guest, down: true)` and one `talk(.guest, down: false)`, and nothing else; a press without moving does the
    /// same. The press, the slide and the lift are one synchronous call, so only the actions that arrive in the end are
    /// checked: this does not prove when the release was sent (at the lift rather than at the slide off), only that a
    /// hold that slides off sends no second press or release. The owner's button is not touched.
    @MainActor
    func test4_aHoldThatSlidesOffAndLiftsSendsOnePressAndOneRelease() throws {
        let screen = try ConversationScreenDriver.launched(["--ui-test-ptt"])
        let button = screen.element("talk.guest")
        XCTAssertLessThan(button.frame.maxY, screen.centre, "guest talk button at \(button.frame)")
        let before = screen.count
        let start = screen.coordinate(CGPoint(x: button.frame.midX, y: button.frame.midY))
        // Down, held, then 180 pt towards the screen's centre and off the button, then lifted there.
        let away = screen.coordinate(CGPoint(x: button.frame.midX, y: button.frame.midY + 180))
        start.press(forDuration: 1.5, thenDragTo: away)
        screen.expectAction(before + 2, "talk guest false")
        XCTAssertTrue(
            screen.actions.hasSuffix("talk guest true | talk guest false"), "the app says \"\(screen.actions)\"")
        screen.expectNothingMore(after: before + 2)

        // A press without moving: one hold, one release.
        start.press(forDuration: 0.5)
        screen.expectAction(before + 4, "talk guest false")
        XCTAssertTrue(screen.actions.hasSuffix("talk guest false | talk guest true | talk guest false"), screen.actions)
    }

    /// The fix sheet's own word (A57): "type it myself", a word typed, confirmed. The field keeps the keyboard's focus
    /// while it is up and the sheet keeps its right-to-left layout (the field at the right, its confirm button at the
    /// left, both above the keyboard); confirming sends the word.
    @MainActor
    func test5_typingAWordInTheFixSheetKeepsFocusAndConfirmSendsIt() throws {
        let screen = try ConversationScreenDriver.launched(["--ui-test-fix"])
        let own = screen.element("fix.own")
        XCTAssertGreaterThan(own.frame.minY, screen.centre, "the fix sheet is in the owner half: \(own.frame)")
        own.tap()
        let field = screen.element("fix.field")
        field.tap()
        field.typeText("Ikindi")
        XCTAssertEqual(field.value as? String, "Ikindi")
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true, "the field lost the focus")
        let confirm = screen.element("fix.confirm")
        XCTAssertLessThan(confirm.frame.maxX, field.frame.minX, "confirm \(confirm.frame), field \(field.frame)")
        XCTAssertGreaterThan(field.frame.minY, screen.centre, "field at \(field.frame)")
        let keyboard = screen.app.keyboards.firstMatch
        if keyboard.exists {
            XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY + 1, "field \(field.frame) under the keyboard")
            XCTAssertLessThanOrEqual(confirm.frame.maxY, keyboard.frame.minY + 1, "confirm under the keyboard")
        }
        let before = screen.count
        confirm.tap()
        screen.expectAction(before + 1, "chooseFix Ikindi")
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the sheet did not close")
    }
}

/// The app in its UI-test state, launched once for each set of arguments.
@MainActor
private struct ConversationScreenDriver {
    private static var running: XCUIApplication?
    private static var runningArguments: [String] = []

    let app: XCUIApplication

    /// The app with `--ui-test-conversation` and `extra`, launched again when the arguments differ from the running
    /// app's.
    static func launched(_ extra: [String] = []) throws -> ConversationScreenDriver {
        let arguments = ["--ui-test-conversation"] + extra
        if let app = running, app.state == .runningForeground, runningArguments == arguments {
            return ConversationScreenDriver(app: app)
        }
        running?.terminate()
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        running = app
        runningArguments = arguments
        let driver = ConversationScreenDriver(app: app)
        XCTAssertTrue(driver.label.waitForExistence(timeout: 20), "the UI-test conversation screen is not shown")
        return driver
    }

    /// The window's size in points.
    var size: CGSize { app.windows.firstMatch.frame.size }

    /// The line between the halves, where the seam is centred.
    var centre: CGFloat { element("seam").frame.midY }

    var label: XCUIElement { app.staticTexts["ui-test.last-action"] }

    /// Every action the app has received, in order, joined by ` | `.
    var actions: String { app.staticTexts["ui-test.actions"].label }

    func element(_ identifier: String) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no element \(identifier)")
        return element
    }

    /// The number of actions the app has received.
    var count: Int {
        Int(label.label.split(separator: " ").first ?? "") ?? -1
    }

    /// The screen point `point`, in the screen's points.
    func coordinate(_ point: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: point.x, dy: point.y))
    }

    /// A touch at `point`, in the screen's points.
    func tap(at point: CGPoint) {
        coordinate(point).tap()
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
