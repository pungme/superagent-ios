import XCTest

/// Everything that waits, one after another, on one sheet (2026-12-30, "user can go through it one by one").
@MainActor
final class DecisionsUITests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private var count: String { any("decision-count").label }

    /// Pictures only when asked: `TEST_RUNNER_SHOTS_DIR=<folder>`; `TEST_RUNNER_SHOTS_NAME` goes before each name (dark: `simctl ui <udid> appearance dark`).
    private func shot(_ name: String) {
        guard let dir = env["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
    }

    private func open(_ extra: [String] = []) {
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-macConductor", "17",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-decisions", "-buriedKey"] + extra
        app.launch()
        let row = any("conductor-row")
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        let line = any("conductor-needs-line"), card = app.buttons["decisions-one-by-one"].firstMatch
        let end = Date().addingTimeInterval(15)
        while Date() < end, !line.exists, !card.exists { usleep(200_000) }
        shot("0-where-it-says-so")
        if line.exists { line.tap() } else { card.tap() }
        XCTAssertTrue(any("decision-count").waitForExistence(timeout: 10))
        sleep(1)
    }

    func testOneAfterAnother() {
        open()
        XCTAssertEqual(count, "Decision 1 of 4")
        let allow = app.buttons["secure-allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Always allow"].exists)
        sleep(1)
        shot("1-key")
        allow.tap()

        // It goes on by itself: the careful command.
        let yes = app.buttons["Allow"].firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 5))
        XCTAssertEqual(count, "Decision 2 of 4")
        sleep(1)
        shot("2-command")
        app.buttons["decision-later"].firstMatch.tap()
        XCTAssertEqual(count, "Decision 3 of 4")
        app.buttons["decision-back"].firstMatch.tap()
        XCTAssertEqual(count, "Decision 2 of 4")
        app.buttons["decision-later"].firstMatch.tap()

        // A question with its pictures.
        let merge = app.buttons.matching(identifier: "ask-option").firstMatch
        XCTAssertTrue(merge.waitForExistence(timeout: 5))
        sleep(2)
        shot("3-question")
        app.reveal(merge).tap()
        XCTAssertTrue(app.staticTexts["Merge the shorter checkout into main?"].waitForExistence(timeout: 6))
        sleep(1)
        shot("4-merge")
        app.buttons["decision-other"].firstMatch.tap()
        let own = any("decision-own")
        XCTAssertTrue(own.waitForExistence(timeout: 4))
        own.typeText("After lunch")
        app.buttons["decision-own-send"].firstMatch.tap()

        XCTAssertTrue(any("decision-end").waitForExistence(timeout: 8))
        sleep(1)
        shot("5-end")
        app.buttons["decision-now"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Deny"].firstMatch.waitForExistence(timeout: 4), "what was kept for later still waits")
    }

    /// Something new while one is on screen, and one the Mac answered: neither moves what the person looks at.
    func testNothingTakesThePlaceOfTheOneOnScreen() {
        open(["-decisionLate", "-decisionElsewhere"])
        let gone = any("decision-answered")
        XCTAssertTrue(gone.waitForExistence(timeout: 25))
        XCTAssertTrue(gone.label.contains("somewhere else"), gone.label)
        XCTAssertEqual(count, "Decision 1 of 5")
        XCTAssertFalse(app.buttons["secure-allow"].exists, "nothing left to tap")
        shot("6-elsewhere")
        app.buttons["decision-next"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Allow"].firstMatch.waitForExistence(timeout: 4))
    }
}
