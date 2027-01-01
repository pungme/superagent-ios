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

    private func launch(_ extra: [String] = [], width: CGFloat? = nil, battery: Bool = true) throws -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-withConductor", "-conductorMac", "-macApps", "1", "-sidebar.mode", "projects",
                               "-tab", "projects", "-restore.chatId", "", "-splitTileIds", ""] + (battery ? ["-withBattery"] : []) + extra
        if let shape = env["SA_REAL_SHAPE"] { app.launchEnvironment["SA_REAL_SHAPE"] = shape }
        app.launch()
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 20))
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two columns only")
        sleep(1)
        if let width { drag(app, to: width) }
        return app
    }

    /// The column's width, by a finger on its edge: a row of the list is as wide as the column.
    private func drag(_ app: XCUIApplication, to width: CGFloat) {
        let row = app.buttons["your-apps"].firstMatch, origin = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<3 where abs(row.frame.maxX - width) > 2 {
            // A finger's first points move nothing; past its own limits (280, and about 400 on an 11-inch) the column stops.
            let past = width <= 280 ? width - 35 : row.frame.maxX < width ? width + 13 : width - 13
            origin.withOffset(CGVector(dx: row.frame.maxX, dy: 420)).press(forDuration: 0.2, thenDragTo: origin.withOffset(CGVector(dx: past, dy: 420)),
                                                                           withVelocity: .slow, thenHoldForDuration: 0.2)
            sleep(1)
        }
        XCTAssertEqual(row.frame.maxX, width, accuracy: width <= 280 ? 1 : 6, "the column is as wide as asked")
    }

    /// What is seen, not what an element claims: the box around everything in `area` that is not the background, in points.
    private func ink(_ area: CGRect) -> CGRect {
        let shot = XCUIScreen.main.screenshot().image
        let size = CGSize(width: area.width * 2, height: area.height * 2), w = Int(size.width), h = Int(size.height)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        // Drawn through UIImage, so a landscape picture stored on its side comes out upright.
        let window = XCUIApplication().windows.firstMatch.frame.size
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            shot.draw(in: CGRect(x: -area.minX * 2, y: -area.minY * 2, width: window.width * 2, height: window.height * 2))
        }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        px.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(upright.cgImage!, in: CGRect(origin: .zero, size: size))
        }
        var box = CGRect.null
        for y in 0..<h { for x in 0..<w {
            let d = (0..<3).reduce(0) { $0 + abs(Int(px[(y * w + x) * 4 + $1]) - Int(px[$1])) }
            if d > 14 { box = box.union(CGRect(x: x, y: y, width: 1, height: 1)) }
        } }
        return box.isNull ? .null : CGRect(x: area.minX + box.minX / 2, y: area.minY + box.minY / 2, width: box.width / 2, height: box.height / 2)
    }

    /// One left edge with the workspace under it and one centre line with the round buttons.
    private func tidy(_ app: XCUIApplication, _ when: String, battery: Bool, line: UInt = #line) {
        let search = app.buttons["sidebar-search"].frame, space = app.buttons["space-switcher"].frame
        let column = space.minX - 16
        let status = ink(CGRect(x: column + 2, y: search.midY - 15, width: search.minX - column - 8, height: 30))
        let badge = ink(CGRect(x: column + 2, y: space.midY - 10, width: 40, height: 20))
        let first = ink(CGRect(x: column + 2, y: search.midY - 15, width: 24, height: 30))
        print("SIDEBARTOP \(when): status ink \(status) first \(first) badge ink \(badge) search \(search)")
        XCTAssertEqual(status.minX, badge.minX, accuracy: 1, "\(when): the status starts where the workspace does", line: line)
        XCTAssertEqual(first.midY, search.midY, accuracy: 1.5, "\(when): the sign is on the buttons' line", line: line)
        XCTAssertLessThan(status.maxX, search.minX - 7, "\(when): air before the search", line: line)
        let b = app.descendants(matching: .any).matching(identifier: "mac-battery").firstMatch
        XCTAssertEqual(b.exists, battery, line: line)
        if battery { XCTAssertEqual(b.frame.midY, search.midY, accuracy: 1, "\(when): the battery is on the buttons' line", line: line) }
    }

    private func bar(_ app: XCUIApplication, _ when: String, battery hasBattery: Bool = true, line: UInt = #line) {
        let search = app.buttons["sidebar-search"]
        XCTAssertTrue(search.isHittable, "\(when): the search button", line: line)
        XCTAssertEqual(search.label, "Search every conversation", line: line)
        XCTAssertLessThan(search.frame.maxY, app.buttons["space-switcher"].frame.minY + 1, "\(when): in the bar", line: line)
        let more = app.buttons["sidebar-more"], gear = app.navigationBars.buttons["Settings"].firstMatch
        XCTAssertTrue(more.exists || gear.exists, "\(when): our ⋯ or the buttons themselves, not a ⋯ of iOS's", line: line)
        let battery = app.descendants(matching: .any).matching(identifier: "mac-battery").firstMatch
        let next = more.exists ? more.frame : app.navigationBars.buttons["New chat"].firstMatch.frame
        print("SIDEBARTOP \(when): battery \(battery.exists ? battery.frame : .null) search \(search.frame) next \(next)")
        tidy(app, when, battery: hasBattery, line: line)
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

    /// The narrowest column, the usual and the widest; on the same Wi-Fi and through the relay; with a battery and without.
    func testBarAtEveryWidth() throws {
        for width in [CGFloat(280), 320, 400] { for wifi in [true, false] { for battery in [true, false] {
            let when = "\(Int(width))-\(wifi ? "wifi" : "relay")\(battery ? "" : "-nobattery")"
            let app = try launch(wifi ? ["-sameWiFiIcon"] : [], width: width, battery: battery)
            shot(when)
            bar(app, when, battery: battery)
            app.terminate()
        } } }
    }

    /// Larger and the largest text, at the narrowest and the usual width.
    func testBarAtLargerText() throws {
        for (tag, size) in [("larger", "UICTContentSizeCategoryXXXL"), ("largest", "UICTContentSizeCategoryAccessibilityXXXL")] {
            for width in [CGFloat(280), 320] { for wifi in [true, false] {
                let when = "\(Int(width))-\(wifi ? "wifi" : "relay")-\(tag)"
                let app = try launch(["-UIPreferredContentSizeCategoryName", size] + (wifi ? ["-sameWiFiIcon"] : []), width: width)
                shot(when)
                bar(app, when)
                app.terminate()
            } }
        }
    }

    /// The person's own picture (TestFlight 1.1.0): 280 pt, same Wi-Fi, 100 % on power, one decision waiting. The Wi-Fi sign
    /// stood 5 pt in, left of every row, and the search was gone into iOS's ⋯.
    func testNarrowColumnChargingOnWiFi() throws {
        let app = try launch(["-sameWiFiIcon", "-batteryCharging", "100", "-conductorOneNeeds"], width: 280)
        shot("reported")
        bar(app, "reported")
        let battery = app.descendants(matching: .any).matching(identifier: "mac-battery").firstMatch
        XCTAssertEqual(battery.label, "Mac battery 100 percent, charging")
        XCTAssertGreaterThan(battery.frame.width, 45, "the percent still fits")
    }

    /// With a second Mac paired its switch stands in the ⋯, at every width, and lies over nothing in the bar.
    func testTwoMacsSwitchInTheMore() throws {
        for width in [CGFloat(280), 400] {
            let app = try launch(["-twoMacs", "-sameWiFiIcon"], width: width)
            shot("two-macs-\(Int(width))")
            bar(app, "two Macs \(width)")
            app.buttons["sidebar-more"].tap()
            for name in ["MacBook Pro", "Mac mini"] { XCTAssertTrue(app.buttons[name].firstMatch.waitForExistence(timeout: 3), "\(name) at \(width)") }
            shot("two-macs-open-\(Int(width))")
            app.terminate()
        }
    }

    func testRowsShareTheirEdges() throws {
        let app = try launch()
        // A list row's element is the whole cell: what is seen is measured by the words, the badge and the buttons in it.
        // Many projects push a heading below the list's end, where it does not exist yet: scroll to it.
        func text(_ name: String) -> CGRect {
            let all = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", name))
            // Today, in the other column, has words of the same name.
            let seen = { all.allElementsBoundByIndex.map(\.frame).first { $0.minX < 280 && !$0.isEmpty } }
            for _ in 0..<15 {
                if let f = seen() { return f }
                app.collectionViews.firstMatch.swipeUp()
            }
            return .zero
        }
        shot("rows")
        let space = app.buttons["space-switcher"].frame, row = app.buttons["your-apps"].firstMatch.frame
        let needs = app.descendants(matching: .any).matching(identifier: "sidebar-conductor-needs").firstMatch
        let badge = needs.exists ? needs.frame : .zero
        let headings = ["Chats", "Projects"].map { ($0, text($0)) }
        print("SIDEBARTOP edges: space \(space) agents \(row) needs \(badge) headings \(headings)")
        for (name, f) in headings { XCTAssertEqual(f.minX, space.minX, accuracy: 1.5, "\(name) starts where the workspace does") }
        if !badge.isEmpty { XCTAssertEqual(row.maxX - badge.maxX, space.minX - row.minX, accuracy: 1.5, "the badge ends as far in as the rows start") }
        for f in [space, row] { XCTAssertGreaterThanOrEqual(f.height, 44, "a full touch target") }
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
