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

    /// A workspace in the switcher's menu (its circle beside the name carries the same name).
    private func menuItem(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'space-avatar-')", name)).firstMatch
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
        XCTAssertTrue(menuItem(app, "Hobby").waitForExistence(timeout: 5))
        XCTAssertTrue(menuItem(app, "WePush").exists)
        XCTAssertTrue(app.buttons["New workspace…"].exists)
        shot(app, "menu-\(tag)")
        menuItem(app, "Hobby").tap()

        XCTAssertTrue(wait(app, "staging deploy"), "Hobby shows its project")
        XCTAssertTrue(wait(app, "Tighten the hero copy", present: false), "and not Work's")
        XCTAssertTrue(wait(app, "Plan the week"))
        XCTAssertTrue(wait(app, "Draft the launch post", present: false))
        shot(app, "hobby-\(tag)")

        shot(app, "hobby-final-\(tag)")
    }

    // The circles: one per workspace, named for VoiceOver, the one on screen selected, one tap switches.
    func testAvatarsSwitchInOneTapLight() { avatars(dark: false) }
    func testAvatarsSwitchInOneTapDark() { avatars(dark: true) }

    private func avatars(dark: Bool) {
        let tag = dark ? "dark" : "light"
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-withSpaces", "-realShape", "-manySpaces",
                               "-tab", "projects", "-sidebar.mode", "projects"] + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launch()
        let switcher = app.buttons["space-switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 15))
        let names = ["default": "Default", "wepush": "WePush", "hobby": "Hobby", "work": "Work",
                     "film": "Film festival submissions and distribution", "music": "Music"]
        for (id, name) in names {
            let a = app.buttons["space-avatar-\(id)"]
            XCTAssertTrue(a.exists, "a circle for \(name)")
            XCTAssertEqual(a.label, name, "named for VoiceOver")
        }
        XCTAssertTrue(app.buttons["space-avatar-default"].isSelected, "the workspace on screen is selected")
        XCTAssertFalse(app.buttons["space-avatar-hobby"].isSelected)
        shot(app, "avatars-default-\(tag)")

        app.buttons["space-avatar-hobby"].tap()
        XCTAssertTrue(wait(app, "Workspace: Hobby"), "one tap switches")
        XCTAssertTrue(app.buttons["space-avatar-hobby"].isSelected)
        XCTAssertFalse(app.buttons["space-avatar-default"].isSelected)
        XCTAssertTrue(wait(app, "garden-notes"), "Hobby's projects")
        XCTAssertTrue(wait(app, "mff-landingpage", present: false), "not Default's")
        shot(app, "avatars-hobby-\(tag)")

        // The long name: further along the row (it scrolls), the name beside it truncates.
        app.buttons["space-avatar-film"].tap()
        XCTAssertTrue(wait(app, "Workspace: Film festival"))
        XCTAssertTrue(app.buttons["space-avatar-film"].isHittable, "the selected circle is in view")
        shot(app, "avatars-long-\(tag)")

        // The name still opens the menu with every workspace and the ways to manage them.
        switcher.tap()
        XCTAssertTrue(app.buttons["New workspace…"].waitForExistence(timeout: 5))
        XCTAssertTrue(menuItem(app, "Default").exists)
        shot(app, "avatars-menu-\(tag)")
    }
}
