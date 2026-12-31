import XCTest

/// "Why cant i approve here?" (2026-12-31): the sheet a widget or the Live Activity opens for an ordinary permission.
/// Pictures only when asked: `TEST_RUNNER_SHOTS_DIR=<folder>`, `TEST_RUNNER_SHOTS_NAME` goes before each name.
@MainActor
final class RequestStandingUITests: XCTestCase {
    private let app = XCUIApplication()

    private func open(_ how: String) {
        app.launchArguments = ["-sidebarHarness", "-plainAsk", how]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["request-close"].firstMatch.waitForExistence(timeout: 20))
    }
    private func shot(_ name: String) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
    }
    private var allow: XCUIElement { app.buttons["Allow"].firstMatch }
    private var deny: XCUIElement { app.buttons["Deny"].firstMatch }
    private func title(_ t: String) { XCTAssertTrue(app.navigationBars[t].waitForExistence(timeout: 5), t) }
    private func over(_ t: String, says: String) {
        title(t)
        XCTAssertFalse(app.navigationBars["Waiting for you"].exists)
        // The chat under the sheet may have its own.
        XCTAssertFalse(allow.exists && allow.isHittable)
        XCTAssertFalse(deny.exists && deny.isHittable)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", says)).firstMatch.waitForExistence(timeout: 3), says)
    }

    func testWaiting() {
        open("waiting")
        title("Waiting for you")
        XCTAssertTrue(allow.waitForExistence(timeout: 5) && allow.isHittable && deny.isHittable)
        shot("waiting")
        sleep(1)
        allow.tap()
        XCTAssertTrue(app.descendants(matching: .any)["request-close"].firstMatch.waitForNonExistence(timeout: 6))
    }
    func testLongCommand() {
        open("long")
        XCTAssertTrue(allow.waitForExistence(timeout: 5) && allow.isHittable)
        shot("long")
        app.buttons["command-show-all"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["command-text"].firstMatch.label.contains("echo step 40"))
        shot("long-open")
    }
    /// It lands under events that were there already, five seconds after the sheet's own chat.
    func testOneThatLandsInAHoleHasItsButtons() {
        open("late")
        XCTAssertTrue(allow.waitForExistence(timeout: 12) && allow.isHittable && deny.isHittable)
        title("Waiting for you")
        shot("late")
    }
    func testAnsweredElsewhere() {
        open("allowed")
        over("Already answered", says: "Already answered: allowed.")
        shot("answered-allowed")
    }
    func testDeniedElsewhere() {
        open("denied")
        over("Already answered", says: "Already answered: not allowed.")
        shot("answered-denied")
    }
    func testNoLongerNeeded() {
        open("withdrawn")
        over("No longer needed", says: "No longer needed. Nothing was allowed.")
        shot("no-longer-needed")
    }
    func testRanOutOfTime() {
        open("expired")
        over("Ran out of time", says: "Expired. Nothing was allowed.")
        shot("ran-out")
    }
    func testShowAgainWaitsAnew() {
        open("again")
        over("Ran out of time", says: "Expired. Nothing was allowed.")
        shot("ran-out-show-again")
        app.buttons["approval-again"].firstMatch.tap()
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        title("Waiting for you")
    }
    func testARefusedTapSaysWhy() {
        open("refused")
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        sleep(1)
        allow.tap()
        over("No longer waiting", says: "Your tap changed nothing.")
        shot("refused")
    }
}
