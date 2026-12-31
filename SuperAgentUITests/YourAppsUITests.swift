import XCTest

/// "Your agents" with a stand-in Mac: the list, an app open and used by a finger, and what is said when it is not saved.
/// Pictures: TEST_RUNNER_APPS_SHOTS=<dir>. A hostile page under a finger: TEST_RUNNER_APPS_PAGE=<page.html>.
@MainActor
final class YourAppsUITests: XCTestCase {
    private let app = XCUIApplication()
    private let env = ProcessInfo.processInfo.environment
    private var row: XCUIElement { app.buttons["your-apps"].firstMatch }

    private func launch(_ extra: [String] = [], look: XCUIDevice.Appearance = .light) {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = look
        app.launchArguments = ["-sidebarHarness", "-macApps", "1"] + extra
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 20))
    }
    private func openList() {
        row.tap()
        XCTAssertTrue(app.navigationBars["Your agents"].waitForExistence(timeout: 5))
    }
    private func openFreezer() {
        app.staticTexts["Freezer"].firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["Blueberries"].firstMatch.waitForExistence(timeout: 20))
    }
    private func status(_ words: String, _ seconds: TimeInterval = 10) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label == %@", words)).firstMatch.waitForExistence(timeout: seconds)
    }
    private func says(_ words: String, _ seconds: TimeInterval = 10) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: seconds)
    }
    private func add(_ name: String) {
        let field = app.webViews.textFields.firstMatch
        field.tap()
        // The keyboard covers the page's own button: Return, as a finger would.
        field.typeText(name + "\n")
        XCTAssertTrue(app.webViews.staticTexts[name].firstMatch.waitForExistence(timeout: 5))
    }
    private func shoot(_ name: String) {
        guard let dir = env["APPS_SHOTS"] else { return }
        sleep(1)
        let kind = app.frame.width > 700 ? "ipad" : "iphone"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name).png"))
    }

    private func used(_ look: XCUIDevice.Appearance, _ word: String) {
        launch(["-appsOthers"], look: look)
        shoot("sidebar-\(word)")
        openList()
        XCTAssertTrue(says("open only on your Mac"))
        shoot("list-\(word)")
        openFreezer()
        shoot("open-\(word)")
        add("Lentil soup")
        XCTAssertTrue(status("Saved on your Mac"))
        shoot("added-\(word)")
        // Closed and opened again: it is there.
        app.navigationBars.buttons.firstMatch.tap()
        openFreezer()
        XCTAssertTrue(app.webViews.staticTexts["Lentil soup"].firstMatch.waitForExistence(timeout: 10))
    }
    func testUsedLight() { used(.light, "light") }
    func testUsedDark() { used(.dark, "dark") }

    private func unsaved(_ look: XCUIDevice.Appearance, _ word: String) {
        launch(["-appsUnsaved"], look: look)
        openList()
        openFreezer()
        add("Lentil soup")
        XCTAssertTrue(status("Not saved"))
        XCTAssertTrue(says("It is kept on this"))
        shoot("not-saved-\(word)")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(says("Not saved on your Mac yet"))
        shoot("not-saved-list-\(word)")
    }
    func testNotSavedLight() { unsaved(.light, "light") }
    func testNotSavedDark() { unsaved(.dark, "dark") }

    private func offline(_ look: XCUIDevice.Appearance, _ word: String) {
        launch(["-appsOffline"], look: look)
        openList()
        openFreezer()
        XCTAssertTrue(says("Your Mac is offline. What you add stays"))
        shoot("offline-\(word)")
        add("Lentil soup")
        XCTAssertTrue(status("Not saved on your Mac yet"))
        shoot("offline-added-\(word)")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(says("Agents you opened on this"))
        app.staticTexts["Habits"].firstMatch.tap()
        XCTAssertTrue(says("was not opened on this"))
        shoot("offline-first-time-\(word)")
    }
    func testOfflineLight() { offline(.light, "light") }
    func testOfflineDark() { offline(.dark, "dark") }

    private func both(_ look: XCUIDevice.Appearance, _ word: String) {
        launch(["-appsBoth"], look: look)
        openList()
        openFreezer()
        add("Lentil soup")
        XCTAssertTrue(says("This was changed on your Mac too"))
        shoot("both-\(word)")
        app.buttons["Keep the Mac's"].firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["Salmon fillets"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.webViews.staticTexts["Lentil soup"].exists)
    }
    func testBothChangedLight() { both(.light, "light") }
    func testBothChangedDark() { both(.dark, "dark") }

    /// The page said something that cannot be kept: never "Saved".
    private func lost(_ look: XCUIDevice.Appearance, _ word: String) throws {
        let page = FileManager.default.temporaryDirectory.appendingPathComponent("odd-\(word).html")
        try "<!doctype html><meta charset=utf-8><body style='font:20px -apple-system;padding:24px'><p>Lentil soup</p><button onclick=\"webkit.messageHandlers.saApp.postMessage('odd')\">Add</button>"
            .write(to: page, atomically: true, encoding: .utf8)
        launch(["-appsPage", page.path], look: look)
        openList()
        app.staticTexts["Freezer"].firstMatch.tap()
        let add = app.webViews.buttons["Add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 20))
        add.tap()
        XCTAssertTrue(status("Not saved") && says("was not saved"))
        XCTAssertFalse(app.staticTexts["Saved on your Mac"].exists)
        shoot("lost-\(word)")
        app.buttons["Show what is saved"].firstMatch.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Not saved"].exists)
    }
    func testNotKeptIsSaidLight() throws { try lost(.light, "light") }
    func testNotKeptIsSaidDark() throws { try lost(.dark, "dark") }

    private func stops(_ look: XCUIDevice.Appearance, _ word: String) {
        launch(["-appsStops"], look: look)
        openList()
        app.staticTexts["Freezer"].firstMatch.tap()
        XCTAssertTrue(says("This agent keeps stopping", 20))
        XCTAssertTrue(app.buttons["Try again"].exists)
        shoot("stops-\(word)")
    }
    func testKeepsStoppingLight() { stops(.light, "light") }
    func testKeepsStoppingDark() { stops(.dark, "dark") }

    /// The way in the note to App Review, word for word: Try the demo, Your agents (iPhone: Projects tab; iPad: sidebar), Freezer.
    func testTheWayForAppReview() {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .light
        app.launchArguments = ["-firstScreenHarness"]
        app.launch()
        XCTAssertTrue(app.buttons["Try the demo"].firstMatch.waitForExistence(timeout: 20))
        shoot("review-1-first")
        app.buttons["try-demo"].firstMatch.tap()
        if app.frame.width <= 700 {
            let tab = app.tabBars.buttons["Projects"]
            XCTAssertTrue(tab.waitForExistence(timeout: 10))
            tab.tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shoot("review-2-your-apps")
        openList()
        XCTAssertTrue(app.staticTexts["Habits"].firstMatch.waitForExistence(timeout: 5))
        openFreezer()
        add("Lentil soup")
        XCTAssertTrue(status("Saved on your Mac"))
        shoot("review-3-freezer")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        // Left as it was found: the first screen again.
        if app.frame.width <= 700 { app.tabBars.buttons["Settings"].tap() } else {
            // The keyboard shortcut has a button of that name too, with no size.
            let gear = app.buttons.matching(NSPredicate(format: "label == 'Settings'")).allElementsBoundByIndex.first { $0.isHittable }
            XCTAssertNotNil(gear)
            gear?.tap()
        }
        let leave = app.buttons["leave-demo"].firstMatch
        // The iPad's Settings window is short: the button is below its edge until the list is scrolled.
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        for _ in 0..<4 where !(leave.exists && leave.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
        }
        XCTAssertTrue(leave.waitForExistence(timeout: 5))
        leave.tap()
        XCTAssertTrue(app.buttons["Try the demo"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(says("Sample data on this \(app.frame.width > 700 ? "iPad" : "phone") only"))
    }

    private func gone(_ look: XCUIDevice.Appearance, _ word: String) {
        launch(["-appsGone"], look: look)
        openList()
        openFreezer()
        add("Lentil soup")
        XCTAssertTrue(status("Not saved") && says("not on your Mac any more"))
        shoot("gone-\(word)")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Habits"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(says("Only on this \(app.frame.width > 700 ? "iPad" : "iPhone")"))
        shoot("only-here-\(word)")
        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(says("is deleted for good", 5))
        shoot("only-here-remove-\(word)")
    }
    func testGoneOnTheMacLight() { gone(.light, "light") }
    func testGoneOnTheMacDark() { gone(.dark, "dark") }

    func testNewerOnTheMacShowsByItself() {
        launch(["-appsNewer"])
        openList()
        openFreezer()
        XCTAssertTrue(app.webViews.staticTexts["Salmon fillets"].firstMatch.waitForExistence(timeout: 20))
    }
    func testNoAppsYet() {
        launch(["-appsNone"])
        openList()
        XCTAssertTrue(says("No agents here yet"))
        shoot("none-light")
    }
    func testAnOlderMacShowsNothingOfIt() {
        app.launchArguments = ["-sidebarHarness"]
        app.launch()
        XCTAssertTrue(app.staticTexts["HOBBY"].firstMatch.waitForExistence(timeout: 20))
        XCTAssertFalse(row.exists)
    }

    /// A finger on a link, short and long, on a page made to get out. What it reached is heard on the Mac (listen.py), not here;
    /// here: nothing opened, and we are still in the app.
    func testAFingerOnALink() throws {
        guard let page = env["APPS_PAGE"] else { throw XCTSkip("needs APPS_PAGE") }
        launch(["-appsPage", page])
        openList()
        app.staticTexts["Freezer"].firstMatch.tap()
        let links = app.webViews.links
        XCTAssertTrue(links.firstMatch.waitForExistence(timeout: 20))
        for i in 0..<links.count {
            links.element(boundBy: i).tap()
            sleep(1)
            links.element(boundBy: i).press(forDuration: 1.2)
            sleep(1)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertTrue(links.firstMatch.exists)
        }
        shoot("links")
        XCTAssertEqual(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").state, .notRunning)
    }
}
