import XCTest

/// With the keyboard up in the chat beside it, the sidebar of an open iPhone Duo grew a large title and its search box
/// lay over the "Conductor" heading (2026-12-26). Nobody touches the sidebar here: only the keyboard comes, types and
/// goes, and `-pullProbe` (PullProbe.swift) looks at every frame. With and without workspaces.
@MainActor
final class SidebarKeyboardUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait; XCUIDevice.shared.appearance = .light }

    func testKeyboardLight() throws { try run("light") }
    func testKeyboardDark() throws { try run("dark", dark: true) }
    func testKeyboardWorkspacesLight() throws { try run("spaces-light", ["-withSpaces"]) }
    func testKeyboardWorkspacesDark() throws { try run("spaces-dark", dark: true, ["-withSpaces"]) }
    func testKeyboardLargestText() throws {
        try run("largest", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    /// An iPad on its side: its keyboard leaves the sidebar the least room there.
    func testKeyboardLandscape() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("The iPad's") }
        XCUIDevice.shared.orientation = .landscapeLeft
        try run("landscape", ["-withSpaces"])
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("keyboard-\(name).png"))
    }

    private func clear(_ app: XCUIApplication, _ when: String, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "\(when): another app is in front", line: line)
        let v = app.descendants(matching: .any)["pull-probe"].firstMatch.value as? String ?? ""
        print("PROBE \(when): \(v)")
        XCTAssertTrue(v.contains("search-heading="), "\(when): the probe saw the search box and the heading", line: line)
        for part in v.split(separator: " ") {
            let n = part.split(separator: "=")
            guard n.count == 2, ["search-heading", "row-heading", "search/row"].contains(String(n[0])) else { continue }
            XCTAssertLessThanOrEqual(Int(n[1]) ?? 99, 1, "\(when): \(n[0]) overlap by \(n[1]) pt in some frame", line: line)
        }
    }

    private func run(_ tag: String, dark: Bool = false, _ extra: [String] = []) throws {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-splitTileIds", "", "-noKeyboard", "-pullProbe"] + extra
        if let t = ProcessInfo.processInfo.environment["PULL_TRACE"] { app.launchEnvironment["PULL_TRACE"] = t + "-" + tag }
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        guard app.windows.firstMatch.frame.width >= 600 else { throw XCTSkip("No sidebar beside the chat here") }
        sleep(2)
        clear(app, "at rest")
        shot("\(tag)-1-rest")
        for round in 1...2 {
            app.composerField.tap()
            let up = app.keyboards.firstMatch.waitForExistence(timeout: 5)
            sleep(2)
            clear(app, "keyboard up \(round)")
            shot("\(tag)-2-up")
            guard up else { throw XCTSkip("A hardware keyboard is connected: no keyboard on screen") }
            let key = app.keys["d"].firstMatch.exists ? app.keys["d"].firstMatch : app.keys["D"].firstMatch
            guard key.exists, key.isHittable else { throw XCTSkip("Only a hardware-keyboard accessory is showing; no letter keys") }
            key.tap(); sleep(1); clear(app, "typing \(round)")
            // Dismiss through the conversation on iPad.
            // Keep the interactive dismissal on the phone to cover its moving keyboard.
            let chat = app.composerField.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0)).withOffset(CGVector(dx: 0, dy: -60))
            if UIDevice.current.userInterfaceIdiom == .pad {
                app.staticTexts["Better. Now check it on a phone."].tap()
            } else {
                chat.press(forDuration: 0.05, thenDragTo: chat.withOffset(CGVector(dx: 0, dy: 500)))
            }
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "the keyboard went")
            sleep(2)
            clear(app, "keyboard gone \(round)")
            shot("\(tag)-3-gone")
        }
    }
}
