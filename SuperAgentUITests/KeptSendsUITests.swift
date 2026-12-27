import XCTest

/// What a failed send looks like in the four places that used to lose the words (code audit B1). The harness's
/// Mac never answers (`-askMac timeout`). Light or dark is the simulator's own (`simctl ui <udid> appearance`), named by `SCHEME`. `TEST_RUNNER_CONDUCTOR_STATES` puts real agents behind the sheet.
@MainActor
final class KeptSendsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-tab", "projects", "-askMac", "timeout"] + args
        if let real = env["CONDUCTOR_STATES"] { app.launchEnvironment["CONDUCTOR_STATES"] = real }
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(env["SCHEME"] ?? "light")"
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(a.name! + ".png"))
        }
    }

    private func words(_ app: XCUIApplication, _ s: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    func testTheComposerKeepsWhatWasQueuedAndSaved() {
        let app = launch(["-openChat", "c1", "-draft:c1", ""])
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        app.composerField.tap()
        app.composerField.typeText("Then run the tests on a phone")
        app.buttons["Send"].press(forDuration: 0.8)
        app.buttons["Send when it finishes"].tap()
        XCTAssertTrue(words(app, "Not confirmed").waitForExistence(timeout: 5))
        XCTAssertTrue(words(app, "Then run the tests on a phone").exists)
        XCTAssertFalse(app.buttons["queue-retry"].exists, "the Mac may have it: nothing offers to send it twice")

        app.composerField.typeText("Yearly prices by default")
        app.buttons["composer-save-for-later"].tap()
        XCTAssertTrue(words(app, "Saved on this phone only").waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["saved-chip"].label, "1 saved for later")
        shot(app, "composer-kept")

        app.buttons["queue-put-back"].tap()
        XCTAssertEqual(app.composerField.value as? String, "Then run the tests on a phone")
        XCTAssertFalse(words(app, "Not confirmed").exists)
    }

    func testTheAgentSheetKeepsWhatWasWritten() {
        let app = launch(["-withConductor", "-conductorMac", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES",
                          "-inspectAgent", "first"])
        openAgents(app)
        let byField = app.textFields["Write to this agent"].firstMatch
        let field = byField.waitForExistence(timeout: 15) ? byField : app.textViews["Write to this agent"].firstMatch
        XCTAssertTrue(field.exists)
        field.tap()
        field.typeText("Darken the footer a little more")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(words(app, "Not delivered").waitForExistence(timeout: 5))
        XCTAssertTrue(words(app, "Darken the footer a little more").exists)
        XCTAssertTrue(app.buttons["Retry"].exists)
        shot(app, "sheet-kept")
    }

    /// Written while the Mac did not answer, then the app is closed: all of it is there again, on this
    /// phone's disk (`-keepUnsent`; the harness keeps nothing otherwise).
    func testClosedAndOpenedAgainKeepsEverything() {
        let chat = ["-openChat", "c1", "-draft:c1", "", "-keepUnsent"]
        var app = launch(chat)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        app.composerField.tap()
        app.composerField.typeText("Then run the tests on a phone")
        app.buttons["Send"].press(forDuration: 0.8)
        app.buttons["Send when it finishes"].tap()
        XCTAssertTrue(words(app, "Not confirmed").waitForExistence(timeout: 5))
        app.composerField.typeText("Yearly prices by default")
        app.buttons["composer-save-for-later"].tap()
        XCTAssertTrue(words(app, "Saved on this phone only").waitForExistence(timeout: 5))
        app.terminate()

        app = launch(chat)
        XCTAssertTrue(words(app, "Then run the tests on a phone").waitForExistence(timeout: 20))
        XCTAssertTrue(words(app, "Not confirmed").exists)
        XCTAssertFalse(app.buttons["queue-retry"].exists)
        XCTAssertTrue(words(app, "Saved on this phone only").exists)
        shot(app, "composer-reopened")
        // Put away here: not there a third time.
        app.buttons["Discard"].firstMatch.tap()
        app.terminate()
        app = launch(chat)
        XCTAssertTrue(words(app, "Saved on this phone only").waitForExistence(timeout: 20))
        XCTAssertFalse(words(app, "Then run the tests on a phone").exists)
        app.buttons["saved-chip"].tap()
        app.buttons["Yearly prices by default"].firstMatch.tap()
        app.buttons["Remove"].firstMatch.tap()
    }

    func testTheAgentSheetKeepsItAfterTheAppWasClosed() {
        let args = ["-withConductor", "-conductorMac", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES",
                    "-inspectAgent", "first", "-keepUnsent"]
        var app = launch(args)
        openAgents(app)
        let byField = app.textFields["Write to this agent"].firstMatch
        let field = byField.waitForExistence(timeout: 15) ? byField : app.textViews["Write to this agent"].firstMatch
        field.tap()
        field.typeText("Darken the footer a little more")
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(words(app, "Not delivered").waitForExistence(timeout: 5))
        app.terminate()

        app = launch(args)
        openAgents(app)
        XCTAssertTrue(words(app, "Darken the footer a little more").waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Retry"].exists)
        shot(app, "sheet-reopened")
        app.buttons["Discard"].firstMatch.tap()
        XCTAssertFalse(words(app, "Not delivered").waitForExistence(timeout: 1))
    }

    /// Needs a stopped agent: `CONDUCTOR_STATES`.
    func testAskForAReportSaysItFailed() throws {
        try XCTSkipIf(env["CONDUCTOR_STATES"] == nil, "set TEST_RUNNER_CONDUCTOR_STATES")
        let app = launch(["-withConductor", "-openChat", "cm"])
        let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
        if summary.waitForExistence(timeout: 15) { summary.tap() }
        let toggle = app.buttons["conductor-stopped-toggle"]
        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Stopped ·'")).firstMatch
        // The fold is remembered between launches.
        if !card.waitForExistence(timeout: 5) { app.reveal(toggle, swipes: 6).tap() }
        XCTAssertTrue(app.reveal(card, swipes: 4).exists)
        card.swipeLeft()
        app.buttons["Ask for a report"].firstMatch.tap()
        XCTAssertTrue(app.alerts["Couldn’t ask for a report"].waitForExistence(timeout: 5))
        shot(app, "report-failed")
        app.alerts.buttons["Cancel"].tap()
    }

    private func openAgents(_ app: XCUIApplication) {
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
        row.tapConductorRow()
        let summary = app.descendants(matching: .any)["conductor-summary"].firstMatch
        if summary.waitForExistence(timeout: 8) { summary.tap() }
    }
}
