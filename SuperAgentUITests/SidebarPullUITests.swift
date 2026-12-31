import XCTest

/// "This is when i swipe down" (2026-12-25): pulling the sidebar beside a chat drew the search box over the workspace
/// row, with the spinner in a gap above. `-pullProbe` (PullProbe.swift) looks at every frame of the pull, the refresh
/// and the way back, which a UI test cannot do during its own drag.
@MainActor
final class SidebarPullUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; XCUIDevice.shared.appearance = .light }

    private func launch(dark: Bool, phoneSearch: Bool = true, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-realShape", "-tab", "projects", "-sidebar.mode", "projects",
                               "-restore.chatId", "", "-splitTileIds", "", "-pullProbe", "-slowRefresh", "4", "-phoneSearch", phoneSearch ? "YES" : "NO"]
            + extra
        if let t = ProcessInfo.processInfo.environment["PULL_TRACE"] { app.launchEnvironment["PULL_TRACE"] = t + (dark ? "-dark" : "") }
        app.launch()
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 20))
        sleep(1)
        return app
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let device = ProcessInfo.processInfo.environment["SHOTS_DEVICE"] ?? (UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(name).png"))
    }

    private func pull(_ app: XCUIApplication, by: CGFloat, hold: TimeInterval = 0.5) {
        let sw = app.buttons["space-switcher"].frame
        let from = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: sw.minX + 100, dy: sw.maxY + 60))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: by)), withVelocity: 250, thenHoldForDuration: hold)
    }

    /// `pulled`: how far the list must have been pulled by now. Without it a drag that never reached the list passes.
    private func apart(_ app: XCUIApplication, _ when: String, pulled least: Int = 0, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "\(when): another app is in front", line: line)
        let row = app.buttons["space-switcher"], box = app.buttons["sidebar-search"]
        let sw = row.exists ? row.frame : .null
        if box.exists, !box.frame.isEmpty { XCTAssertFalse(box.frame.intersects(sw), "\(when): search \(box.frame) over the workspace row \(sw)", line: line) }
        guard let v = app.descendants(matching: .any)["pull-probe"].firstMatch.value as? String else { return XCTFail("no probe", line: line) }
        print("PROBE \(when): \(v)")
        let pulled = Self.number("pulled", in: v) ?? -1
        XCTAssertGreaterThanOrEqual(pulled, least, "\(when): the list was not pulled", line: line)
        for part in v.split(separator: " ") where part.contains("/") {
            let n = part.split(separator: "=")
            XCTAssertLessThanOrEqual(Int(n[1]) ?? 99, 1, "\(when): \(n[0]) overlap by \(n[1]) pt in some frame", line: line)
        }
    }

    private static func number(_ name: String, in v: String) -> Int? {
        v.split(separator: " ").first { $0.hasPrefix(name + "=") }.flatMap { Int($0.dropFirst(name.count + 1)) }
    }

    /// The search box and the row stay where they are while the list is pulled, refreshes and goes back.
    private func still(_ app: XCUIApplication, _ when: String, line: UInt = #line) {
        let v = app.descendants(matching: .any)["pull-probe"].firstMatch.value as? String ?? ""
        let moved = Self.number("moved", in: v) ?? 99
        XCTAssertLessThanOrEqual(moved, 3, "\(when): the search box or the row moved by \(moved) pt", line: line)
    }

    private static let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]

    func testPullLight() { run(dark: false, "light") }
    func testPullDark() { run(dark: true, "dark") }
    func testPullLargeText() { run(dark: false, "large-light", Self.large) }

    /// The phone's own Projects tab as it ships (a folded Duo, any iPhone): no search box, the row and the spinner only.
    func testPullPhoneTab() {
        let app = run(dark: false, phoneSearch: false, "tab-light")
        scroll(app)
        apart(app, "scrolled down")
        shot("tab-scrolled-light")
        app.buttons["space-switcher"].tap()
        XCTAssertTrue(app.buttons["WePush"].firstMatch.waitForExistence(timeout: 3), "the switcher opens")
        shot("tab-switcher-light")
    }

    /// Down the sidebar's own list: a swipe in the middle of an iPad scrolls Today. `back`: up again, to a pull.
    private func scroll(_ app: XCUIApplication, back: Bool = false) {
        let window = app.windows.firstMatch, x = app.buttons["space-switcher"].frame.minX + 100
        let low = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: window.frame.height * 0.7))
        let high = low.withOffset(CGVector(dx: 0, dy: -window.frame.height * 0.4))
        (back ? high : low).press(forDuration: 0.05, thenDragTo: back ? low : high, withVelocity: 600, thenHoldForDuration: 0.2)
    }

    /// Scrolled away and back, then the search box: it opens ⌘K's search and leaves the sidebar where it was.
    func testScrollAndSearch() {
        let app = launch(dark: false)
        let row = app.buttons["space-switcher"], before = row.frame
        scroll(app)
        apart(app, "scrolled down")
        let v = app.descendants(matching: .any)["pull-probe"].firstMatch.value as? String ?? ""
        XCTAssertGreaterThan(Self.number("scrolled", in: v) ?? 0, 40, "the sidebar's list scrolled")
        shot("scrolled-light")
        XCTAssertTrue(row.isHittable, "the switcher stays in reach")
        scroll(app, back: true); scroll(app, back: true)
        sleep(6)
        apart(app, "scrolled back up")
        XCTAssertEqual(row.frame.minY, before.minY, accuracy: 3, "back where it was")
        let box = app.buttons["sidebar-search"]
        XCTAssertTrue(box.isHittable, "the search box is there")
        box.tap()
        XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 5), "the box opens ⌘K's search")
        shot("search-light")
        app.buttons["palette-close"].tap()
        XCTAssertTrue(app.textFields["palette-field"].waitForNonExistence(timeout: 5), "and it closes by touch")
        XCTAssertEqual(row.frame.minY, before.minY, accuracy: 3, "the sidebar did not move")
        row.tap()
        sleep(1)
        shot("switcher-light")
    }

    /// The sidebar's search box is ⌘K's search: the field ready to type in, many projects and agents, what was said last,
    /// and a row opens its conversation. Light and dark.
    func testSearchBoxOpensQuickSearch() {
        continueAfterFailure = false
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            let app = launch(dark: dark, ["-withConductor", "-conductorMac", "-conductorMany"])
            shot("search-1-box-\(tag)")
            app.buttons["sidebar-search"].tap()
            let field = app.textFields["palette-field"]
            XCTAssertTrue(field.waitForExistence(timeout: 5), "the box opens ⌘K's search")
            XCTAssertTrue(app.buttons["palette-row"].firstMatch.waitForExistence(timeout: 5), "rows before a word is typed")
            sleep(1)
            shot("search-2-open-\(tag)")
            // No tap on the field first: it has the keyboard already.
            app.typeText("login")
            XCTAssertEqual(field.value as? String, "login", "the field was ready to type in")
            let said = app.buttons.matching(identifier: "palette-row")
                .matching(NSPredicate(format: "label CONTAINS 'lost its session'")).firstMatch
            for _ in 0..<6 where !(said.waitForExistence(timeout: 2) && said.isHittable) {
                let top = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                top.withOffset(CGVector(dx: 0, dy: 330)).press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 80)))
            }
            XCTAssertTrue(said.isHittable, "what was said is listed")
            shot("search-3-said-\(tag)")
            said.tap()
            XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the search closes")
            XCTAssertTrue(app.buttons["chat-more"].firstMatch.waitForExistence(timeout: 8), "and its conversation opens")
            shot("search-4-opened-\(tag)")
            app.terminate()
        }
    }

    @discardableResult
    private func run(dark: Bool, phoneSearch: Bool = true, _ tag: String, _ extra: [String] = []) -> XCUIApplication {
        let app = launch(dark: dark, phoneSearch: phoneSearch, extra)
        let before = app.buttons["space-switcher"].frame
        apart(app, "at rest")
        shot("rest-\(tag)")
        pull(app, by: 60)
        sleep(1)
        apart(app, "a short pull, let go", pulled: 20)
        pull(app, by: app.windows.firstMatch.frame.height * 0.55)
        shot("refresh-\(tag)")
        apart(app, "refreshing", pulled: 100)
        sleep(6)
        apart(app, "after the refresh", pulled: 100)
        still(app, "after the refresh")
        XCTAssertEqual(app.buttons["space-switcher"].frame.minY, before.minY, accuracy: 3, "back where it was")
        shot("after-\(tag)")
        return app
    }
}
