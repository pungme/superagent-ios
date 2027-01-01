import XCTest

/// Stopped agents (rules v10, 2026-12-01: the Mac's "WAITING 17" with nothing to wait on) sit in their own quiet
/// section below the rest on the phone too, folded until opened, never under Waiting. `CONDUCTOR_STATES`
/// (through `TEST_RUNNER_CONDUCTOR_STATES`) is a dump of the Mac's real agents (`CLUTTER_DUMP` in the desktop's
/// conductor-clutter-real spec: the mff-landingpage Conductor); `STOPPED_EXPECT` is how many it holds.
@MainActor
final class StoppedUITests: XCTestCase {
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

    func testStoppedAgentsHaveTheirOwnFoldedSection() throws {
        let real = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        let expect = Int(env["STOPPED_EXPECT"] ?? "6") ?? 6
        // STOPPED_ONLY=dark|light runs one scheme (the simulator's own appearance, `simctl ui … appearance`, sets it).
        for dark in [false, true] where env["STOPPED_ONLY"] == nil || env["STOPPED_ONLY"] == (dark ? "dark" : "light") {
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launchEnvironment["CONDUCTOR_STATES"] = real
            app.launch()
            let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
            if summary.waitForExistence(timeout: 20) {
                // The Conductor card counts them apart from Waiting.
                XCTAssertTrue(summary.label.contains("\(expect) stopped"), "summary: \(summary.label)")
                XCTAssertFalse(summary.label.contains("waiting"), "nothing here waits: \(summary.label)")
                shot(app, "ios-stopped-summary-\(dark ? "dark" : "light")")
                summary.tap()
            }
            // Folded: one quiet row "STOPPED 6", none of the stopped agents' cards.
            let toggle = app.buttons["conductor-stopped-toggle"]
            // The fold is remembered between launches: close it first when an earlier run left it open.
            var found = app.reveal(toggle, swipes: 20)
            if !found.exists {
                let open = app.buttons["conductor-stopped-fold"]
                // It is above us (we are scrolled to the end of an open list): scroll back up to it.
                for _ in 0..<14 where !(open.exists && open.isHittable) { app.swipeDown() }
                if open.exists && open.isHittable { open.tap() }
                found = app.reveal(toggle, swipes: 20)
            }
            if !found.exists { shot(app, "ios-stopped-debug") }
            XCTAssertTrue(found.exists, "the folded Stopped row is at the end of the list")
            XCTAssertTrue(toggle.label.contains("\(expect)"), toggle.label)
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Stopped ·'")).firstMatch.exists, "folded: no stopped card")
            shot(app, "ios-stopped-folded-\(dark ? "dark" : "light")")
            toggle.tap()
            // Opened: its header and the cards, each saying Stopped, below the Done ones.
            let fold = app.buttons["conductor-stopped-fold"]
            XCTAssertTrue(app.reveal(fold, swipes: 20).exists, "opened: the STOPPED header")
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Stopped ·'")).firstMatch.waitForExistence(timeout: 5), "stopped cards say Stopped")
            if fold.frame.minY > app.frame.height * 0.6 { app.swipeUp(velocity: .slow) }
            shot(app, "ios-stopped-open-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }
}
