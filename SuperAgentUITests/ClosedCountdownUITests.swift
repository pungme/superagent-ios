import XCTest

/// The Closed list says when the Mac's cleanup deletes each agent (2026-12-03, "in closed maybe we
/// show auto delete in x days"), on real agents: TEST_RUNNER_CONDUCTOR_STATES = the desktop's
/// `e2e/conductor-closed-countdown-real.spec.ts` COUNTDOWN_DUMP. SHOTS_DIR saves the pictures.
@MainActor
final class ClosedCountdownUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    private func openClosed(days: Int, dark: Bool) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
            + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launchEnvironment["CONDUCTOR_STATES"] = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        app.launchEnvironment["CONDUCTOR_CLEANUP_DAYS"] = String(days)
        app.launchEnvironment["CONDUCTOR_CLEANUP_ASKS"] = "1"
        app.launch()
        let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
        if summary.waitForExistence(timeout: 20) { summary.tap() }
        let closed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Closed'")).firstMatch
        XCTAssertTrue(closed.waitForExistence(timeout: 20), "the Closed filter")
        closed.tap()
        return app
    }

    func testClosedSaysWhenItGoes() throws {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        for dark in [false, true] {
            let app = try openClosed(days: 30, dark: dark)
            let rule = app.staticTexts["closed-rule"]
            XCTAssertTrue(rule.waitForExistence(timeout: 10))
            XCTAssertEqual(rule.label, "Closed agents are deleted after 30 days (asks first)")
            let words = app.staticTexts.matching(identifier: "agent-cleanup-word")
            XCTAssertTrue(words.firstMatch.waitForExistence(timeout: 10), "a closed card says when it goes")
            let labels = words.allElementsBoundByIndex.map { $0.label }
            XCTAssertTrue(labels.allSatisfy { $0.hasPrefix("deletes ") || $0.hasPrefix("kept: ") || $0 == "waits for your OK" }, "\(labels)")
            shot(app, "\(device)-closed-on-\(dark ? "dark" : "light")")
            app.swipeUp(velocity: .slow)
            shot(app, "\(device)-closed-on-scrolled-\(dark ? "dark" : "light")")
            app.terminate()
        }
        // Off: the rule says so and no card counts down.
        let app = try openClosed(days: 0, dark: false)
        let rule = app.staticTexts["closed-rule"]
        XCTAssertTrue(rule.waitForExistence(timeout: 10))
        XCTAssertEqual(rule.label, "Kept until you delete them")
        XCTAssertFalse(app.staticTexts.matching(identifier: "agent-cleanup-word").firstMatch.exists)
        shot(app, "\(device)-closed-off-light")
    }
}
