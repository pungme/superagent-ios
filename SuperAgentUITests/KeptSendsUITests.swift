import XCTest

/// What a failed send looks like in the four places that used to lose the words (code audit B1). The harness's
/// Mac never answers (`-askMac timeout`). `TEST_RUNNER_CONDUCTOR_STATES` puts real agents behind the sheet.
@MainActor
final class KeptSendsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func launch(_ args: [String], dark: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-tab", "projects", "-askMac", "timeout"] + args
            + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        if let real = env["CONDUCTOR_STATES"] { app.launchEnvironment["CONDUCTOR_STATES"] = real }
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ dark: Bool) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(dark ? "dark" : "light")"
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
        for dark in [false, true] {
            let app = launch(["-openChat", "c1", "-draft:c1", ""], dark: dark)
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
            shot(app, "composer-kept", dark)

            app.buttons["queue-put-back"].tap()
            XCTAssertEqual(app.composerField.value as? String, "Then run the tests on a phone")
            XCTAssertFalse(words(app, "Not confirmed").exists)
        }
    }

    func testTheAgentSheetKeepsWhatWasWritten() {
        for dark in [false, true] {
            let app = launch(["-withConductor", "-conductorMac", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES",
                              "-inspectAgent", "first"], dark: dark)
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
            shot(app, "sheet-kept", dark)
        }
    }

    /// Needs a stopped agent: `CONDUCTOR_STATES`.
    func testAskForAReportSaysItFailed() throws {
        try XCTSkipIf(env["CONDUCTOR_STATES"] == nil, "set TEST_RUNNER_CONDUCTOR_STATES")
        for dark in [false, true] {
            let app = launch(["-withConductor", "-openChat", "cm"], dark: dark)
            let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
            if summary.waitForExistence(timeout: 15) { summary.tap() }
            let toggle = app.buttons["conductor-stopped-toggle"]
            if app.reveal(toggle, swipes: 6).exists { toggle.tap() }
            let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Stopped ·'")).firstMatch
            XCTAssertTrue(app.reveal(card, swipes: 4).exists)
            card.swipeLeft()
            app.buttons["Ask for a report"].firstMatch.tap()
            XCTAssertTrue(app.alerts["Report not asked for"].waitForExistence(timeout: 5))
            shot(app, "report-failed", dark)
            app.alerts.buttons["Cancel"].tap()
        }
    }

    private func openAgents(_ app: XCUIApplication) {
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
        row.tapConductorRow()
        let summary = app.descendants(matching: .any)["conductor-summary"].firstMatch
        if summary.waitForExistence(timeout: 8) { summary.tap() }
    }
}
