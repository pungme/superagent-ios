import XCTest

/// The sidebar's sticky foot (workspaces and usage) stays in sight above the keyboard (2026-12-22, the person, an iPad
/// photo: "when keyboard show up it covers it. Can we have it sticky"). An iPad with the sidebar beside a chat and a
/// keyboard up: the foot ends above the keyboard, and the list's rows end above the foot.
/// The simulators here keep a hardware keyboard connected (only its strip shows), so `-fakeKeyboard` stands in for a
/// 400 pt on-screen keyboard. Light and dark; `SHOTS_DIR` keeps the screenshots.
@MainActor
final class SidebarFootKeyboardUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    private static let keyboard: CGFloat = 400

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("foot-\(device)-\(name).png"))
    }

    private func launch(dark: Bool, keyboard: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-tab", "projects", "-restore.chatId", "", "-noKeyboard"]
            + (keyboard ? ["-fakeKeyboard", "\(Int(Self.keyboard))"] : [])
        app.launch()
        return app
    }

    func testFootStaysAboveTheKeyboard() {
        for dark in [false, true] {
            let app = launch(dark: dark, keyboard: true)
            let foot = app.descendants(matching: .any)["space-switcher"].firstMatch
            XCTAssertTrue(foot.waitForExistence(timeout: 15), "the sidebar's foot shows")
            let bottom = app.windows.firstMatch.frame.maxY
            let deadline = Date().addingTimeInterval(8)
            while foot.frame.maxY > bottom - Self.keyboard + 1, Date() < deadline { Thread.sleep(forTimeInterval: 0.3) }
            XCTAssertLessThanOrEqual(foot.frame.maxY, bottom - Self.keyboard + 1, "the foot ends above the keyboard")
            XCTAssertTrue(foot.isHittable, "the foot is on screen above the keyboard")
            shot(app, "keyboard-\(dark ? "dark" : "light")")
            app.terminate()

            // No keyboard: the foot sits at the bottom as before.
            let rest = launch(dark: dark, keyboard: false)
            let f = rest.descendants(matching: .any)["space-switcher"].firstMatch
            XCTAssertTrue(f.waitForExistence(timeout: 15))
            Thread.sleep(forTimeInterval: 2)
            XCTAssertGreaterThan(f.frame.maxY, rest.windows.firstMatch.frame.maxY - 160, "without a keyboard the foot is at the bottom")
            shot(rest, "rest-\(dark ? "dark" : "light")")
            rest.terminate()
        }
    }
}
