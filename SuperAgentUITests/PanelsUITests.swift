import XCTest

/// Package D on screen, with a stand-in Mac: contacts written, changed on both sides and deleted, and an older Mac.
@MainActor
final class PanelsUITests: XCTestCase {
    private let app = XCUIApplication()

    private func openProjectMenu(_ extra: [String]) {
        continueAfterFailure = false
        app.launchArguments = ["-sidebarHarness"] + extra
        app.launch()
        let row = app.staticTexts["mobile-app"].firstMatch
        XCTAssertTrue(app.staticTexts["HOBBY"].firstMatch.waitForExistence(timeout: 20))
        for _ in 0..<6 where !(row.isHittable && row.frame.maxY < app.frame.height - 180) { app.swipeUp(velocity: .slow) }
        sleep(1)
        row.press(forDuration: 1.1)
    }

    func testContactsAddNoteAndDelete() {
        openProjectMenu(["-macPanels", "1"])
        app.buttons["Contacts"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Contacts"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["contact-row"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["contact-add"].firstMatch.tap()
        let name = app.textFields["contact-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Zoe Hart")
        app.buttons["contact-save"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'contact-row' AND label CONTAINS 'Zoe Hart'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.alerts["Delete “Zoe Hart”?"].waitForExistence(timeout: 5), "asks first")
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
    }

    func testAContactChangedOnTheMacIsNotOverwritten() {
        openProjectMenu(["-macPanels", "1", "-contactChanged"])
        app.buttons["Contacts"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'contact-row' AND label CONTAINS 'Ada Berg'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let name = app.textFields["contact-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText(" Jr")
        app.buttons["contact-save"].firstMatch.tap()
        XCTAssertTrue(app.alerts["Changed on the Mac"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
        app.buttons["contact-save"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5), "the second save goes through")
    }

    func testAnOlderMacShowsNothingNew() {
        openProjectMenu([])
        XCTAssertTrue(app.buttons["Remove project"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Contacts"].exists)
    }
}
