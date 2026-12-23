import XCTest

/// The app icon is its own choice in Settings > Appearance, and the Default workspace wears it at once.
/// The last test leaves the simulator with the original icon.
final class AppIconUITests: XCTestCase {
    override func tearDown() { XCUIDevice.shared.appearance = .light }

    private func launch(dark: Bool = false, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-realShape", "-tab", "projects", "-sidebar.mode", "projects",
                               "-restore.chatId", "", "-splitTileIds", ""] + extra
        app.launch()
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 20))
        return app
    }

    private func shot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name; a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(name).png"))
    }

    private func openSettings(_ app: XCUIApplication) {
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["app-icon-original"].waitForExistence(timeout: 10), "the icon has its own choice")
    }

    /// A new accent draws the whole app again, which can leave Settings: come back to it.
    private func accent(_ app: XCUIApplication, _ name: String) {
        app.buttons[name].tap()
        sleep(2)
        if !app.buttons["app-icon-original"].exists { openSettings(app) }
    }

    private func leaveSettings(_ app: XCUIApplication) {
        if UIDevice.current.userInterfaceIdiom == .pad { app.buttons["Done"].firstMatch.tap() } else {
            app.buttons["Projects"].firstMatch.tap()
        }
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 10))
    }

    /// Picks an icon and answers iOS's own "You have changed the icon" notice.
    private func choose(_ app: XCUIApplication, _ id: String) {
        let b = app.buttons["app-icon-\(id)"]
        if b.isSelected { return }
        b.tap()
        for host in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let ok = host.alerts.buttons["OK"].firstMatch
            if ok.waitForExistence(timeout: 4) { ok.tap(); _ = ok.waitForNonExistence(timeout: 4); sleep(1); break }
        }
        XCTAssertTrue(selected(b))
    }

    private func selected(_ b: XCUIElement) -> Bool {
        for _ in 0..<32 {
            if b.exists, b.isSelected { return true }
            usleep(250_000)
        }
        return false
    }

    /// The colour of the switcher's badge, left of its white square.
    private func badge(_ app: XCUIApplication) -> [Int] {
        let s = app.buttons["space-switcher"].screenshot().image
        let scale = s.scale, h = s.size.height * scale
        // The 36 pt badge stands at the row's start, centred: 7 pt in from its left edge.
        let p = CGPoint(x: 7 * scale, y: h / 2)
        var px = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(s.cgImage!, in: CGRect(x: -p.x, y: -(h - p.y), width: s.size.width * scale, height: h))
        return px.prefix(3).map(Int.init)
    }

    private func near(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 14 } }
    private let dark = [0x27, 0x26, 0x2a], violet = [0x7c, 0x6c, 0xf0], teal = [0x12, 0xa5, 0x94]

    func test1TheDefaultWorkspaceWearsTheChosenIcon() {
        var app = launch()
        openSettings(app)
        choose(app, "original")
        shot("settings-original-light")
        leaveSettings(app)
        XCTAssertTrue(near(badge(app), dark), "the shipped icon, not \(badge(app))")
        shot("switcher-original-light")

        // The accent is separate: the icon stays.
        openSettings(app)
        accent(app, "pink accent")
        XCTAssertTrue(selected(app.buttons["app-icon-original"]))
        XCTAssertFalse(app.buttons["app-icon-pink"].isSelected)
        accent(app, "Default accent")
        choose(app, "violet")
        shot("settings-violet-light")
        leaveSettings(app)
        XCTAssertTrue(near(badge(app), violet), "violet at once, not \(badge(app))")
        app.buttons["space-switcher"].tap()
        XCTAssertTrue(app.buttons["New workspace…"].waitForExistence(timeout: 5))
        sleep(1)
        shot("switcher-violet-light")

        // The same after a restart, in the dark, on the home screen too.
        app.terminate()
        app = launch(dark: true)
        XCTAssertTrue(near(badge(app), violet), "still violet after a restart, not \(badge(app))")
        app.buttons["space-switcher"].tap()
        XCTAssertTrue(app.buttons["New workspace…"].waitForExistence(timeout: 5))
        sleep(1)
        shot("switcher-violet-dark")
        app.terminate()
        app = launch(dark: true)
        openSettings(app)
        shot("settings-violet-dark")
        XCUIDevice.shared.press(.home)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        _ = home.wait(for: .runningForeground, timeout: 5)
        let icon = home.icons.matching(NSPredicate(format: "label CONTAINS[c] 'superagent'")).firstMatch
        for _ in 0..<4 where !icon.isHittable { home.swipeLeft(); sleep(1) }
        sleep(1)
        shot("home-violet-dark")
    }

    func test2ARefusedChangeShowsTheIconInUse() {
        let app = launch(["-refuseAppIcon"])
        openSettings(app)
        let was = ["original", "violet"].first { app.buttons["app-icon-\($0)"].isSelected }
        XCTAssertNotNil(was)
        app.buttons["app-icon-amber"].tap()
        let note = app.staticTexts["iOS did not change the icon. This is the one in use."]
        XCTAssertTrue(note.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["app-icon-\(was!)"].isSelected)
        XCTAssertFalse(app.buttons["app-icon-amber"].isSelected)
        shot("settings-refused-light")
    }

    func test3BackToTheOriginal() {
        var app = launch(dark: true)
        openSettings(app)
        choose(app, "teal")
        leaveSettings(app)
        XCTAssertTrue(near(badge(app), teal), "teal, not \(badge(app))")
        openSettings(app)
        choose(app, "original")
        shot("settings-original-dark")
        leaveSettings(app)
        XCTAssertTrue(near(badge(app), dark), "the shipped icon again, not \(badge(app))")
        shot("switcher-original-dark")
        app.terminate()
        app = launch()
        XCTAssertTrue(near(badge(app), dark))
    }
}
