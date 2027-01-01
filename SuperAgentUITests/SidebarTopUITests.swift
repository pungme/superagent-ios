import XCTest

/// The top of the sidebar beside a chat ("we can make this as a button and put it on the top right", "tidy up this part
/// please", 2027-01-01): the search is a round button in the bar, nothing in the bar lies over anything else, and the
/// workspace, "Your agents", the Conductor heading and the project rows share their edges.
/// Pictures: `TEST_RUNNER_SHOTS_DIR=<folder>`, `TEST_RUNNER_SHOTS_NAME` before each name (dark: `simctl ui <udid> appearance dark`).
/// `TEST_RUNNER_SA_REAL_SHAPE=<file>`: workspaces, projects and chats from a file, for a long name and many projects.
@MainActor
final class SidebarTopUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private let env = ProcessInfo.processInfo.environment
    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot(), a = XCTAttachment(screenshot: s)
        a.name = name; a.lifetime = .keepAlways; add(a)
        guard let dir = env["SHOTS_DIR"] else { return }
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\((env["SHOTS_NAME"] ?? "") + name).png"))
    }

    private func launch(_ extra: [String] = []) throws -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-withBattery", "-withConductor", "-conductorMac", "-macApps", "1", "-sidebar.mode", "projects",
                               "-tab", "projects", "-restore.chatId", "", "-splitTileIds", ""] + extra
        if let shape = env["SA_REAL_SHAPE"] { app.launchEnvironment["SA_REAL_SHAPE"] = shape }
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
        XCTAssertTrue(more.exists || gear.exists, "\(when): our ⋯ or the buttons themselves, not a ⋯ of iOS's", line: line)
        let battery = app.descendants(matching: .any).matching(identifier: "mac-battery").firstMatch
        XCTAssertTrue(battery.exists, "\(when): the battery", line: line)
        let next = more.exists ? more.frame : app.navigationBars.buttons["New chat"].firstMatch.frame
        print("SIDEBARTOP \(when): battery \(battery.frame) search \(search.frame) next \(next)")
        XCTAssertLessThanOrEqual(battery.frame.maxX, search.frame.minX, "\(when): battery clear of the search", line: line)
        XCTAssertLessThanOrEqual(search.frame.maxX, next.minX + 1, "\(when): search clear of the next button", line: line)
        if more.exists {
            more.tap()
            for name in ["New chat", "Settings"] {
                // The keyboard shortcuts have hidden buttons of these names, with no size.
                let item = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.first { $0.isHittable }
                XCTAssertNotNil(item, "\(when): \(name) is in the ⋯", line: line)
            }
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.9)).tap()
            XCTAssertTrue(search.waitForExistence(timeout: 3) && search.isHittable, line: line)
        } else {
            for name in ["New chat", "Settings"] { XCTAssertTrue(app.navigationBars.buttons[name].firstMatch.isHittable, "\(when): \(name)", line: line) }
        }
    }

    func testBarAtEveryWidthAndTextSize() throws {
        for size in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityL"] {
            let app = try launch(["-UIPreferredContentSizeCategoryName", size])
            let tag = size.hasSuffix("AccessibilityL") ? "large-" : ""
            bar(app, "\(size) as opened")
            shot("\(tag)opened")
            let edge = app.buttons["space-switcher"].frame.minX
            let origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
            // The column as narrow, then as wide, as a finger can make it.
            for (name, to) in [("narrow", 220.0), ("wide", 480.0)] {
                let at = app.navigationBars.buttons.matching(NSPredicate(format: "identifier == 'ToggleSidebar'")).firstMatch.frame.maxX + 10
                origin.withOffset(CGVector(dx: at, dy: 420)).press(forDuration: 0.3, thenDragTo: origin.withOffset(CGVector(dx: to, dy: 420)),
                                                                  withVelocity: .slow, thenHoldForDuration: 0.3)
                sleep(1)
                bar(app, "\(size) \(name)")
                shot("\(tag)\(name)")
                XCTAssertEqual(app.buttons["space-switcher"].frame.minX, edge, accuracy: 1)
            }
            app.terminate()
        }
    }

    /// The same-Wi-Fi sign at normal, larger and the largest text: it changes nothing about the buttons and lies clear of
    /// the search, and through the relay there is none.
    func testWiFiSignLeavesTheButtons() throws {
        for (tag, size) in [("normal", "UICTContentSizeCategoryL"), ("larger", "UICTContentSizeCategoryXXXL"), ("largest", "UICTContentSizeCategoryAccessibilityXXXL")] {
            for wifi in [true, false] {
                let when = "\(wifi ? "wifi" : "relay")-\(tag)"
                let app = try launch(["-UIPreferredContentSizeCategoryName", size] + (wifi ? ["-sameWiFiIcon"] : []))
                shot(when)
                bar(app, when)
                let sign = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Connected on the same Wi-Fi'")).firstMatch
                XCTAssertEqual(sign.exists, wifi, "\(when): the Wi-Fi sign")
                if sign.exists {
                    print("SIDEBARTOP \(when): sign \(sign.frame)")
                    XCTAssertLessThanOrEqual(sign.frame.maxX, app.buttons["sidebar-search"].frame.minX, "\(when): the sign clear of the search")
                }
                app.terminate()
            }
        }
    }

    func testRowsShareTheirEdges() throws {
        let app = try launch()
        // A list row's element is the whole cell: what is seen is measured by the words, the badge and the buttons in it.
        func text(_ name: String) -> CGRect { app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", name)).firstMatch.frame }
        let space = app.buttons["space-switcher"].frame, row = app.buttons["your-apps"].firstMatch
        let headings = ["Chats", "Projects", "Pinned"].map { ($0, text($0)) }
        let badge = app.descendants(matching: .any).matching(identifier: "sidebar-conductor-needs").firstMatch.frame
        print("SIDEBARTOP edges: space \(space) agents \(row.frame) needs \(badge) headings \(headings)")
        for (name, f) in headings where !f.isEmpty { XCTAssertEqual(f.minX, space.minX, accuracy: 1.5, "\(name) starts where the workspace does") }
        XCTAssertFalse(headings.allSatisfy { $0.1.isEmpty }, "a heading was measured")
        if !badge.isEmpty { XCTAssertEqual(row.frame.maxX - badge.maxX, space.minX - row.frame.minX, accuracy: 1.5, "the badge ends as far in as the rows start") }
        for f in [space, row.frame] { XCTAssertGreaterThanOrEqual(f.height, 44, "a full touch target") }
        shot("rows")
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
        shot("search-open")
        app.buttons["palette-close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        XCTAssertEqual(app.buttons["space-switcher"].frame, before)
        shot("search-closed")
    }
}
