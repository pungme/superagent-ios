import XCTest

/// Exercises the production Composer and ChatView, with only the connection
/// supplied by the existing offline harness. Copy realchat.json into Documents
/// before running to replay an anonymized real-store transcript.
final class ComposerDockTests: XCTestCase {
    private let draft = "Also can we make this part nicer?\nUse liquid glass maybe.\nCan you show me first\nhow it would look?"

    private func open(_ options: [String] = [], empty: Bool = false, incremental: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-scrollHarness", "-composerStudy"] + (empty ? ["-studyEmpty"] : []) + (incremental ? [] : ["-studySnapshot"]) + options
        app.launch()
        XCTAssertTrue(app.buttons["Attach"].waitForExistence(timeout: 20))
        return app
    }

    private func checkActions(_ app: XCUIApplication, saving: Bool = true) {
        for name in ["Attach", "Dictate", "Stop", "Send"] + (saving ? ["Save for later"] : []) {
            let button = app.buttons[name]
            XCTAssertTrue(button.exists, name)
            XCTAssertTrue(button.isHittable, "\(name) is visible and tappable")
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, name)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, name)
        }
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the comparison starts with keyboard closed")
        if saving {
            let field = app.descendants(matching: .any).matching(identifier: "composer-field").firstMatch
            XCTAssertEqual(field.value as? String, draft, "all four draft lines survive")
        }
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        // Replay arrives in batches; wait for its readable anonymized last turn.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "The conversation scrolls beneath")).firstMatch.waitForExistence(timeout: 120), "the real-data replay reached its final turn")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testFourLinesAndWorkingControls() {
        let app = open(incremental: true)
        checkActions(app)
        capture(app, "dock-four-working")
    }

    func testEmptyKeepsSendDisabled() {
        let app = open(empty: true)
        checkActions(app, saving: false)
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        XCTAssertFalse(app.buttons["Save for later"].exists)
        capture(app, "dock-empty")
    }

    func testNarrowLargeTextKeepsActionsReachable() {
        let app = open(["-studyWidth", "320", "-studyLarge"])
        checkActions(app)
        capture(app, "dock-narrow-large")
    }

    func testOpaqueDockWithAttachments() {
        let app = open(["-studyOpaque", "-composerStudyAttachment"])
        checkActions(app)
        XCTAssertTrue(app.staticTexts["layout-notes.txt"].exists)
        capture(app, "dock-opaque-attachments")
        for name in ["Remove image", "Remove layout-notes.txt"] {
            let remove = app.buttons[name]
            XCTAssertGreaterThanOrEqual(remove.frame.width, 44)
            XCTAssertGreaterThanOrEqual(remove.frame.height, 44)
            remove.tap()
            XCTAssertFalse(remove.exists)
        }
    }

    func testFailedSaveKeepsTextInLocalSavedList() {
        let app = open(["-askMac", "timeout"])
        app.buttons["Save for later"].tap()
        // The release flow persists locally before asking the Mac; timeout keeps that entry.
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Saved on this phone only")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["saved-chip"].label, "1 saved for later")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        app.buttons["saved-chip"].tap()
        let saved = app.buttons.matching(NSPredicate(format: "label == %@", draft)).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        app.buttons["Put in the message box"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "composer-field").firstMatch
        XCTAssertEqual(field.value as? String, draft)
        XCTAssertTrue(app.buttons["Send"].isEnabled)
    }

}
