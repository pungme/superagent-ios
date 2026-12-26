import XCTest

/// Failed reviews after somebody checked their findings (2026-12-26, "then the agent should be able to change it no?"):
/// the card says "problems resolved" or how many are still open, with where it was fixed and who looked. iPhone and iPad.
/// `SHOTS_DIR` keeps screenshots, with the same cards as they were before any check.
@MainActor
final class ReviewedCardsUITests: XCTestCase {
    private func open(dark: Bool, unchecked: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad ? .landscapeLeft : .portrait
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorReviewed", "-tab", "projects"]
            + (pad ? ["-conductorMac", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"] : ["-openChat", "cm"])
            + (unchecked ? ["-conductorUnchecked"] : [])
        app.launch()
        if pad {
            let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            row.tapConductorRow()
        } else {
            let summary = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' agents'")).firstMatch
            if summary.waitForExistence(timeout: 20) { summary.tap() }
        }
        return app
    }

    private func has(_ app: XCUIApplication, _ words: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 10)
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let kind = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name).png"))
    }

    func testCheckedReviews() {
        for dark in [false, true] {
            let app = open(dark: dark, unchecked: false)
            XCTAssertTrue(has(app, "problems resolved"))
            XCTAssertTrue(has(app, "2 of 2 fixed in 75f2779f"))
            XCTAssertTrue(has(app, "1 of 3 still open"))
            sleep(1)
            shot("after-\(dark ? "dark" : "light")")
        }
    }

    func testBeforeAnyCheck() {
        for dark in [false, true] {
            let app = open(dark: dark, unchecked: true)
            XCTAssertTrue(has(app, "problems found"))
            XCTAssertFalse(app.staticTexts["Reviewed · problems resolved"].exists)
            sleep(1)
            shot("before-\(dark ? "dark" : "light")")
        }
    }
}
