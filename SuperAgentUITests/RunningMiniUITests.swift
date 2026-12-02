import XCTest

/// The agent cards' mini "running" row (2026-12-01): an agent's sub-agents and background tasks by name, as the
/// Mac's card and its opened "Running in background" strip show them. `CONDUCTOR_STATES` (through
/// `TEST_RUNNER_CONDUCTOR_STATES`) is a dump of the Mac's real agents (`RUNMINI_DUMP` in the desktop's
/// conductor-running-mini-real spec); `RUNMINI_AGENT` names the agent to look at, `RUNMINI_EXPECT` how many
/// chips it shows (0 = no row at all), `RUNMINI_TAG` names the pictures in `SHOTS_DIR`.
@MainActor
final class RunningMiniUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    func testTheRunningRowOnAnAgentCard() throws {
        let real = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        let agent = env["RUNMINI_AGENT"] ?? "Creators discovery"
        let expect = Int(env["RUNMINI_EXPECT"] ?? "3") ?? 3
        let tag = env["RUNMINI_TAG"] ?? "phone"
        for dark in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launchEnvironment["CONDUCTOR_STATES"] = real
            app.launch()
            let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
            if summary.waitForExistence(timeout: 20) { summary.tap() }
            let title = app.reveal(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", agent)).firstMatch, swipes: 14)
            XCTAssertTrue(title.exists, "the agent's card is in the list")
            let row = app.descendants(matching: .any).matching(identifier: "agent-row")
                .containing(NSPredicate(format: "label CONTAINS %@", agent)).firstMatch
            let chips = row.descendants(matching: .any).matching(identifier: "agent-running-chip")
            if expect == 0 {
                sleep(1)
                XCTAssertEqual(chips.count, 0, "nothing runs: no row")
                XCTAssertFalse(row.descendants(matching: .any).matching(identifier: "agent-running").firstMatch.exists)
            } else {
                XCTAssertTrue(chips.firstMatch.waitForExistence(timeout: 10))
                XCTAssertGreaterThanOrEqual(chips.count, 1)
                XCTAssertLessThanOrEqual(chips.count, min(expect, 3))
            }
            // Put the card in the middle of the screen for the picture.
            if title.frame.minY > app.frame.height * 0.7 { app.swipeUp(velocity: .slow) }
            shot(app, "ios-\(tag)-\(dark ? "dark" : "light")")
            if expect > 0 && !dark {
                chips.firstMatch.tap()
                sleep(2)
                shot(app, "ios-\(tag)-chip-tap")
                XCTAssertFalse(chips.firstMatch.isHittable, "a chip opens the agent")
            }
            app.terminate()
        }
    }
}
