import XCTest

/// Desktop parity, on the phone: the agent card's mic and photos, Today's mic, and a chat's hold
/// menu filing it under another workspace and starring it.
final class ParityUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func has(_ app: XCUIApplication, _ text: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists
    }

    private func wait(_ app: XCUIApplication, _ text: String, present: Bool = true, seconds: Int = 8) -> Bool {
        for _ in 0..<(seconds * 4) {
            if has(app, text) == present { return true }
            usleep(250_000)
        }
        return false
    }

    func testAgentCardHasMicAndPhotos() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-inspectAgent", "first"]
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
        row.tapConductorRow()
        let summary = app.descendants(matching: .any)["conductor-summary"].firstMatch
        if summary.waitForExistence(timeout: 8) { summary.tap() }
        let field = app.textFields["Write to this agent"].firstMatch
        let fieldView = field.exists ? field : app.textViews["Write to this agent"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["field-mic"].firstMatch.waitForExistence(timeout: 20), "the card's composer has a mic")
        XCTAssertTrue(app.descendants(matching: .any)["card-attach"].firstMatch.exists, "and a photo button")
        _ = fieldView
        shot(app, "agent-card")
    }

    func testTodayAskHasMic() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "activity"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["today-ask"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["field-mic"].firstMatch.exists, "Today's Ask has a mic")
        shot(app, "today")
    }

    /// The hold menu: the runner waits for the list to settle after a press, which takes minutes on a
    /// list with a live row, so this one picks a workspace with none.
    func testHoldMenuMovesAndStars() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-tab", "projects", "-sidebar.mode", "projects"]
        app.launch()
        let switcher = app.buttons["space-switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 15))
        switcher.tap()
        app.buttons["WePush"].tap()
        XCTAssertTrue(wait(app, "Book the venue"))
        XCTAssertTrue(wait(app, "Reply to the landlord"))

        // Star a chat: it joins Favorites.
        let landlord = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Reply to the landlord'")).firstMatch
        landlord.press(forDuration: 1.0)
        let star = app.buttons["Add to Favorites"]
        XCTAssertTrue(star.waitForExistence(timeout: 30), "the hold menu offers the star")
        shot(app, "hold-menu")
        star.tap()
        XCTAssertTrue(app.staticTexts["FAVORITES"].waitForExistence(timeout: 5) || has(app, "Favorites"))

        // File it under Hobby: it leaves WePush and shows up there.
        let book = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Book the venue'")).firstMatch
        book.press(forDuration: 1.0)
        let move = app.buttons["Move to Workspace"]
        XCTAssertTrue(move.waitForExistence(timeout: 30), "the hold menu offers Move to Workspace")
        move.tap()
        let hobby = app.buttons["Hobby"]
        XCTAssertTrue(hobby.waitForExistence(timeout: 10))
        hobby.tap()
        XCTAssertTrue(wait(app, "Book the venue", present: false), "it left WePush")
        switcher.tap()
        app.buttons["Hobby"].tap()
        XCTAssertTrue(wait(app, "Book the venue"), "it is in Hobby now")
        shot(app, "moved-to-hobby")
    }
}
