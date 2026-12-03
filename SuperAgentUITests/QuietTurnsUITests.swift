import XCTest

/// Superagent's notices in the Conductor's chat on the phone (2026-12-01): a heartbeat showed as
/// its whole prompt, then Main's "Nothing new for you…" as a bubble. Run on the user's real
/// Conductor log through `CONDUCTOR_EVENTS` (TEST_RUNNER_CONDUCTOR_EVENTS); `SHOTS_DIR` keeps the
/// screenshots (`SHOTS_TAG` names them). Without a real log it checks nothing.
@MainActor
final class QuietTurnsUITests: XCTestCase {
    func testNoHeartbeatPromptOrNothingNewBubble() throws {
        let env = ProcessInfo.processInfo.environment
        guard let real = env["CONDUCTOR_EVENTS"] else { throw XCTSkip("set CONDUCTOR_EVENTS") }
        let tag = env["SHOTS_TAG"] ?? "after"
        for dark in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launchEnvironment["CONDUCTOR_EVENTS"] = real
            app.launch()
            let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
            row.tapConductorRow()
            let folded = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Checked on the agents")).firstMatch
            XCTAssertTrue(folded.waitForExistence(timeout: 20), "the 23:46 heartbeat reads as one quiet line")
            sleep(3)
            for bad in ["heartbeat: nothing happened", "Say nothing to the person", "Nothing new for you", "[quiet]", "[Superagent]"] {
                XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", bad)).firstMatch.exists, bad)
            }
            if let dir = env["SHOTS_DIR"] {
                try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("phone-quiet-\(tag)-\(dark ? "dark" : "light").png"))
            }
            app.terminate()
        }
    }
}
