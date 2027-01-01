import XCTest

/// The top of the sidebar beside a chat ("we can make this as a button and put it on the top right", "tidy up this part
/// please", 2027-01-01): the search is a round button in the bar, nothing in the bar lies over anything else, and the
/// workspace, "Your agents", the Conductor heading and the project rows share their edges.
@MainActor
final class SidebarTopUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; XCUIDevice.shared.appearance = .light }

    private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-withBattery", "-withConductor", "-conductorMac", "-macApps", "1", "-sidebar.mode", "projects",
                               "-tab", "projects", "-restore.chatId", "", "-splitTileIds", ""] + extra
        app.launch()
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 20))
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two columns only")
        sleep(1)
        return app
    }

    private func bar(_ app: XCUIApplication, _ when: String, line: UInt = #line) {
        let search = app.buttons["sidebar-search"]
        XCTAssertTrue(search.isHittable, "\(when): the search button", line: line)
        XCTAssertEqual(search.label, "Search every conversation", line: line)
        XCTAssertLessThan(search.frame.maxY, app.buttons["space-switcher"].frame.minY + 1, "\(when): in the bar", line: line)
        let more = app.buttons["sidebar-more"], gear = app.navigationBars.buttons["Settings"].firstMatch
        XCTAssertTrue(more.exists || gear.exists, "\(when): Settings in reach", line: line)
        let battery = app.descendants(matching: .any).matching(identifier: "mac-battery").firstMatch
        XCTAssertTrue(battery.exists, "\(when): the battery", line: line)
        let next = more.exists ? more.frame : app.navigationBars.buttons["New chat"].firstMatch.frame
        print("SIDEBARTOP \(when): battery \(battery.frame) search \(search.frame) next \(next)")
        XCTAssertLessThanOrEqual(battery.frame.maxX, search.frame.minX, "\(when): battery clear of the search", line: line)
        XCTAssertLessThanOrEqual(search.frame.maxX, next.minX + 1, "\(when): search clear of the next button", line: line)
    }

    func testBarAtEveryWidthAndTextSize() throws {
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityL"] {
            let app = try launch(["-UIPreferredContentSizeCategoryName", size])
            bar(app, "\(size) as opened")
            let edge = app.buttons["space-switcher"].frame.minX
            let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            // The column as narrow, then as wide, as a finger can make it.
            for (name, to) in [("narrow", 220.0), ("wide", 480.0)] {
                let at = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'ToggleSidebar'")).firstMatch.frame.maxX + 10
                origin.withOffset(CGVector(dx: at, dy: 420)).press(forDuration: 0.3, thenDragTo: origin.withOffset(CGVector(dx: to, dy: 420)),
                                                                  withVelocity: .slow, thenHoldForDuration: 0.3)
                sleep(1)
                bar(app, "\(size) \(name)")
                XCTAssertEqual(app.buttons["space-switcher"].frame.minX, edge, accuracy: 1)
            }
            app.terminate()
        }
    }

    func testRowsShareTheirEdges() throws {
        let app = try launch()
        let space = app.buttons["space-switcher"].frame, agents = app.buttons["your-apps"].firstMatch.frame
        let heading = app.descendants(matching: .any).matching(identifier: "conductor-header").firstMatch.frame
        let card = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch.frame
        print("SIDEBARTOP edges: space \(space) agents \(agents) heading \(heading) card \(card)")
        for (name, f) in [("Your agents", agents), ("CONDUCTOR", heading), ("a Conductor card", card)] {
            XCTAssertEqual(f.minX, space.minX, accuracy: 1, "\(name) starts where the workspace does")
            XCTAssertEqual(f.maxX, agents.maxX, accuracy: 1, "\(name) ends where the others do")
        }
        for f in [space, agents] { XCTAssertGreaterThanOrEqual(f.height, 44, "a full touch target") }
    }

    /// The button opens ⌘K's search, ready to type, and closing it leaves the sidebar as it was.
    func testSearchOpensAndCloses() throws {
        let app = try launch()
        let before = app.buttons["space-switcher"].frame
        app.buttons["sidebar-search"].tap()
        let field = app.textFields["palette-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("login")
        XCTAssertEqual(field.value as? String, "login", "ready to type in")
        app.buttons["palette-close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["space-switcher"].frame, before)
    }
}
