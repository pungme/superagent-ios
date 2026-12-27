import XCTest

/// "why cant i approve from ipad" (2026-12-26): the Mac's delete confirmation, answered on the iPhone and iPad. On the
/// harness Mac (BulkDeleteHarness.swift), nothing real behind it. `SHOTS_DIR` keeps the pictures; the look is the
/// device's (`simctl ui <udid> appearance dark`), named by SHOTS_LOOK.
@MainActor
final class BulkDeleteUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects", "-sidebar.mode", "projects",
                               "-sidebar.conductorOpen", "YES", "-bulkDelete"] + more
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"] else { return }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(env["SHOTS_LOOK"] ?? "light")-\(name).png"))
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testApproveKeepingOneThenUndo() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["Delete 32 closed agents?"].waitForExistence(timeout: 15), "the question comes up by itself")
        shot(app, "1-checking")
        XCTAssertTrue(any(app, "bulk-delete-question").waitForExistence(timeout: 10), "its work is saved, then it asks")
        XCTAssertTrue(app.staticTexts["Question 1 of 2"].exists)
        shot(app, "2-question")
        app.buttons["bulk-delete-answer-keep"].tap()
        XCTAssertTrue(app.staticTexts["Question 2 of 2"].waitForExistence(timeout: 5))
        app.buttons["bulk-delete-answer-delete"].tap()
        let confirm = app.buttons["bulk-delete-confirm"]
        XCTAssertEqual(confirm.label, "Delete 31 agents")
        XCTAssertEqual(any(app, "bulk-delete-tally").label, "31 to delete · 2 stay")
        app.buttons["bulk-delete-details"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'You kept it.'")).firstMatch.waitForExistence(timeout: 5)
                      || app.descendants(matching: .any).containing(NSPredicate(format: "label CONTAINS 'You kept it.'")).firstMatch.exists)
        shot(app, "3-details")
        confirm.tap()
        let undo = app.buttons["bulk-delete-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "nothing is deleted yet: Undo is offered")
        XCTAssertTrue(app.staticTexts["Deleting 31 agents…"].exists)
        shot(app, "4-undo")
        undo.tap()
        XCTAssertTrue(app.staticTexts["Nothing was deleted"].waitForExistence(timeout: 5))
        XCTAssertFalse(any(app, "bulk-delete-bar").exists)
    }

    func testPutAsideThenCancel() {
        let app = launch()
        let title = app.staticTexts["bulk-delete-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertTrue(any(app, "bulk-delete-question").waitForExistence(timeout: 10))
        // Swiped down is not an answer: the bar keeps the question.
        app.navigationBars.element(boundBy: app.navigationBars.count - 1).swipeDown(velocity: .fast)
        if title.exists { app.swipeDown(velocity: .fast) }
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        let bar = any(app, "bulk-delete-bar")
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        shot(app, "5-aside")
        bar.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        app.buttons["bulk-delete-cancel"].tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 5))
        XCTAssertTrue(bar.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["bulk-delete-undo"].exists)
    }

    func testAnsweredOnTheMacClosesItHere() {
        let app = launch(["-bulkDeleteAnswered"])
        let title = app.staticTexts["bulk-delete-title"]
        XCTAssertTrue(title.waitForExistence(timeout: 15))
        XCTAssertTrue(title.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Cancelled on another device. Nothing was deleted."].exists)
    }
}
