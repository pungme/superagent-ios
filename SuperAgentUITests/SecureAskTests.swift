import XCTest

/// Use of a key or a saved login, answered on the phone: the whole card, a yes for once, a no, and
/// what happens when nobody answers. A made-up Mac with made-up names.
final class SecureAskTests: XCTestCase {
    private func open(_ flag: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", flag]
        app.launch()
        return app
    }

    private func find(_ e: XCUIElement, _ app: XCUIApplication) -> Bool {
        for _ in 0..<5 where !e.waitForExistence(timeout: 3) { app.swipeUp() }
        return e.exists
    }

    func testAKeyIsAllowedOnceFromThePhone() {
        let app = open("-keyAsk")
        XCTAssertTrue(find(app.buttons["secure-allow"], app))
        XCTAssertEqual(app.buttons["secure-allow"].label, "Allow once")
        XCTAssertEqual(app.buttons["secure-deny"].label, "Don’t allow")
        let command = app.staticTexts["command-text"].label
        XCTAssertTrue(command.contains("auth can-i --list"))
        XCTAssertTrue(command.contains("get secrets -o name"), "the whole command, to its last line")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'always'")).count, 0)
        app.buttons["secure-allow"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Allowed · from'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["secure-allow"].exists)
    }

    func testASavedLoginIsRefusedFromThePhone() {
        let app = open("-loginAsk")
        XCTAssertTrue(find(app.buttons["secure-deny"], app))
        app.buttons["secure-deny"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Denied · from'")).firstMatch.waitForExistence(timeout: 5))
    }

    func testAnExpiredOneSaysSoAndCanBeShownAgain() {
        let app = open("-keyExpired")
        XCTAssertTrue(find(app.buttons["approval-again"], app))
        XCTAssertFalse(app.buttons["secure-allow"].exists)
    }

    func testALongCommandSaysThereIsMoreAndShowsItAll() {
        let app = open("-longApproval")
        let more = app.buttons["command-show-all"]
        XCTAssertTrue(find(more, app))
        XCTAssertTrue(more.label.hasPrefix("Show all"))
        XCTAssertTrue(app.staticTexts["approval-risk"].exists)
        XCTAssertTrue(app.buttons["approval-turn"].exists)
        more.tap()
        XCTAssertTrue(app.buttons["Show less"].waitForExistence(timeout: 3))
    }
}
