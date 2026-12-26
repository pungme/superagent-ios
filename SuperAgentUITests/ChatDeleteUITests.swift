import XCTest

/// Deleting a conversation with changes that were not kept, on the harness Mac: nothing goes without Keep or Throw away.
/// `SHOTS_DIR` and `SHOTS_LOOK` as in BulkDeleteUITests.
@MainActor
final class ChatDeleteUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ found: String, mac: Int = 16) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-tab", "projects", "-sidebar.mode", "projects", "-ownCopies",
                               "-macConductor", "\(mac)", "-chatUnkept", found]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"] else { return }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(env["SHOTS_LOOK"] ?? "light")-\(name).png"))
    }

    private func row(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Read the pricing page'")).firstMatch
    }

    /// Long-press the chat, Delete, and Delete again in "Delete it?".
    private func delete(_ app: XCUIApplication) {
        XCTAssertTrue(row(app).waitForExistence(timeout: 15))
        row(app).press(forDuration: 1.0)
        let item = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let yes = app.alerts.buttons["Delete"]
        XCTAssertTrue(yes.waitForExistence(timeout: 5))
        yes.tap()
    }

    private func question(_ app: XCUIApplication, _ title: String = "This chat has changes you haven't kept") -> XCUIElement {
        let a = app.alerts[title]
        XCTAssertTrue(a.waitForExistence(timeout: 5), "it says there are changes and asks")
        return a
    }

    func testCancelKeepsTheChatThenKeepDeletesIt() {
        let app = launch("changes")
        delete(app)
        let a = question(app)
        shot("1-changes")
        a.buttons["Cancel"].tap()
        XCTAssertTrue(a.waitForNonExistence(timeout: 5))
        XCTAssertTrue(row(app).exists, "Cancel deletes nothing")
        delete(app)
        question(app).buttons["Keep"].tap()
        XCTAssertTrue(row(app).waitForNonExistence(timeout: 5))
    }

    func testThrowAway() {
        let app = launch("repos")
        delete(app)
        let a = question(app)
        shot("2-repos")
        a.buttons["Throw away"].tap()
        XCTAssertTrue(row(app).waitForNonExistence(timeout: 5))
    }

    func testAKeepThatClashesLeavesTheChat() {
        let app = launch("clash")
        delete(app)
        question(app).buttons["Keep"].tap()
        let a = app.alerts["The chat was not deleted"]
        XCTAssertTrue(a.waitForExistence(timeout: 5))
        shot("3-clash")
        a.buttons["OK"].tap()
        XCTAssertTrue(row(app).exists)
    }

    func testABranchThatIsGoneIsNamedAndKeepIsNotOffered() {
        let app = launch("baseGone")
        delete(app)
        let a = question(app, "This chat may have changes you haven't kept")
        XCTAssertFalse(a.buttons["Keep"].exists)
        XCTAssertTrue(a.staticTexts.containing(NSPredicate(format: "label CONTAINS 'no longer exists'")).firstMatch.exists)
        shot("5-base-gone")
        a.buttons["Cancel"].tap()
        XCTAssertTrue(row(app).exists)
    }

    func testAnOlderMacIsWarnedAboutFirst() {
        let app = launch("changes", mac: 15)
        delete(app)
        let a = question(app, "This chat may have changes you haven't kept")
        XCTAssertFalse(a.buttons["Keep"].exists)
        shot("4-older-mac")
        a.buttons["Cancel"].tap()
        XCTAssertTrue(row(app).exists)
    }
}
