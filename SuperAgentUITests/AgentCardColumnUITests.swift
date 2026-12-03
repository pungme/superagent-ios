import XCTest

/// Agent cards keep one width (2026-12-03, the Duo's split view: cards with a long status pill, a picture row or a
/// branch chip drew wider than the rest, reached the column's edge and ran under the floating toolbar).
/// Runs on the Mac's real agents (`CONDUCTOR_STATES`). Every `agent-row` has the same width, lies inside the
/// screen with equal margins, and the keyboard open changes nothing. Pictures to `SHOTS_DIR`, named by
/// `CARDS_TAG` (before / after) and `CARDS_DEVICE`.
@MainActor
final class AgentCardColumnUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ name: String) {
        // The app's own picture, turned as the app is (the screen's one comes sideways in landscape).
        let picture = XCUIApplication().screenshot()
        let a = XCTAttachment(screenshot: picture)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    func testCardsShareOneWidth() throws {
        let real = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        let tag = env["CARDS_TAG"] ?? "after"
        let device = env["CARDS_DEVICE"] ?? (UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
        let orientations: [(String, UIDeviceOrientation)] = env["CARDS_PORTRAIT_ONLY"] != nil ? [("portrait", .portrait)]
            : env["CARDS_LANDSCAPE_ONLY"] != nil ? [("landscape", .landscapeLeft)]
            : [("portrait", .portrait), ("landscape", .landscapeLeft)]
        for (oname, orientation) in orientations {
            let modes: [Bool] = env["CARDS_MODE"].map { [$0 == "dark"] } ?? [false, true]
            let viaDevice = env["CARDS_MODE"] != nil
            for dark in modes {
                XCUIDevice.shared.orientation = orientation
                let app = XCUIApplication()
                app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
                    + (dark && !viaDevice ? ["-AppleInterfaceStyle", "Dark"] : [])
                app.launchEnvironment["CONDUCTOR_STATES"] = real
                app.launch()
                XCUIDevice.shared.orientation = orientation
                let header = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' agents'")).firstMatch
                if header.waitForExistence(timeout: 20) { header.tap() }
                let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
                XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "the agents are listed")
                Thread.sleep(forTimeInterval: 1.5)
                let name = "ios-cards-\(tag)-\(device)-\(oname)-\(dark ? "dark" : "light")"
                shot(name)
                check(app, rows, name)
                // Further down, then once more with the keyboard open (the search field).
                for _ in 0..<3 { app.swipeUp() }
                check(app, rows, name + " scrolled")
                shot(name + "-scrolled")
                var field = app.searchFields.firstMatch
                if !field.waitForExistence(timeout: 2) { for _ in 0..<8 { app.swipeDown() }; field = app.searchFields.firstMatch }
                if field.waitForExistence(timeout: 3) {
                    field.tap()
                    Thread.sleep(forTimeInterval: 1)
                    shot(name + "-keyboard")
                    check(app, rows, name + " keyboard")
                }
                app.terminate()
            }
        }
    }

    /// One width for every card, equal margins either side, none past the screen.
    private func check(_ app: XCUIApplication, _ rows: XCUIElementQuery, _ what: String) {
        let screen = app.frame
        var widths: [CGFloat] = [], lefts: [CGFloat] = [], rights: [CGFloat] = []
        for i in 0..<rows.count {
            let f = rows.element(boundBy: i).frame
            if f.height < 2 || f.maxY < 0 || f.minY > screen.height { continue }
            XCTAssertGreaterThanOrEqual(f.minX, -0.5, "\(what): row \(i) inside the screen")
            XCTAssertLessThanOrEqual(f.maxX, screen.width + 0.5, "\(what): row \(i) inside the screen")
            widths.append(f.width.rounded()); lefts.append(f.minX.rounded()); rights.append(f.maxX.rounded())
        }
        XCTAssertGreaterThan(widths.count, 0, "\(what): cards on screen")
        XCTAssertEqual(Set(widths).count, 1, "\(what): every card one width \(widths)")
        XCTAssertEqual(Set(lefts).count, 1, "\(what): every card one left edge \(lefts)")
        XCTAssertEqual(Set(rights).count, 1, "\(what): every card one right edge \(rights)")
    }
}
