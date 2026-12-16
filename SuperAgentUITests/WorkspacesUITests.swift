import XCTest

/// The Mac's workspaces on the phone: a switcher at the top, and the projects, chats and Favorites
/// below it are the selected workspace's only.
final class WorkspacesUITests: XCTestCase {
    private func launch(dark: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-tab", "projects", "-sidebar.mode", "projects"]
            + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launch()
        return app
    }

    /// Any element whose label holds the text (a row's label is its title, project and preview together).
    private func has(_ app: XCUIApplication, _ text: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists
    }

    private func wait(_ app: XCUIApplication, _ text: String, present: Bool = true) -> Bool {
        for _ in 0..<20 {
            if has(app, text) == present { return true }
            usleep(250_000)
        }
        return false
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testSwitchingWorkspaceScopesTheSidebarLight() { run(dark: false) }
    func testSwitchingWorkspaceScopesTheSidebarDark() { run(dark: true) }

    private func run(dark: Bool) {
        let tag = dark ? "dark" : "light"
        let app = launch(dark: dark)
        let switcher = app.buttons["space-switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 15), "the switcher is at the top")
        XCTAssertTrue(switcher.label.contains("Work"))

        // Work: its projects and favorites; Hobby's project and favorites are not there.
        XCTAssertTrue(wait(app, "Tighten the hero copy"))
        XCTAssertTrue(wait(app, "staging deploy", present: false), "another workspace's project stays out")
        XCTAssertTrue(wait(app, "Draft the launch post"), "its own favorite is listed")
        XCTAssertTrue(wait(app, "Plan the week", present: false), "another workspace's favorite is not")
        shot(app, "work-\(tag)")

        // The menu lists every workspace and the ways to manage them.
        switcher.tap()
        XCTAssertTrue(app.buttons["Hobby"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["WePush"].exists)
        XCTAssertTrue(app.buttons["New workspace…"].exists)
        shot(app, "menu-\(tag)")
        app.buttons["Hobby"].tap()

        XCTAssertTrue(wait(app, "staging deploy"), "Hobby shows its project")
        XCTAssertTrue(wait(app, "Tighten the hero copy", present: false), "and not Work's")
        XCTAssertTrue(wait(app, "Plan the week"))
        XCTAssertTrue(wait(app, "Draft the launch post", present: false))
        shot(app, "hobby-\(tag)")

        shot(app, "hobby-final-\(tag)")
    }
}
