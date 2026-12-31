import XCTest

/// The Search icon opens quick search over the tab you are in: ready to type at once, Cancel leaves that tab, a "What was
/// said" row opens its chat, and Back from there is Projects. `TEST_RUNNER_SHOTS_DIR` keeps light and dark pictures.
@MainActor
final class SearchIconUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSearchFromTodayLight() throws { try walk(.light, "light") }
    func testSearchFromTodayDark() throws { try walk(.dark, "dark") }

    private func walk(_ look: XCUIDevice.Appearance, _ name: String) throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "an iPad has no bar")
        XCUIDevice.shared.appearance = look
        addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = .light }
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-sidebar.collapsedGroups", "", "-restore.chatId", ""]
        app.launch()
        let today = app.tabBars.buttons["Today"], field = app.textFields["palette-field"]
        XCTAssertTrue(today.waitForExistence(timeout: 15))
        for _ in 0..<4 where !today.isSelected { today.tap(); usleep(400_000) }
        XCTAssertTrue(today.isSelected)

        app.buttons["Search"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "the icon opens quick search")
        // The keyboard itself, unless the simulator has a hardware one; the focus in both cases.
        let keys = app.keyboards.firstMatch.waitForExistence(timeout: 2)
        print("SEARCH \(name): keyboard on screen \(keys)")
        XCTAssertEqual(field.value(forKey: "hasKeyboardFocus") as? Bool, true, "ready to type with no tap in the field")
        shot(app, "phone-1-open-\(name)")
        app.buttons["palette-close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "Cancel closes it")
        XCTAssertTrue(today.isSelected, "and Today is still the tab")

        app.buttons["Search"].firstMatch.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.typeText("login")
        let said = app.buttons.matching(NSPredicate(format: "identifier == 'palette-row' AND label CONTAINS 'The login page lost its session'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 8), "what was said is found")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] 'What was said'")).firstMatch.exists)
        shot(app, "phone-2-results-\(name)")
        let title = String(said.label.components(separatedBy: ", The login page")[0])
        print("SEARCH \(name): hit in \(title)")
        said.tap()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 10), "a chat opens")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch.waitForExistence(timeout: 5), "the one of the hit: \(title)")
        shot(app, "phone-3-opened-\(name)")
        let back = app.buttons["BackButton"].exists ? app.buttons["BackButton"] : app.navigationBars.buttons.firstMatch
        back.tap()
        let projects = app.tabBars.buttons["Projects"]
        XCTAssertTrue(projects.waitForExistence(timeout: 5), "Back leaves the chat")
        XCTAssertTrue(projects.isSelected, "to Projects")
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        usleep(700_000)
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
}
