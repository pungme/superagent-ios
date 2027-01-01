import XCTest

/// The Mac's workspaces on the phone: a switcher at the top, and the projects, chats and Favorites
/// below it are the selected workspace's only.
final class WorkspacesUITests: XCTestCase {
    private func launch(dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-tab", "projects", "-sidebar.mode", "projects", "-restore.chatId", "", "-splitTileIds", ""]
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
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let device = ProcessInfo.processInfo.environment["SHOTS_DEVICE"]
            ?? (UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
        // The screen's own picture: the app's is cut off on an iPad turned sideways. (An unfolded Duo gives black: use simctl.)
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ios-\(device)-\(name).png"))
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait; XCUIDevice.shared.appearance = .light }

    /// A workspace in the switcher's menu.
    private func menuItem(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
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

    /// "When new normal chat in a different workspace, it create a new chat in another workspace" (2026-12-26):
    /// the phone is on Hobby, the Mac on Work. The new chat opens, is listed in Hobby and not in Work.
    func testNewChatStaysInTheWorkspaceLight() { newChat(dark: false) }
    func testNewChatStaysInTheWorkspaceDark() { newChat(dark: true) }

    private func newChat(dark: Bool) {
        let tag = dark ? "dark" : "light"
        let app = launch(dark: dark)
        let switcher = app.buttons["space-switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 15))
        // A chat's row, not the buttons that make one.
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New chat' AND NOT label IN {'New chat', 'New chat in Chats'}"))
        let work = rows.count
        switcher.tap()
        XCTAssertTrue(menuItem(app, "Hobby").waitForExistence(timeout: 5))
        menuItem(app, "Hobby").tap()
        XCTAssertTrue(wait(app, "staging deploy"))
        let hobby = rows.count
        shot(app, "new-chat-1-hobby-before-\(tag)")
        app.buttons["New chat in Chats"].tap()
        XCTAssertTrue(switcher.waitForNonExistence(timeout: 10), "the new chat opens")
        sleep(1)
        shot(app, "new-chat-2-open-\(tag)")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(switcher.waitForExistence(timeout: 10))
        sleep(1)
        shot(app, "new-chat-3-hobby-after-\(tag)")
        XCTAssertEqual(rows.count, hobby + 1, "once, in the workspace it was started in")
        switcher.tap()
        XCTAssertTrue(menuItem(app, "Work").waitForExistence(timeout: 5))
        menuItem(app, "Work").tap()
        XCTAssertTrue(wait(app, "Tighten the hero copy"))
        shot(app, "new-chat-4-work-\(tag)")
        XCTAssertEqual(rows.count, work, "and not in the Mac's")
    }

    /// Real-shaped names and Conductors, with the arguments given on top.
    private func shaped(_ extra: [String], dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-withSpaces", "-realShape",
                               "-tab", "projects", "-sidebar.mode", "projects", "-restore.chatId", "", "-splitTileIds", ""] + extra
        app.launch()
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 15))
        return app
    }

    // Seven workspaces, one with a long name: all in the menu, picked from it.
    func testSevenWorkspacesLight() { seven(dark: false) }
    func testSevenWorkspacesDark() { seven(dark: true) }

    private func seven(dark: Bool) {
        let tag = dark ? "dark" : "light"
        let app = shaped(["-manySpaces", "-customSpaceIcons"], dark: dark)
        let switcher = app.buttons["space-switcher"]
        atTheTopLeft(app)
        shot(app, "many-\(tag)")
        switcher.tap()
        for name in ["Default", "WePush", "Hobby", "Work", "Film festival submissions and distribution", "Music", "Teaching"] {
            XCTAssertTrue(menuItem(app, name).waitForExistence(timeout: 5), "\(name) is in the menu")
        }
        shot(app, "many-menu-\(tag)")
        menuItem(app, "Film festival submissions and distribution").tap()
        XCTAssertTrue(wait(app, "Workspace: Film festival"))
        XCTAssertEqual(switcher.value as? String, "No projects yet")
        atTheTopLeft(app)
        shot(app, "long-\(tag)")
        // Any workspace can be renamed or deleted, not only the one on screen.
        switcher.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 5))
        app.buttons["Rename"].tap()
        XCTAssertTrue(app.buttons["Hobby…"].waitForExistence(timeout: 5))
        app.buttons["Hobby…"].tap()
        XCTAssertTrue(app.alerts["Rename workspace"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.textFields.firstMatch.value as? String, "Hobby")
        app.alerts.buttons["Cancel"].tap()
    }

    // One workspace: still the profile; nothing to delete.
    func testOneWorkspace() {
        for dark in [false, true] {
            let app = shaped(["-oneSpace"], dark: dark)
            atTheTopLeft(app)
            app.buttons["space-switcher"].tap()
            XCTAssertTrue(app.buttons["New workspace…"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Delete"].exists)
            shot(app, "one-menu-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    // The largest ordinary text and an accessibility size: name and count stay whole, nothing overlaps.
    func testLargeText() {
        for (size, dark) in [("UICTContentSizeCategoryXXXL", false), ("UICTContentSizeCategoryAccessibilityXL", true)] {
            let app = shaped(["-manySpaces", "-UIPreferredContentSizeCategoryName", size], dark: dark)
            atTheTopLeft(app)
            shot(app, "text-\(dark ? "ax-dark" : "xxxl-light")")
            app.terminate()
        }
    }

    // Sideways: the iPad's sidebar beside the desk, the phone's list.
    func testLandscape() {
        for dark in [false, true] {
            XCUIDevice.shared.orientation = .landscapeLeft
            let app = shaped(["-manySpaces"], dark: dark)
            Thread.sleep(forTimeInterval: 1.5)
            atTheTopLeft(app)
            shot(app, "landscape-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    // The iPad with a Conductor and its agents beside the sidebar, then with two conversations side by side.
    func testBesideConversations() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            XCUIDevice.shared.orientation = .landscapeLeft
            let app = shaped(["-manySpaces"], dark: dark)
            app.staticTexts["superagent"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 2)
            atTheTopLeft(app)
            shot(app, "conductor-\(tag)")
            app.terminate()

            app.launchArguments = ["-sidebarHarness", "-withSpaces", "-withSplit", "-tab", "projects", "-sidebar.mode", "projects", "-restore.chatId", ""]
            app.launch()
            let split = app.buttons["split-row-s1"].firstMatch
            XCTAssertTrue(split.waitForExistence(timeout: 15))
            split.tap()
            Thread.sleep(forTimeInterval: 2)
            XCTAssertGreaterThanOrEqual(app.textViews.count + app.textFields.count, 2, "two message boxes: two conversations on screen")
            atTheTopLeft(app)
            shot(app, "split-\(tag)")
            app.terminate()
        }
    }

    /// "top left, like a profile": under the bar's buttons, on the left, above every row, whole on screen;
    /// usage alone at the foot.
    private func atTheTopLeft(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let el = app.buttons["space-switcher"]
        let sw = el.frame, screen = app.windows.firstMatch.frame
        XCTAssertTrue(el.isHittable, file: file, line: line)
        XCTAssertLessThan(sw.minY, max(screen.height * 0.3, 190), "at the top", file: file, line: line)
        XCTAssertLessThan(sw.minX - screen.minX, 90, "on the left", file: file, line: line)
        XCTAssertGreaterThanOrEqual(sw.height, 44, "a full touch target", file: file, line: line)
        let compose = app.buttons["New chat"].firstMatch
        if compose.exists { XCTAssertFalse(compose.frame.intersects(sw), "clear of the bar", file: file, line: line) }
        let search = app.buttons["sidebar-search"]
        if search.exists { XCTAssertFalse(search.frame.intersects(sw), "clear of search", file: file, line: line) }
        let usage = app.buttons["usage-footer"]
        XCTAssertTrue(usage.waitForExistence(timeout: 8), "usage keeps the foot", file: file, line: line)
        XCTAssertGreaterThan(usage.frame.midY, screen.midY, file: file, line: line)
        XCTAssertLessThanOrEqual(usage.frame.maxY, screen.maxY, file: file, line: line)
    }

    // The person's own shape: SA_REAL_SHAPE (TEST_RUNNER_SA_REAL_SHAPE for xcodebuild) is a file exported
    // from a read-only copy of the Mac's data. Skipped without it.
    func testRealShapeSwitchLight() throws { try realShape(dark: false) }
    func testRealShapeSwitchDark() throws { try realShape(dark: true) }

    private struct Shape: Decodable {
        struct Space: Decodable { var id: String; var name: String }
        struct Project: Decodable { var id: String; var name: String; var spaceId: String }
        struct Chat: Decodable { var title: String? }
        var spaces: [Space]; var active: String; var projects: [Project]; var chats: [Chat]?
    }

    private func realShape(dark: Bool) throws {
        guard let path = ProcessInfo.processInfo.environment["SA_REAL_SHAPE"],
              let data = FileManager.default.contents(atPath: path) else { throw XCTSkip("set SA_REAL_SHAPE") }
        let shape = try JSONDecoder().decode(Shape.self, from: data)
        let tag = dark ? "dark" : "light"
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-tab", "projects", "-sidebar.mode", "projects", "-restore.chatId", "", "-splitTileIds", ""]
        app.launchEnvironment["SA_REAL_SHAPE"] = path
        app.launch()
        XCTAssertTrue(app.buttons["space-switcher"].waitForExistence(timeout: 15))
        atTheTopLeft(app)
        shot(app, "real-\(shape.spaces.first { $0.id == shape.active }?.name ?? "start")-\(tag)")
        // Every workspace in turn: the Conductors and projects are its own.
        for sp in shape.spaces where sp.id != shape.active {
            pick(app, sp.name)
            XCTAssertTrue(wait(app, "Workspace: \(sp.name)"), "switches to \(sp.name)")
            let mine = Set(shape.projects.filter { $0.spaceId == sp.id }.map(\.name))
            // A project of another workspace whose name is not part of any of this one's names, nor a chat
            // title (the iPad shows Today beside the sidebar, and its Recent list names chats such as "Chat").
            let titles = Set((shape.chats ?? []).compactMap(\.title))
            let other = shape.projects.first { p in
                p.spaceId != sp.id && !titles.contains(p.name)
                    && !mine.contains(where: { m in m.contains(p.name) || p.name.contains(m) })
            }
            if let first = shape.projects.first(where: { $0.spaceId == sp.id }) {
                XCTAssertTrue(app.reveal(app.staticTexts.matching(NSPredicate(format: "label == %@", first.name)).firstMatch).waitForExistence(timeout: 8), "\(sp.name) shows \(first.name)")
            }
            if let other { XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", other.name)).firstMatch.exists, "\(other.name) belongs elsewhere") }
            shot(app, "real-\(sp.name)-\(tag)")
        }
        // And back.
        if let home = shape.spaces.first(where: { $0.id == shape.active }) {
            pick(app, home.name)
            XCTAssertTrue(wait(app, "Workspace: \(home.name)"))
        }
    }

    private func pick(_ app: XCUIApplication, _ name: String) {
        app.buttons["space-switcher"].tap()
        XCTAssertTrue(menuItem(app, name).waitForExistence(timeout: 5))
        menuItem(app, name).tap()
    }
}
