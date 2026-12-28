import XCTest

/// The Builds page with a stand-in Mac: offered for the project that ships only, and nowhere on an older Mac.
/// Pictures: TEST_RUNNER_BUILDS_SHOTS=<dir>; TEST_RUNNER_BUILDS_FILE=<page.json> adds a real Mac's page.
@MainActor
final class BuildsUITests: XCTestCase {
    private let app = XCUIApplication()
    private let env = ProcessInfo.processInfo.environment

    private func launch(_ extra: [String]) {
        continueAfterFailure = false
        app.launchArguments = ["-sidebarHarness"] + extra
        app.launch()
        XCTAssertTrue(app.staticTexts["HOBBY"].firstMatch.waitForExistence(timeout: 20))
        sleep(1)
    }
    private func hold(_ project: String) {
        // On an iPad an open chat's title names its project too: the list is the leftmost.
        let named = app.staticTexts.matching(identifier: project)
        let row = named.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX } ?? named.firstMatch
        for _ in 0..<6 where !(row.isHittable && row.frame.maxY < app.frame.height - 180) { app.swipeUp(velocity: .slow) }
        sleep(1)
        row.press(forDuration: 1.1)
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 5))
    }
    private func shoot(_ name: String) {
        guard let dir = env["BUILDS_SHOTS"] else { return }
        sleep(1)
        let kind = app.frame.width > 700 ? "ipad" : "phone"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name).png"))
    }
    private func says(_ words: String) -> Bool {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 5)
    }
    private func openPage(_ extra: [String] = []) {
        launch(["-macBuilds", "1", "-macPanels", "1"] + extra)
        hold("mobile-app")
        app.buttons["Builds"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Builds"].firstMatch.waitForExistence(timeout: 5))
    }
    private func theProjectThatShips(_ look: XCUIDevice.Appearance, _ word: String) {
        XCUIDevice.shared.appearance = look
        openPage()
        XCTAssertTrue(says("min left"))
        shoot("studio-\(word)")
        app.swipeUp()
        XCTAssertTrue(says("Build of 28 Dec"))
        shoot("studio-end-\(word)")
        guard let file = env["BUILDS_FILE"] else { return }
        openPage(["-buildsFile", file])
        XCTAssertTrue(says("iPhone app"))
        shoot("superagent-\(word)")
    }

    func testTheProjectThatShipsLight() { theProjectThatShips(.light, "light") }
    func testTheProjectThatShipsDark() {
        theProjectThatShips(.dark, "dark")
        XCUIDevice.shared.appearance = .light
    }

    func testOffline() {
        openPage(["-buildsOffline"])
        XCTAssertTrue(says("be fully checked. Last checked"))
        shoot("offline-light")
    }

    private func unchecked(_ look: XCUIDevice.Appearance, _ word: String) {
        XCUIDevice.shared.appearance = look
        openPage(["-buildsUnchecked"])
        XCTAssertTrue(says("newer builds may be missing"))
        shoot("unchecked-top-\(word)")
        app.swipeUp()
        XCTAssertTrue(says("Not known whether changes are waiting"))
        XCTAssertFalse(app.staticTexts["Everything is in the last build"].exists)
        shoot("unchecked-\(word)")
    }
    func testNeverCheckedLight() { unchecked(.light, "light") }
    func testNeverCheckedDark() {
        unchecked(.dark, "dark")
        XCUIDevice.shared.appearance = .light
    }

    func testNotForAProjectThatShipsNothing() {
        launch(["-macBuilds", "1", "-macPanels", "1"])
        hold("landing-page")
        XCTAssertTrue(app.buttons["Contacts"].exists)
        XCTAssertFalse(app.buttons["Builds"].exists)
        shoot("ships-nothing-light")
    }

    func testAnOlderMacShowsNothingOfIt() {
        launch(["-macPanels", "1"])
        hold("mobile-app")
        XCTAssertFalse(app.buttons["Builds"].exists)
    }
}
