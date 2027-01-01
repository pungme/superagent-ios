import XCTest

/// Custom groups in the agents list (Mac level 11): `CONDUCTOR_STATES` and `CONDUCTOR_GROUPS` (through
/// `TEST_RUNNER_…`) are the Mac's real agents and the groups its Conductor and the person made (`GROUPS_DUMP`
/// in the desktop's conductor-groups-real spec). Checks Needs you on top, the groups' headers, then a group made
/// by hand on the phone: long-press a card → Move to group → New group…. Pictures in `SHOTS_DIR`.
@MainActor
final class AgentGroupsUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    private func launch(dark: Bool) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
            + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launchEnvironment["CONDUCTOR_STATES"] = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        app.launchEnvironment["CONDUCTOR_GROUPS"] = try XCTUnwrap(env["CONDUCTOR_GROUPS"], "set TEST_RUNNER_CONDUCTOR_GROUPS")
        app.launch()
        let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
        if summary.waitForExistence(timeout: 20) { summary.tap() }
        return app
    }

    func testGroupsShowAndOneIsMadeByHand() throws {
        for dark in [false, true] {
            let app = try launch(dark: dark)
            let sections = app.descendants(matching: .any).matching(identifier: "agent-section")
            XCTAssertTrue(sections.firstMatch.waitForExistence(timeout: 20), "section headers while there are groups")
            XCTAssertTrue(app.staticTexts["Waiting on Apple"].waitForExistence(timeout: 5))
            let needs = app.staticTexts["NEEDS YOU"]
            if needs.exists {
                XCTAssertLessThan(needs.frame.minY, app.staticTexts["Waiting on Apple"].frame.minY, "Needs you first")
            }
            shot(app, "ios-groups-\(dark ? "dark" : "light")")
            app.swipeUp(velocity: .slow)
            shot(app, "ios-groups-scrolled-\(dark ? "dark" : "light")")
            if dark { app.terminate(); continue }

            // By hand: the first card under OTHER AGENTS → Move to group → New group… "Phones".
            let other = app.reveal(app.staticTexts["OTHER AGENTS"], swipes: 10)
            XCTAssertTrue(other.exists)
            let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
            let below = rows.allElementsBoundByIndex.first { $0.frame.minY > other.frame.maxY && $0.isHittable }
            let card = try XCTUnwrap(below, "a card under OTHER AGENTS")
            card.press(forDuration: 1.0)
            let move = app.buttons["Move to group"]
            XCTAssertTrue(move.waitForExistence(timeout: 5))
            shot(app, "ios-groups-menu")
            move.tap()
            let new = app.buttons["New group…"]
            XCTAssertTrue(new.waitForExistence(timeout: 5))
            shot(app, "ios-groups-move-menu")
            new.tap()
            let field = app.alerts.textFields.firstMatch
            let up = field.waitForExistence(timeout: 5)
            shot(app, "ios-groups-after-new")
            XCTAssertTrue(up, "the name prompt")
            field.typeText("Phones")
            shot(app, "ios-groups-new")
            app.alerts.buttons.matching(identifier: "group-save").firstMatch.tap()
            let made = app.staticTexts["Phones"]
            XCTAssertTrue(app.reveal(made, swipes: 10).waitForExistence(timeout: 8), "the new group's header")
            shot(app, "ios-groups-made")
            app.terminate()
        }
    }
}
