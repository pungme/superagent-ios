import XCTest

@MainActor
final class StartSessionUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func tearDown() { XCUIDevice.shared.appearance = .light }

    private func launch(_ scenario: String, dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-sessionStartScenario", scenario,
            "-sessionStartTag", "\(scenario)-\(dark ? "dark" : "light")", "-tab", "projects",
            "-sidebar.mode", "projects", "-restore.chatId", "", "-splitTileIds", "",
            "-sidebar.reposOpen", "test-parent", "-sidebar.foldedProjects", "", "-sidebar.collapsedGroups", ""]
        app.launch()
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 15))
        return app
    }

    private func start(_ app: XCUIApplication) {
        let repo = app.staticTexts["Test mail repo"]
        XCTAssertTrue(app.reveal(repo).waitForExistence(timeout: 5))
        repo.tap()
        let start = app.buttons["Start session →"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
    }

    /// The list stands on screen to the left of the open chat's message box, not under the chat.
    private func sidebarIsBesideChat(_ app: XCUIApplication) -> Bool {
        let switcher = app.buttons["space-switcher"]
        return switcher.exists && switcher.isHittable && switcher.frame.maxX <= app.composerField.frame.minX
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func testTodaysMacOpensOneChatAcrossWorkspaces() {
        for dark in [false, true] {
            let app = launch("legacy", dark: dark)
            start(app)
            XCTAssertTrue(app.composerField.waitForExistence(timeout: 15), "the session opens even though the old Mac ignored spaceId")
            shot(app, "session-open-\(dark ? "dark" : "light")")
            // Back to the list, where the chat covers it. Beside the chat (an iPad) the list is there
            // already. By its name: on a folded Duo the bar's first button is the chat's title.
            if !sidebarIsBesideChat(app) { app.buttons["BackButton"].firstMatch.tap() }
            let switcher = app.buttons["space-switcher"]
            XCTAssertTrue(switcher.waitForExistence(timeout: 10))
            XCTAssertTrue(switcher.label.contains("WePush"))
            switcher.tap()
            app.buttons["Work"].firstMatch.tap()
            start(app)
            XCTAssertTrue(app.composerField.waitForExistence(timeout: 15), "a second tap opens the existing chat")
            shot(app, "session-reopened-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testArchivedProjectExplainsWhy() {
        failure("archived", "This project is archived. Restore it from Archive, then try again.")
    }

    func testMissingProjectIDExplainsWhy() {
        failure("missing-id", "The Mac did not say which project it added. Try Start session again.")
    }

    private func failure(_ scenario: String, _ words: String) {
        for dark in [false, true] {
            let app = launch(scenario, dark: dark)
            start(app)
            XCTAssertTrue(app.alerts.staticTexts[words].waitForExistence(timeout: 10))
            shot(app, "session-\(scenario)-\(dark ? "dark" : "light")")
            app.alerts.buttons["OK"].tap()
            start(app)
            XCTAssertTrue(app.alerts.staticTexts[words].waitForExistence(timeout: 10), "the failed start releases the action for retry")
            app.terminate()
        }
    }

    func testFolderPickerShowsDeletedGroupError() {
        for dark in [false, true] {
            let app = launch("deleted-group", dark: dark)
            app.buttons["Add to Session checks"].tap()
            let use = app.buttons["Use this folder"]
            XCTAssertTrue(use.waitForExistence(timeout: 10))
            use.tap()
            let message = "That project group no longer exists. Choose a group and try again."
            XCTAssertTrue(app.alerts.staticTexts[message].waitForExistence(timeout: 10))
            shot(app, "session-deleted-group-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }
}
