import XCTest

@MainActor
final class PromptLibrarySaveRecoveryUITests: XCTestCase {
    func testFieldsAreLockedUntilDelayedSaveReply() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-splitTileIds", "", "-withPrompts", "empty", "-promptSaveDelayed"]
        XCUIDevice.shared.appearance = ProcessInfo.processInfo.environment["PLIB_DARK"] == "1" ? .dark : .light
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        app.buttons["Attach"].firstMatch.tap()
        app.buttons["Prompt Library"].tap()
        XCTAssertTrue(app.buttons["prompts-new"].waitForExistence(timeout: 5))
        app.buttons["prompts-new"].tap()
        let words = app.textViews["prompt-text"]
        let name = app.textFields["prompt-name"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        words.tap()
        words.typeText("Keep every word during a slow save")
        app.buttons["prompt-save"].tap()
        XCTAssertTrue(words.exists)
        XCTAssertFalse(words.isEnabled)
        XCTAssertFalse(name.isEnabled)
        XCTAssertEqual(words.value as? String, "Keep every word during a slow save")
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Both fields locked while the save reply is pending"
        capture.lifetime = .keepAlways
        add(capture)
        XCTAssertTrue(words.waitForNonExistence(timeout: 10))
        let row = app.buttons.matching(identifier: "prompt-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.label.contains("Keep every word during a slow save"))
    }

    func testLostDeleteReplyOffersUndoAndRestores() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-splitTileIds", "", "-withPrompts", "one", "-promptDeleteLost"]
        XCUIDevice.shared.appearance = ProcessInfo.processInfo.environment["PLIB_DARK"] == "1" ? .dark : .light
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        app.buttons["Attach"].firstMatch.tap()
        app.buttons["Prompt Library"].tap()
        let row = app.buttons.matching(identifier: "prompt-row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        let alert = app.alerts["That did not work"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Your Mac did not confirm deletion")).firstMatch.exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Lost delete reply explains recovery"
        capture.lifetime = .keepAlways
        add(capture)
        alert.buttons["OK"].tap()
        let undo = app.buttons["prompts-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "prompt-row").count, 1)
    }

}
