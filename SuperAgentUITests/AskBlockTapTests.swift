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

    /// The agents list: behind the title on an iPhone, already beside the chat on an iPad.
    private func openAgents(_ app: XCUIApplication) {
        let summary = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch
        let row = app.descendants(matching: .any).matching(identifier: "agent-row").firstMatch
        let end = Date().addingTimeInterval(20)
        while Date() < end, !summary.exists, !row.exists { usleep(200_000) }
        XCTAssertTrue(summary.exists || row.exists, "the Conductor's agents, or the way to them")
        if !row.exists { summary.tap() }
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

    /// The agent goes on (its next step arrives) while the answer is still on its way: the question
    /// stays answered and takes no second answer (2026-12-22: its buttons came back to life).
    func testAnAnswerOnItsWayStaysAnsweredWhenTheAgentGoesOn() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withAsk", "-askLate", "-planAt", "8", "-openChat", "c1", "-tab", "projects"]
        app.launch()
        let ship = app.buttons["Ship it"].firstMatch
        XCTAssertTrue(ship.waitForExistence(timeout: 15))
        ship.tap()
        let answered = app.descendants(matching: .any).matching(identifier: "ask-answered").firstMatch
        XCTAssertTrue(answered.waitForExistence(timeout: 5))
        // The next step has landed.
        Thread.sleep(forTimeInterval: 9)
        shot(app, "ask-still-sending")
        XCTAssertTrue(answered.exists, "still answered while the reply is on its way")
        let wait = app.buttons.matching(NSPredicate(format: "identifier == 'ask-option' AND label == 'Wait'")).firstMatch
        if wait.exists { wait.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'Waiting for the Mac' OR label == 'Sending'")).count, 1, "one answer went out, not two")
    }

    /// Sending holds the question; a refusal says so and lets the person try again, in the chat and on
    /// an agent's card.
    func testAnAnswerThatWasNotSentSaysSoAndCanGoAgain() {
        for style in ["light", "dark"] {
            for mac in ["slow", "fail"] {
                let app = XCUIApplication()
                app.launchArguments = ["-sidebarHarness", "-withAsk", "-askMac", mac, "-openChat", "c1", "-tab", "projects"]
                XCUIDevice.shared.appearance = style == "dark" ? .dark : .light
                app.launch()
                let ship = app.buttons["Ship it"].firstMatch
                XCTAssertTrue(ship.waitForExistence(timeout: 15))
                ship.tap()
                check(app, mac, "chat-\(mac)-\(style)", other: "Wait")

                app.launchArguments = ["-sidebarHarness", "-withConductor", "-askMac", mac, "-openChat", "cm", "-tab", "projects"]
                app.launch()
                openAgents(app)
                let yes = app.reveal(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Yes, run it'")).firstMatch)
                XCTAssertTrue(yes.waitForExistence(timeout: 20))
                yes.tap()
                check(app, mac, "card-\(mac)-\(style)", other: nil)
            }
        }
        XCUIDevice.shared.appearance = .light
    }

    private func check(_ app: XCUIApplication, _ mac: String, _ name: String, other: String?) {
        let any = app.descendants(matching: .any)
        let failed = any.matching(identifier: "ask-failed").firstMatch
        let held = any.matching(identifier: "ask-answered").firstMatch
        if mac == "slow" {
            XCTAssertTrue(held.waitForExistence(timeout: 5), "held while it is sending: \(name)")
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertTrue(held.exists && !failed.exists)
        } else {
            XCTAssertTrue(failed.waitForExistence(timeout: 6), "it says it was not sent: \(name)")
            XCTAssertFalse(held.exists)
            XCTAssertTrue(app.buttons["ask-retry"].firstMatch.exists)
        }
        shot(app, name)
        if mac == "fail" {
            app.buttons["ask-retry"].firstMatch.tap()
            XCTAssertTrue(held.waitForExistence(timeout: 3), "trying again holds it again: \(name)")
        }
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
        openAgents(app)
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
