import XCTest

/// An agent's ```ask question is a question with buttons, never a code box: a tap sends the
/// pick as your reply, the block shows what was chosen, and it cannot be answered twice.
final class AskBlockTapTests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testTappingAnOptionSendsItAndMarksTheBlockAnswered() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withAsk", "-openChat", "c1", "-tab", "projects"]
        app.launch()
        // The question and its options are on screen as buttons, and the JSON is nowhere.
        let ship = app.buttons["Ship it"].firstMatch
        XCTAssertTrue(ship.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Wait"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '\"question\"'")).firstMatch.exists,
                       "the raw block is never shown")
        XCTAssertFalse(app.staticTexts["ASK"].exists, "and it is not a code box")
        shot(app, "ask-before-tap")

        ship.tap()
        // The reply went out as your message: the option's label.
        XCTAssertTrue(app.staticTexts["Ship it"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Waiting for the Mac"].firstMatch.waitForExistence(timeout: 10)
                      || app.staticTexts["Sending"].firstMatch.waitForExistence(timeout: 2),
                      "what was tapped is sent as a message")
        // The block now says it is answered, once.
        let answered = app.descendants(matching: .any).matching(identifier: "ask-answered").firstMatch
        XCTAssertTrue(answered.waitForExistence(timeout: 5), "the block is marked answered")
        shot(app, "ask-after-tap")

        // The other option cannot be sent any more.
        let wait = app.buttons["Wait"].firstMatch
        wait.tap()
        let sentWait = app.staticTexts.matching(NSPredicate(format: "label == 'Wait'"))
        XCTAssertLessThanOrEqual(sentWait.count, 1, "a second answer was not sent (only the option's own label may show)")
    }

    func testSeveralChoicesAreTickedAndSentTogether() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withAskMulti", "-openChat", "c1", "-tab", "projects"]
        app.launch()
        let a = app.buttons["Build iOS for TestFlight"].firstMatch
        XCTAssertTrue(a.waitForExistence(timeout: 15))
        let send = app.buttons["ask-send"].firstMatch
        XCTAssertFalse(send.isEnabled, "nothing to send before something is ticked")
        a.tap()
        app.buttons["Move board cards to done"].firstMatch.tap()
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.staticTexts["Build iOS for TestFlight, Move board cards to done"].firstMatch.waitForExistence(timeout: 10),
                      "the reply is the chosen labels together")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "ask-answered").firstMatch.waitForExistence(timeout: 5))
    }

    /// Conductor Main: an agent that needs you shows its question with its options, and one tap
    /// answers it from here.
    func testAnAgentsQuestionIsAnsweredFromTheConductorPage() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
        app.launch()
        // The project and its agents in the title open the Agents list, where each agent that needs you carries its request.
        let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 20))
        summary.tap()
        // An option with a hint is read "label, hint" (VoiceOver), so match on how the label begins.
        let yes = app.reveal(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Yes, run it'")).firstMatch)
        XCTAssertTrue(yes.waitForExistence(timeout: 20), "the question's options are on the card")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '#167 Design review'")).firstMatch.exists)
        shot(app, "conductor-card-before")
        yes.tap()
        XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: yes)],
                                       timeout: 15) == .completed, "once answered the card has no question left")
        shot(app, "conductor-card-after")
    }
}
