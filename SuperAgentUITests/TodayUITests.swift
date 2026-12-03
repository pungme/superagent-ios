import XCTest

/// The Today tab in the Conductor's model (2026-12-03), on the Mac's real agents (`CONDUCTOR_STATES` = a JSON
/// file of real agents, the desktop's e2e/today-real.spec.ts TODAY_DUMP). Pictures: light and dark, portrait and
/// landscape, into `SHOTS_DIR` named by `TODAY_TAG` (before / after). Every agent row lies inside the screen, and
/// a row opens its agent (no dead ends).
@MainActor
final class TodayUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let picture = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: picture)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    func testTodayOnRealAgents() throws {
        let real = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        let tag = env["TODAY_TAG"] ?? "after"
        let device = env["TODAY_DEVICE"] ?? (UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
        let orientations: [(String, UIDeviceOrientation)] = UIDevice.current.userInterfaceIdiom == .pad
            ? [("portrait", .portrait), ("landscape", .landscapeLeft)]
            : env["TODAY_LANDSCAPE"] != nil ? [("landscape", .landscapeLeft)] : [("portrait", .portrait)]
        for (oname, orientation) in orientations {
            // The simulator's own appearance (`simctl ui … appearance`, TODAY_MODE) when set: some devices ignore
            // the launch argument.
            let modes: [Bool] = env["TODAY_MODE"].map { [$0 == "dark"] } ?? [false, true]
            let viaDevice = env["TODAY_MODE"] != nil
            for dark in modes {
                XCUIDevice.shared.orientation = orientation
                let app = XCUIApplication()
                app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "activity"]
                    + (dark && !viaDevice ? ["-AppleInterfaceStyle", "Dark"] : [])
                app.launchEnvironment["CONDUCTOR_STATES"] = real
                app.launch()
                // Turn after the launch too: a device turned before it can hand back a half-turned picture.
                XCUIDevice.shared.orientation = orientation
                Thread.sleep(forTimeInterval: 2)
                let mode = dark ? "dark" : "light"
                let name = "ios-today-\(tag)-\(device)-\(oname)-\(mode)"
                // The old Today has no agent rows: wait for the screen itself, then a moment for the agents.
                XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 20))
                _ = app.descendants(matching: .any).matching(identifier: "today-agent").firstMatch.waitForExistence(timeout: 12)
                Thread.sleep(forTimeInterval: 1.5)
                shot(app, name)

                if tag != "before" {
                    // Every agent row lies inside the screen, however far down.
                    let screen = app.frame
                    let rows = app.descendants(matching: .any).matching(identifier: "today-agent")
                    XCTAssertGreaterThan(rows.count, 0, "Today lists the agents")
                    for i in 0..<rows.count {
                        let f = rows.element(boundBy: i).frame
                        if f.height < 2 { continue }
                        XCTAssertGreaterThanOrEqual(f.minX, -0.5, "row \(i) inside the screen")
                        XCTAssertLessThanOrEqual(f.maxX, screen.width + 0.5, "row \(i) inside the screen")
                    }
                }
                // Further down: Moving (running agents, long titles) and Landed today.
                let moving = app.staticTexts["Moving"].firstMatch
                for _ in 0..<8 where !(moving.exists && moving.isHittable && moving.frame.minY < app.frame.height * 0.5) { app.swipeUp() }
                if tag != "before" { shot(app, name + "-moving") }

                if tag != "before", !dark, oname == "portrait" {
                    // A row opens its agent: Today's own headline leaves the screen.
                    let first = app.descendants(matching: .any).matching(identifier: "today-agent").firstMatch
                    for _ in 0..<6 where !first.isHittable { app.swipeDown() }
                    if first.isHittable {
                        first.tap()
                        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "today-headline").firstMatch.waitForNonExistence(timeout: 8),
                                      "tapping an agent opens it")
                    }
                }
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
