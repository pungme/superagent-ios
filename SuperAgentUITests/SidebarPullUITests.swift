import XCTest

/// "This is when i swipe down" (2026-12-25): pulling the sidebar beside a chat drew the search box over the workspace
/// row, with the spinner in a gap above. `-pullProbe` (PullProbe.swift) looks at every frame of the pull, the refresh
/// and the way back, which a UI test cannot do during its own drag.
@MainActor
final class SidebarPullUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; XCUIDevice.shared.appearance = .light }

    private func launch(dark: Bool, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        let trial = ProcessInfo.processInfo.environment["TRIAL"]
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-realShape", "-tab", "projects", "-sidebar.mode", "projects",
                               "-restore.chatId", "", "-splitTileIds", "", "-pullProbe", "-slowRefresh", "4", "-phoneSearch", "YES"]
            + (trial.map { ["-sidebarTrial", $0] } ?? []) + extra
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
        let sw = app.buttons["space-switcher"].frame, box = app.searchFields.firstMatch
        if box.exists, !box.frame.isEmpty { XCTAssertFalse(box.frame.intersects(sw), "\(when): search \(box.frame) over the workspace row \(sw)", line: line) }
        guard let v = app.descendants(matching: .any)["pull-probe"].firstMatch.value as? String else { return XCTFail("no probe", line: line) }
        print("PROBE \(when): \(v)")
        let pulled = v.split(separator: " ").first { $0.hasPrefix("pulled=") }.flatMap { Int($0.dropFirst(7)) } ?? -1
        XCTAssertGreaterThanOrEqual(pulled, least, "\(when): the list was not pulled", line: line)
        for part in v.split(separator: " ") where part.contains("/") {
            let n = part.split(separator: "=")
            XCTAssertLessThanOrEqual(Int(n[1]) ?? 99, 1, "\(when): \(n[0]) overlap by \(n[1]) pt in some frame", line: line)
        }
    }

    func testPullLight() { run(dark: false) }
    func testPullDark() { run(dark: true) }

    private func run(dark: Bool) {
        let tag = dark ? "dark" : "light"
        let app = launch(dark: dark)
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
        apart(app, "after the refresh")
        XCTAssertEqual(app.buttons["space-switcher"].frame.minY, before.minY, accuracy: 1, "back where it was")
        shot("after-\(tag)")
    }
}
