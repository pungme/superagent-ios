import XCTest

/// Package C on screen, with a stand-in Mac: archive and back, an older Mac, and the iPad's keyboard.
@MainActor
final class ListsUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ extra: [String]) {
        continueAfterFailure = false
        app.launchArguments = ["-sidebarHarness"] + extra
        app.launch()
    }

    /// Clear of the bar at the bottom, which takes a press meant for a row under it.
    private func scrollTo(_ e: XCUIElement) {
        for _ in 0..<6 where !(e.isHittable && e.frame.maxY < app.frame.height - 180) { app.swipeUp(velocity: .slow) }
        sleep(1)
    }

    /// In the list itself: on an iPad the middle of the screen is another column.
    private func scrollList() {
        let x = app.frame.width > 700 ? 0.15 : 0.5
        app.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.75)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: x, dy: 0.35)))
        sleep(1)
    }

    func testArchivedProjectLeavesTheListAndComesBack() {
        launch(["-macLists", "1"])
        let row = app.staticTexts["mobile-app"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        scrollTo(row)
        row.press(forDuration: 1.1)
        app.buttons["Archive project"].firstMatch.tap()
        XCTAssertTrue(app.buttons["lists-undo"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.waitForNonExistence(timeout: 5), "archived, so not in the list")
        app.buttons["lists-undo"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "Undo brings it back")
    }

    func testAnOlderMacShowsNothingNew() {
        launch([])
        let row = app.staticTexts["mobile-app"].firstMatch
        XCTAssertTrue(app.staticTexts["HOBBY"].firstMatch.waitForExistence(timeout: 20))
        scrollTo(row)
        row.press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Remove project"].waitForExistence(timeout: 5))
        for new in ["Archive project", "Arrange projects…", "Clear chat…", "Mark as unread"] {
            XCTAssertFalse(app.buttons[new].exists, new)
        }
        XCTAssertFalse(app.buttons["lists-arrange"].exists)
    }

    /// The pictures of this package, from real-shaped data, scrolled to where its rows are. Only when asked:
    /// `TEST_RUNNER_LISTS_SHOTS=<folder/prefix>` and `TEST_RUNNER_SA_REAL_SHAPE=<file>`.
    func testPictures() throws {
        let env = ProcessInfo.processInfo.environment
        guard let out = env["LISTS_SHOTS"], let data = env["SA_REAL_SHAPE"] else { throw XCTSkip("Only for pictures") }
        app.launchEnvironment["SA_REAL_SHAPE"] = data
        func shot(_ name: String) throws {
            sleep(1)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)-\(name).png"))
        }
        for (name, level) in [("list", "1"), ("older-mac", "0")] {
            launch(["-macLists", level])
            XCTAssertTrue(app.staticTexts["supercut"].firstMatch.waitForExistence(timeout: 20))
            // The branch rows are found by the one with no chat; the project's name is in Pinned as well.
            let branch = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'old-pricing-table'")).firstMatch
            for _ in 0..<14 where !(branch.exists && branch.frame.maxY < app.frame.height * 0.8) { scrollList() }
            XCTAssertTrue(branch.isHittable)
            let project = app.staticTexts.matching(NSPredicate(format: "label == 'levantto-shop'")).allElementsBoundByIndex
                .filter { $0.frame.minY < branch.frame.minY }.max { $0.frame.minY < $1.frame.minY }!
            XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'to push'")).firstMatch.waitForExistence(timeout: 3), level == "1")
            try shot("\(name)-rows")
            project.press(forDuration: 1.1)
            XCTAssertTrue(app.buttons["Remove project"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["Archive project"].exists, level == "1")
            try shot("\(name)-project-menu")
            app.terminate()
            launch(["-macLists", level])
            XCTAssertTrue(app.staticTexts["supercut"].firstMatch.waitForExistence(timeout: 20))
            let foot = app.buttons["New group"].firstMatch
            for _ in 0..<14 where !(foot.exists && foot.isHittable) { scrollList() }
            scrollList()
            XCTAssertEqual(app.buttons["lists-arrange"].exists, level == "1")
            XCTAssertEqual(app.buttons["lists-archive"].exists, level == "1")
            try shot("\(name)-foot")
        }
        launch(["-macLists", "1", "-listsSheet", "arrange"])
        let clients = app.staticTexts["Clients"].firstMatch
        XCTAssertTrue(app.navigationBars["Arrange projects"].waitForExistence(timeout: 20))
        for _ in 0..<10 where !clients.isHittable { app.swipeUp(velocity: .slow) }
        app.swipeUp(velocity: .slow)
        try shot("arrange")
        launch(["-macLists", "1", "-branchUnread", "-listsSheet", "branch:w:old-pricing-table"])
        XCTAssertTrue(app.navigationBars["old-pricing-table"].waitForExistence(timeout: 20))
        try shot("branch-unread")
        launch(["-macLists", "1", "-listsSheet", "archive"])
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 20))
        sleep(2)
        try shot("archive")
    }

    /// A repository beside the repos is named and stays; a copy on another branch offers neither Keep nor Throw away.
    func testChangesThatCannotBeThrownAway() throws {
        let out = ProcessInfo.processInfo.environment["LISTS_SHOTS"]
        func shot(_ name: String) throws {
            guard let out else { return }
            sleep(1)
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)-\(name).png"))
        }
        func says(_ words: String) -> Bool {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 20)
        }
        launch(["-macLists", "1", "-changesLoose", "-listsSheet", "changes:c6"])
        XCTAssertTrue(says("tool (a git repository of its own)"))
        try shot("loose")
        app.buttons["changes-throw"].tap()
        app.alerts.buttons["Throw away"].firstMatch.tap()
        XCTAssertTrue(says("its history may be nowhere else"))
        XCTAssertTrue(says("notes/launch/plan.md"), "still there")
        try shot("loose-refused")
        launch(["-macLists", "1", "-changesForeign", "-listsSheet", "changes:c6"])
        XCTAssertTrue(says("copy is on “main”"))
        XCTAssertFalse(app.buttons["changes-throw"].exists)
        XCTAssertFalse(app.buttons["changes-keep"].exists)
        try shot("on-main")
    }

    /// The handle a group is dragged by sits on the line of its name.
    func testGroupHandleIsLevelWithItsName() {
        launch(["-macLists", "1", "-listsSheet", "arrange"])
        XCTAssertTrue(app.navigationBars["Arrange projects"].waitForExistence(timeout: 20))
        let row = app.cells.containing(NSPredicate(format: "label ==[c] 'HOBBY'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let name = row.staticTexts.firstMatch, handle = row.images.firstMatch.exists ? row.images.firstMatch : row.buttons.firstMatch
        XCTAssertTrue(handle.exists, row.debugDescription)
        XCTAssertEqual(name.frame.midY, handle.frame.midY, accuracy: 2)
    }

    func testKeyboardOnTheIPad() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        launch(["-macLists", "1"])
        XCTAssertTrue(app.staticTexts["mobile-app"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
        app.typeKey("k", modifierFlags: .command)
        // ⌘K was there before: when not even that arrives, this simulator has no keyboard.
        let field = app.textFields["palette-field"].firstMatch
        guard field.waitForExistence(timeout: 5) else { throw XCTSkip("No hardware keyboard on this simulator") }
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))

        app.typeKey("/", modifierFlags: .command)
        XCTAssertTrue(app.navigationBars["Keyboard shortcuts"].waitForExistence(timeout: 5), "⌘/")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Keyboard shortcuts"].waitForNonExistence(timeout: 5))

        app.typeKey("s", modifierFlags: [.command, .control])
        // Not a project's name: Today has those too.
        let foot = app.buttons["lists-arrange"].firstMatch
        XCTAssertTrue(foot.waitForNonExistence(timeout: 5), "⌃⌘S hides the sidebar")
        app.typeKey("s", modifierFlags: [.command, .control])
        XCTAssertTrue(foot.waitForExistence(timeout: 5), "and brings it back")
        let project = app.staticTexts["mobile-app"].firstMatch

        // The palette's actions are about the chat and the project on screen.
        project.tap()
        sleep(2)
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("archive")
        XCTAssertTrue(app.staticTexts["Archive project"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Archive this chat"].firstMatch.exists)
    }
}
