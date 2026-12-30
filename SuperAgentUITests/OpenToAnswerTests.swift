import XCTest

/// "I open to answer and it doesnt work" (2026-12-30): the agent had gone on after it asked for a key, so its card
/// was far above the end of the chat the button opened. The button shows the request itself now.
@MainActor
final class OpenToAnswerTests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Pictures only when asked: `TEST_RUNNER_SHOTS_DIR=<folder>`; `TEST_RUNNER_SHOTS_NAME` goes before each name.
    private func shot(_ name: String) {
        guard let dir = env["SHOTS_DIR"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
    }

    private func openList(_ extra: [String]) {
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-macConductor", "17",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"] + extra
        app.launch()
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

    private func tapOpenToAnswer() {
        let open = app.buttons["agent-open-to-answer"].firstMatch
        XCTAssertTrue(app.reveal(open).waitForExistence(timeout: 10))
        shot("1-list")
        open.tap()
    }

    /// The whole request, at once: no scrolling, no searching.
    func testTheRequestShowsAtOnceThoughTheAgentWentOn() {
        openList(["-buriedKey"])
        tapOpenToAnswer()
        let allow = app.buttons["secure-allow"].firstMatch
        _ = allow.waitForExistence(timeout: 8)
        shot("2-answer")
        XCTAssertTrue(allow.exists && allow.isHittable, "Allow once is on screen")
        XCTAssertTrue(allow.isEnabled)
        XCTAssertTrue(app.buttons["secure-deny"].firstMatch.isHittable, "Don’t allow is on screen")
        XCTAssertTrue(app.staticTexts["command-text"].firstMatch.label.contains("get secrets -o name"), "the whole command")
        allow.tap()
        XCTAssertTrue(app.buttons["agent-open-to-answer"].waitForNonExistence(timeout: 10), "answered, so the agent asks no more")
    }

    /// The phone's copy of the chat does not hold the card: the Mac's own.
    func testACardThePhoneNeverGotComesFromTheMac() {
        openList(["-lostKey"])
        tapOpenToAnswer()
        XCTAssertTrue(app.buttons["secure-allow"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["secure-allow"].firstMatch.isHittable)
        app.buttons["secure-deny"].firstMatch.tap()
        XCTAssertTrue(any("request-sheet").waitForNonExistence(timeout: 6))
    }

    func testOneThatIsOverSaysSo() {
        openList(["-goneKey"])
        tapOpenToAnswer()
        let line = app.staticTexts["request-line"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        XCTAssertTrue(line.label.contains("no longer waiting"), line.label)
        shot("3-over")
        XCTAssertFalse(app.buttons["secure-allow"].exists)
        app.buttons["request-close"].firstMatch.tap()
        XCTAssertTrue(line.waitForNonExistence(timeout: 6))
    }

    func testTheKeyBoxSaysItIsOnTheMac() {
        openList(["-boxKey"])
        tapOpenToAnswer()
        let line = app.staticTexts["request-line"].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        XCTAssertTrue(line.label.contains("on your Mac"), line.label)
    }

    /// The card itself, not its button, and a tapped notification: the agent's chat, with the request over it.
    func testTheChatShowsARequestItsAgentWentOnUnder() {
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-buriedKey", "-tapNotification", "c1"]
        app.launch()
        XCTAssertTrue(app.buttons["secure-allow"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["secure-allow"].firstMatch.isHittable)
        shot("4-notification")
        app.buttons["request-close"].firstMatch.tap()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 6), "its chat is under it")
        sleep(3)
        XCTAssertFalse(app.buttons["request-close"].exists, "closed is closed")
    }

    /// A long command is read to its end first, here too.
    func testALongCommandCanBeReadAndAllowed() {
        openList(["-buriedKey", "-keyLong"])
        tapOpenToAnswer()
        let allow = app.buttons["secure-allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 8))
        XCTAssertFalse(allow.isEnabled)
        shot("5-long")
        let below = any("command-below")
        let from = below.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -1.5))
        for _ in 0..<25 where !allow.isEnabled {
            from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -260)))
        }
        XCTAssertTrue(allow.isEnabled, below.label)
        XCTAssertTrue(app.reveal(allow).isHittable)
        shot("6-long-read")
    }
}
