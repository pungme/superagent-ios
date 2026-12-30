import XCTest

/// Package A on screen, with a stand-in Mac: every row once, an older Mac, and the pictures.
@MainActor
final class AgentsPackageUITests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    /// Pictures only when asked: `TEST_RUNNER_SHOTS_DIR=<folder>`; `TEST_RUNNER_SHOTS_NAME` goes before each name.
    private func shot(_ name: String) {
        guard let dir = env["SHOTS_DIR"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func launch(_ extra: [String], level: String? = "1") {
        continueAfterFailure = false
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorMany", "-tab", "projects", "-macConductor", "17",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
            + (level.map { ["-macAgents", $0] } ?? []) + extra
        for k in ["CONDUCTOR_STATES", "AGENT_DETAILS"] { if let v = env[k] { app.launchEnvironment[k] = v } }
        app.launch()
    }

    private func openAgents() {
        let row = any("conductor-row")
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        let menu = app.buttons["conductor-settings-menu"].firstMatch
        if UIDevice.current.userInterfaceIdiom != .pad, !menu.waitForExistence(timeout: 4) {
            let all = any("mini-agents-all")
            if all.waitForExistence(timeout: 10) { all.tap() } else { any("conductor-summary").tap() }
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 15))
    }

    private func item(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
    }

    private func menu(_ title: String) {
        app.buttons["conductor-settings-menu"].firstMatch.tap()
        XCTAssertTrue(item(title).waitForExistence(timeout: 6), title)
        item(title).tap()
    }

    /// 4, 5, 11 and 12: held agents, a used-up account, the filters, and a pull.
    func testListPullAndMove() {
        launch(["-agentsHeld", "-agentsLimited"])
        openAgents()
        XCTAssertTrue(app.staticTexts["QUEUED"].waitForExistence(timeout: 8))
        shot("01-list")
        app.buttons["conductor-pull"].tap()
        XCTAssertTrue(app.buttons["conductor-pull"].waitForNonExistence(timeout: 8), "pulled, so the bar goes")
        app.buttons["conductor-move-stuck"].tap()
        XCTAssertTrue(app.buttons["move-best"].waitForExistence(timeout: 6))
        shot("02-move")
        app.buttons["move-best"].tap()
        XCTAssertTrue(app.staticTexts["move-result"].waitForExistence(timeout: 6))
        shot("03-moved")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["conductor-move-stuck"].waitForNonExistence(timeout: 8))
        for f in ["needs", "working", "waiting", "later", "ready", "done", "stopped"] {
            let chip = app.buttons["conductor-filter-\(f)"]
            XCTAssertTrue(chip.waitForExistence(timeout: 5), f)
            chip.tap()
            XCTAssertTrue(chip.isSelected, f)
        }
        shot("04-filter-stopped")
    }

    func testAPullThatCannotSaysWhy() {
        launch(["-pullRefused"])
        openAgents()
        app.buttons["conductor-pull"].tap()
        XCTAssertTrue(app.staticTexts["conductor-pull-failed"].waitForExistence(timeout: 8))
        shot("05-pull-refused")
    }

    /// 3: what an agent did.
    func testReportStepsAndCommits() {
        launch([])
        openAgents()
        let card = any("agent-row")
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.press(forDuration: 1.1)
        XCTAssertTrue(item("Account").waitForExistence(timeout: 6), "its account is on its menu")
        shot("06-card-menu")
        item("Account").tap()
        sleep(1)
        shot("07-card-account")
        app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.03)).tap()
        sleep(1)
        card.press(forDuration: 1.1)
        XCTAssertTrue(item("Report and steps").waitForExistence(timeout: 6))
        item("Report and steps").tap()
        XCTAssertTrue(any("agent-report").waitForExistence(timeout: 10))
        shot("08-report")
        app.swipeUp(); app.swipeUp()
        shot("09-steps")
    }

    /// 17: the Auto-allow list; off is free and Undo asks; a Conductor rule's words.
    func testAutoAllowAndRuleWords() {
        launch([])
        openAgents()
        menu("All Auto-allow rules…")
        XCTAssertTrue(app.buttons["auto-allow-edit-w-api"].waitForExistence(timeout: 8))
        shot("10-auto-allow")
        app.buttons["auto-allow-edit-w-api"].tap()
        XCTAssertTrue(item("Turn off").waitForExistence(timeout: 5))
        item("Turn off").tap()
        XCTAssertTrue(app.buttons["auto-allow-undo"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["auto-allow-edit-w-api"].exists)
        app.buttons["auto-allow-undo"].tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 6), "more of it is asked first")
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Folder: '")).firstMatch.exists, "it names the folder")
        shot("11-auto-allow-ask")
        alert.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons["auto-allow-edit-w-api"].waitForExistence(timeout: 2), "a no changes nothing")
        app.buttons["Done"].firstMatch.tap()
        let rules = app.buttons["conductor-rules"].firstMatch
        XCTAssertTrue(rules.waitForExistence(timeout: 6))
        rules.tap()
        let rule = app.buttons["rule-r1abcd"]
        XCTAssertTrue(rule.waitForExistence(timeout: 6))
        rule.tap()
        let words = any("rule-words")
        XCTAssertTrue(words.waitForExistence(timeout: 6))
        words.typeText(" to main")
        shot("12-rule-words")
        app.buttons["rule-save"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Always ask before merging to main'")).firstMatch.waitForExistence(timeout: 6))
    }

    /// 18: connect a chat later, and start one with the chats there are.
    func testConnectAndStart() {
        launch([])
        openAgents()
        menu("Connect existing chats…")
        XCTAssertTrue(app.buttons["connect-x1"].waitForExistence(timeout: 6))
        app.buttons["connect-x1"].tap()
        XCTAssertTrue(app.buttons["connect-x1"].waitForNonExistence(timeout: 6))
        shot("13-connect")
        app.terminate()
        app.launchArguments = ["-sidebarHarness", "-macAgents", "1", "-macConductor", "17"]
        app.launch()
        let start = app.staticTexts["Start Conductor on a project"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 20))
        start.tap()
        let project = app.buttons["mobile-app"].firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 6))
        project.tap()
        XCTAssertTrue(app.buttons["start-adopt"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["start-clean"].exists)
        shot("14-start")
    }

    func testAnOlderMacShowsNothingNew() {
        launch([], level: nil)
        openAgents()
        for new in ["conductor-pull", "conductor-move-stuck"] { XCTAssertFalse(app.buttons[new].exists, new) }
        shot("15-older-mac")
        app.buttons["conductor-settings-menu"].firstMatch.tap()
        XCTAssertTrue(item("Auto-allow").waitForExistence(timeout: 6))
        for new in ["All Auto-allow rules…", "Connect existing chats…", "Used-up account…"] { XCTAssertFalse(item(new).exists, new) }
        shot("16-older-mac-menu")
    }

    /// The person's own agents (`TEST_RUNNER_CONDUCTOR_STATES`, `TEST_RUNNER_AGENT_DETAILS`, from a copy of the Mac's store).
    func testRealAgents() throws {
        guard env["CONDUCTOR_STATES"] != nil, env["AGENT_DETAILS"] != nil else { throw XCTSkip("Only with real data") }
        launch([])
        openAgents()
        shot("20-real-list")
        let waiting = app.buttons["conductor-filter-waiting"]
        XCTAssertTrue(waiting.waitForExistence(timeout: 8))
        waiting.tap()
        shot("21-real-waiting")
        let card = any("agent-row")
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        card.press(forDuration: 1.1)
        XCTAssertTrue(item("Report and steps").waitForExistence(timeout: 6))
        item("Report and steps").tap()
        XCTAssertTrue(any("agent-report").waitForExistence(timeout: 10))
        shot("22-real-report")
        for _ in 0..<12 where !(any("agent-steps").exists && any("agent-steps").isHittable) { app.swipeUp(velocity: .fast) }
        shot("23-real-steps")
    }
}
