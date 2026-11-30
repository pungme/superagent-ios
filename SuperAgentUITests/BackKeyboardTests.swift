import XCTest

/// Leaving a conversation takes the keyboard with it.
///
/// Typing in an agent and going Back left the keyboard up over the agents
/// list, covering it, with the field it belonged to nowhere on screen (iPhone,
/// TestFlight 227/228). Coming back to the agent must not throw it up again,
/// and what you had typed stays in the box.
final class BackKeyboardTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects"]
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// The Conductor's own chat, from its row in the sidebar.
    private func openConductor(_ app: XCUIApplication) {
        let row = app.staticTexts["landing-page"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["conductor-summary"].waitForExistence(timeout: 10))
    }

    private func agentRow(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "agent-row")
            .containing(NSPredicate(format: "label CONTAINS 'Tighten the hero copy'")).firstMatch
    }

    /// The agents list, then the agent.
    private func openAgent(_ app: XCUIApplication) {
        let row = agentRow(app)
        if !row.exists {
            app.descendants(matching: .any)["conductor-summary"].firstMatch.tap()
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the agents list is open")
        row.tap()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 10), "the agent's conversation is open")
    }

    /// Tap into the box and type; the keyboard is up.
    private func type(_ text: String, in app: XCUIApplication) throws -> XCUIElement {
        let field = app.composerField
        field.tap()
        let keyboard = app.keyboards.firstMatch
        // "Connect Hardware Keyboard" on: no on-screen keyboard to be left behind.
        guard keyboard.waitForExistence(timeout: 5) else { throw XCTSkip("no on-screen keyboard on this simulator") }
        field.typeText(text)
        return keyboard
    }

    private func assertKeyboardGone(_ app: XCUIApplication, _ why: String) {
        let gone = NSPredicate(format: "exists == false")
        let wait = XCTNSPredicateExpectation(predicate: gone, object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 5), .completed, why)
    }

    /// The system Back, which iOS 27 does not always file under a navigation bar.
    private func backButton(_ app: XCUIApplication) -> XCUIElement {
        let bar = app.navigationBars.buttons.firstMatch
        return bar.waitForExistence(timeout: 5) ? bar : app.buttons["Back"].firstMatch
    }

    private func edgeSwipe(_ app: XCUIApplication, to dx: CGFloat, hold: TimeInterval = 0.05) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.5))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5))
        from.press(forDuration: hold, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    func testBackFromAnAgentPutsTheKeyboardAwayAndKeepsTheDraft() throws {
        let app = launch()
        openConductor(app)
        openAgent(app)
        _ = try type("half a thought", in: app)
        shot(app, "agent-typing")

        backButton(app).tap()
        assertKeyboardGone(app, "the keyboard went with the agent")
        let row = agentRow(app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertTrue(row.isHittable, "the agents list is in view, not under a keyboard")
        shot(app, "back-on-the-list")

        // Back to the agent: no keyboard until you ask, and the words are kept.
        row.tap()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 10))
        sleep(1)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "coming back does not call the keyboard up")
        XCTAssertEqual(app.composerField.value as? String, "half a thought", "the draft is still in the box")
    }

    func testSwipingBackPutsTheKeyboardAway() throws {
        let app = launch()
        openConductor(app)
        openAgent(app)
        _ = try type("swipe", in: app)
        edgeSwipe(app, to: 0.95)
        assertKeyboardGone(app, "a finished swipe back takes the keyboard too")
        XCTAssertTrue(agentRow(app).waitForExistence(timeout: 5))
        XCTAssertTrue(agentRow(app).isHittable)
    }

    func testASwipeBackLetGoOfKeepsTheKeyboard() throws {
        let app = launch()
        openConductor(app)
        openAgent(app)
        let keyboard = try type("stay", in: app)
        // A short drag, let go: the swipe falls back and you never left.
        edgeSwipe(app, to: 0.2)
        sleep(1)
        XCTAssertTrue(app.composerField.isHittable, "still in the agent")
        XCTAssertTrue(keyboard.exists, "and still typing in it")
    }

    func testOpeningTheAgentsFromTheConductorPutsItsKeyboardAway() throws {
        let app = launch()
        openConductor(app)
        _ = try type("for main", in: app)
        app.descendants(matching: .any)["conductor-summary"].firstMatch.tap()
        assertKeyboardGone(app, "the Conductor's keyboard does not come along")
        XCTAssertTrue(agentRow(app).waitForExistence(timeout: 5))
        XCTAssertTrue(agentRow(app).isHittable)
    }
}
