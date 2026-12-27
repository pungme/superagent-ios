import XCTest

/// Package C on screen, with a stand-in Mac: archive and back, an older Mac, and the iPad's keyboard.
@MainActor
final class ListsUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ extra: [String]) {
        continueAfterFailure = false
        app.launchArguments = ["-sidebarHarness"] + extra
        app.launch()
    }

    /// Clear of the bar at the bottom, which takes a press meant for a row under it.
    private func scrollTo(_ e: XCUIElement) {
        for _ in 0..<6 where !(e.isHittable && e.frame.maxY < app.frame.height - 180) { app.swipeUp(velocity: .slow) }
        sleep(1)
    }

    func testArchivedProjectLeavesTheListAndComesBack() {
        launch(["-macLists", "1"])
        let row = app.staticTexts["mobile-app"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        scrollTo(row)
        row.press(forDuration: 1.1)
        app.buttons["Archive project"].firstMatch.tap()
        XCTAssertTrue(app.buttons["lists-undo"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "archived, so not in the list")
        app.buttons["lists-undo"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Undo brings it back")
    }

    func testAnOlderMacShowsNothingNew() {
        launch([])
        let row = app.staticTexts["mobile-app"].firstMatch
        XCTAssertTrue(app.staticTexts["HOBBY"].firstMatch.waitForExistence(timeout: 20))
        scrollTo(row)
        row.press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Remove project"].waitForExistence(timeout: 5))
        for new in ["Archive project", "Arrange projects…", "Clear chat…", "Mark as unread"] {
            XCTAssertFalse(app.buttons[new].exists, new)
        }
        XCTAssertFalse(app.buttons["lists-arrange"].exists)
    }

    func testKeyboardOnTheIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        launch(["-macLists", "1"])
        XCTAssertTrue(app.staticTexts["mobile-app"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        app.typeKey("k", modifierFlags: .command)
        // ⌘K was there before: when not even that arrives, this simulator has no keyboard.
        let field = app.textFields["palette-field"].firstMatch
        guard field.waitForExistence(timeout: 5) else { throw XCTSkip("No hardware keyboard on this simulator") }
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))

        app.typeKey("/", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Keyboard shortcuts"].waitForExistence(timeout: 5), "⌘/")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Keyboard shortcuts"].waitForNonExistence(timeout: 5))

        app.typeKey("s", modifierFlags: [.command, .control])
        // Not a project's name: Today has those too.
        let foot = app.buttons["lists-arrange"].firstMatch
        XCTAssertTrue(foot.waitForNonExistence(timeout: 5), "⌃⌘S hides the sidebar")
        app.typeKey("s", modifierFlags: [.command, .control])
        XCTAssertTrue(foot.waitForExistence(timeout: 5), "and brings it back")
        let project = app.staticTexts["mobile-app"].firstMatch

        // The palette's actions are about the chat and the project on screen.
        project.tap()
        sleep(2)
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("archive")
        XCTAssertTrue(app.staticTexts["Archive project"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Archive this chat"].firstMatch.exists)
    }
}
