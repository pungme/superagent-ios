import XCTest

/// A permission request reads the same wherever it shows, and the same as on the Mac
/// (2026-12-01, "why is the CTA different???"): **Deny**, then **Allow** on the right (2027-01-01), never "Approve".
/// The places: the Conductor chat's card, the agents list, an opened agent, and a chat's own
/// approval card. `SHOTS_DIR` keeps the screenshots, light and dark.
@MainActor
final class PermissionWordsUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    /// Allow and Deny inside `scope`, Allow first (left of Deny on one row, or above it).
    private func checkOrder(_ scope: XCUIElement, _ app: XCUIApplication, _ place: String) {
        let allow = scope.buttons.matching(NSPredicate(format: "label == 'Allow'")).firstMatch
        let deny = scope.buttons.matching(NSPredicate(format: "label == 'Deny'")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 8), "\(place): an Allow button")
        XCTAssertTrue(deny.exists, "\(place): a Deny button")
        let a = allow.frame, d = deny.frame
        XCTAssertTrue(d.maxX <= a.minX + 1, "\(place): Allow is right of Deny (\(a) vs \(d))")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Approve'")).firstMatch.exists,
                       "\(place): no Approve anywhere")
    }

    func testAllowThenDenyEverywhere() {
        // The app follows the device's appearance: set it from the Mac (`simctl ui <udid> appearance
        // dark`) and pass PERM_MODE=dark, or run both passes in whatever the device shows.
        let mode = ProcessInfo.processInfo.environment["PERM_MODE"]
        let passes: [Bool] = mode == "dark" ? [true] : mode == "light" ? [false] : [false, true]
        for dark in passes {
            let tag = dark ? "dark" : "light"
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launch()

            // 1. The Conductor's chat: the card of an agent that asks.
            let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10), "the Conductor row is listed")
            row.tapConductorRow()
            // On an iPhone the chat carries the request as its own card (conductor-escalation); on an
            // iPad the agents column sits beside the chat and the request is on the agent's card there
            // (ConductorSummary is left out then: it would say the same thing twice).
            let card = app.descendants(matching: .any).matching(identifier: "conductor-needs-line").firstMatch
            let besideAllow = app.descendants(matching: .any).matching(identifier: "agent-approve").firstMatch
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline && !card.exists && !besideAllow.exists { usleep(300_000) }
            XCTAssertTrue(card.exists || besideAllow.exists, "the Conductor shows the agent's request")
            sleep(2)
            if card.exists {
                XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "conductor-escalation").firstMatch.exists,
                               "the Conductor's chat carries no agent's Allow/Deny card on top")
                shot(app, "perm-conductor-chat-\(tag)")
                // 2. The agents list: the card's own Allow / Deny.
                let summary = app.descendants(matching: .any)["conductor-summary"].firstMatch
                XCTAssertTrue(summary.waitForExistence(timeout: 8))
                summary.tap()
            } else {
                shot(app, "perm-conductor-beside-\(tag)")
            }
            let listAllow = app.descendants(matching: .any).matching(identifier: "agent-approve").firstMatch
            XCTAssertTrue(listAllow.waitForExistence(timeout: 10), "an agent in the list asks")
            XCTAssertEqual(listAllow.label, "Allow")
            let listDeny = app.descendants(matching: .any).matching(identifier: "agent-deny").firstMatch
            XCTAssertLessThan(listDeny.frame.minX, listAllow.frame.minX, "agents list: Allow on the right")
            sleep(1)
            shot(app, "perm-agents-\(tag)")

            // 3. That agent opened.
            let asking = app.descendants(matching: .any).matching(identifier: "agent-row")
                .containing(NSPredicate(format: "label CONTAINS 'invoice rounding'")).firstMatch
            // On a small screen its row is not built until the list is scrolled to it.
            for _ in 0..<8 where !asking.waitForExistence(timeout: 1.5) { app.scrollUp() }
            XCTAssertTrue(asking.exists, "the agent that asks is in the list")
            app.reveal(asking).tap()
            let openAllow = app.descendants(matching: .any).matching(identifier: "agent-open-approve").firstMatch
            if openAllow.waitForExistence(timeout: 6) {
                XCTAssertEqual(openAllow.label, "Allow")
                let openDeny = app.descendants(matching: .any).matching(identifier: "agent-open-deny").firstMatch
                XCTAssertLessThan(openDeny.frame.minX, openAllow.frame.minX, "opened agent: Allow on the right")
                sleep(1)
                shot(app, "perm-agent-open-\(tag)")
            } else {
                shot(app, "perm-agent-open-missing-\(tag)")
                XCTFail("the opened agent shows its request")
            }
            app.terminate()

            // 4. A chat's own approval card.
            let chat = XCUIApplication()
            chat.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-toolApproval"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            chat.launch()
            let allow = chat.buttons["Allow"]
            for _ in 0..<5 where !allow.waitForExistence(timeout: 3) { chat.swipeUp() }
            checkOrder(chat, chat, "chat card")
            shot(chat, "perm-chat-\(tag)")
            chat.terminate()
        }
    }
}

/// A tap answers the card drawn under the finger, or none. Real agent cards in the real list, made-up agents that
/// trade places (`-agentsTrade`, TapWatch): while cards glided, Allow on one answered another (2026-12-30).
@MainActor
final class AnswerUnderTheFingerUITests: XCTestCase {
    private struct Watch { var touches = 0; var moving = 0; var answers: [(drawn: String, answered: String, after: Int)] = [] }

    private func open(_ more: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-diagnostics.askedAt", "99999999999", "-withConductor", "-conductorPollFast",
                               "-agentsTrade", "-openChat", "cm", "-tab", "projects"] + more
        app.launch()
        let allow = app.buttons.matching(identifier: "agent-approve").firstMatch
        let line = app.descendants(matching: .any).matching(identifier: "conductor-needs-line").firstMatch
        let end = Date().addingTimeInterval(20)
        while Date() < end, !allow.exists, !line.exists { usleep(200_000) }
        if !allow.exists { app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch.tap() }
        XCTAssertTrue(allow.waitForExistence(timeout: 10), "the agents list shows its cards")
        sleep(2)
        return app
    }

    private func watch(_ app: XCUIApplication) -> Watch {
        let label = app.descendants(matching: .any).matching(identifier: "tap-watch").firstMatch.label
        var w = Watch()
        for part in label.split(separator: " ") {
            let p = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard p.count == 2 else { continue }
            if p[0] == "touches" { w.touches = Int(p[1]) ?? 0 }
            if p[0] == "moving" { w.moving = Int(p[1]) ?? 0 }
            if p[0] == "answers" {
                w.answers = p[1].split(separator: ",").map {
                    let a = $0.split(whereSeparator: { ">@".contains($0) }).map(String.init)
                    return (a[0], a[1], Int(a[2]) ?? -1)
                }
            }
        }
        add(XCTAttachment(string: label))
        print("TAPWATCH", label)
        return w
    }

    func testATapNeverAnswersAnotherCard() {
        let app = open([])
        // Many quick taps on one spot: the cards change places under it again and again.
        let second = app.buttons.matching(identifier: "agent-approve").element(boundBy: 1)
        if UIDevice.current.userInterfaceIdiom == .pad {
            // By place: on iPad XCTest finds no hit point for a button that is changing places.
            let f = second.frame, spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY))
            for _ in 0..<60 { spot.doubleTap() }
        } else {
            for _ in 0..<16 { second.tap(withNumberOfTaps: 10, numberOfTouches: 1) }
        }
        let w = watch(app)
        XCTAssertGreaterThan(w.touches, 100, "the taps arrived")
        XCTAssertGreaterThan(w.answers.count, 20, "taps on cards that stand still answer")
        for a in w.answers { XCTAssertEqual(a.answered, a.drawn, "answered the card drawn under the finger") }
        XCTAssertEqual(w.moving, 0, "no card with a request is drawn away from its place")
        XCTAssertTrue(w.answers.allSatisfy { $0.after >= 300 }, "a card that just came under the finger takes no answer: \(w.answers.map(\.after).sorted().prefix(5))")
    }

    /// A request waits in a chat with the finger over its button; the next one arrives and takes that place. The tap
    /// that was on its way must not answer it.
    private func requestsArrive(_ kind: String, button: NSPredicate) {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-diagnostics.askedAt", "99999999999", "-openChat", "c1", "-tab", "projects", "-requestsArrive", kind]
        app.launch()
        let yes = app.buttons.matching(button).firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 20))
        sleep(2)
        let f = yes.frame, spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY))
        // Still standing there alone: a normal tap answers at once.
        spot.tap()
        XCTAssertEqual(watch(app).answers.count, 1, "one tap, one answer")
        let end = Date().addingTimeInterval(24)
        while Date() < end { spot.doubleTap() }
        let w = watch(app)
        XCTAssertGreaterThan(w.touches, 30, "the taps arrived")
        XCTAssertGreaterThan(Set(w.answers.map(\.answered)).count, 3, "requests that stand still are answered")
        for a in w.answers { XCTAssertEqual(a.answered, a.drawn, "answered the card drawn under the finger") }
        XCTAssertTrue(w.answers.allSatisfy { $0.after >= 300 }, "a request that just came under the finger takes no answer: \(w.answers.map(\.after).sorted().prefix(5))")
    }
    func testALateRequestInAChatTakesNoAnswer() { requestsArrive("approval", button: NSPredicate(format: "label == 'Allow'")) }
    func testALateQuestionInAChatTakesNoAnswer() { requestsArrive("ask", button: NSPredicate(format: "identifier == 'ask-option' AND label == 'Ship it'")) }
    func testALateKeyRequestInAChatTakesNoAnswer() { requestsArrive("key", button: NSPredicate(format: "identifier == 'secure-allow'")) }

    /// The finger comes down just after another request took the place, too soon to have read it, and rests there.
    /// However long it rests, that request is not answered; one that stood there already is.
    private func pressesSlowly(_ app: XCUIApplication, _ button: XCUIElement, press: Double = 0.7, for seconds: Double = 26) {
        let f = button.frame, spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY))
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { spot.press(forDuration: press) }
        let w = watch(app)
        XCTAssertGreaterThan(w.touches, 8, "the presses arrived")
        XCTAssertGreaterThan(w.answers.count, 1, "requests that stand still are answered")
        for a in w.answers { XCTAssertEqual(a.answered, a.drawn, "answered the card drawn under the finger") }
        XCTAssertTrue(w.answers.allSatisfy { $0.after >= 400 }, "a request that had just come when the finger came down takes no answer: \(w.answers.map(\.after).sorted().prefix(5))")
    }
    private func slowPressInAChat(_ kind: String, button: NSPredicate) {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-diagnostics.askedAt", "99999999999", "-openChat", "c1", "-tab", "projects", "-requestsArrive", kind]
        app.launch()
        let yes = app.buttons.matching(button).firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 20))
        sleep(2)
        yes.press(forDuration: 0.7)
        XCTAssertEqual(watch(app).answers.count, 1, "a slow press on a request that stands still answers")
        pressesSlowly(app, yes)
    }
    func testASlowPressOnALateRequestTakesNoAnswer() { slowPressInAChat("approval", button: NSPredicate(format: "label == 'Allow'")) }
    func testASlowPressOnALateQuestionTakesNoAnswer() { slowPressInAChat("ask", button: NSPredicate(format: "identifier == 'ask-option' AND label == 'Ship it'")) }
    func testASlowPressOnALateKeyRequestTakesNoAnswer() { slowPressInAChat("key", button: NSPredicate(format: "identifier == 'secure-allow'")) }
    /// The Mac's own question in the open sheet makes way for the next one, with the same buttons.
    private func macQuestion(_ more: [String] = []) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-diagnostics.askedAt", "99999999999", "-openChat", "c1", "-tab", "projects",
                               "-requestsArrive", "mac", "-macAskSheet"] + more
        app.launch()
        let yes = app.buttons["mac-ask-go"]
        XCTAssertTrue(yes.waitForExistence(timeout: 20), "the sheet with the Mac's question")
        sleep(2)
        return (app, yes)
    }
    func testALateQuestionOfTheMacTakesNoAnswer() {
        let (app, yes) = macQuestion()
        let f = yes.frame, spot = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY))
        spot.tap()
        XCTAssertEqual(watch(app).answers.count, 1, "one tap, one answer")
        let end = Date().addingTimeInterval(24)
        while Date() < end { spot.doubleTap() }
        let w = watch(app)
        XCTAssertGreaterThan(Set(w.answers.map(\.answered)).count, 3, "questions that stand still are answered")
        for a in w.answers { XCTAssertEqual(a.answered, a.drawn, "answered the question under the finger") }
        XCTAssertTrue(w.answers.allSatisfy { $0.after >= 400 }, "a question that had just come takes no answer: \(w.answers.map(\.after).sorted().prefix(5))")
    }
    /// The sheet drawn up to its full height, and down again: its buttons are where they are drawn, and answer.
    func testTheMacsQuestionAnswersAfterItsSheetWasDragged() {
        let (app, yes) = macQuestion(["-agentsStay"])
        func drag(_ from: CGFloat, _ to: CGFloat) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: to)))
            usleep(1_200_000)
        }
        drag(app.descendants(matching: .any)["mac-ask-title"].frame.minY / app.frame.height - 0.03, 0.1)
        yes.tap()
        XCTAssertEqual(watch(app).answers.count, 1, "drawn up, one tap answers")
        drag(app.descendants(matching: .any)["mac-ask-title"].frame.minY / app.frame.height - 0.03, 0.6)
        yes.tap()
        XCTAssertEqual(watch(app).answers.count, 2, "down again, one tap answers")
    }
    func testASlowPressOnALateQuestionOfTheMacTakesNoAnswer() {
        let (app, yes) = macQuestion()
        yes.press(forDuration: 0.7)
        XCTAssertEqual(watch(app).answers.count, 1, "a slow press on a question that stands still answers")
        pressesSlowly(app, yes)
    }

    /// 0.3 s: held longer, a card in the list opens its menu or is picked up, and answers nothing.
    func testASlowPressInTheAgentsListTakesNoLateAnswer() {
        let app = open([])
        pressesSlowly(app, app.buttons.matching(identifier: "agent-approve").element(boundBy: 1), press: 0.3)
    }

    /// A Conductor in a split tile shows the first request itself.
    private func split(_ more: [String]) -> (XCUIApplication, XCUIElement) {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-diagnostics.askedAt", "99999999999", "-withConductor", "-agentsTrade",
                               "-split", "cm,c2", "-splitLate", "-openChat", "c2", "-tab", "projects"] + more
        app.launch()
        let allow = app.descendants(matching: .any).matching(identifier: "conductor-escalation").firstMatch.buttons["Allow"].firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 20), "the split tile shows the card")
        sleep(2)
        return (app, allow)
    }
    func testASlowPressOnTheSplitCardTakesNoLateAnswer() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "splits are the iPad's")
        let (app, allow) = split([])
        // Shorter: the first request changes every 1.2 seconds, and one that stands still has to be answered too.
        pressesSlowly(app, allow, press: 0.4)
    }
    func testASlowPressOnTheSplitCardAnswersWhenItStands() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "splits are the iPad's")
        let (app, allow) = split(["-agentsStay"])
        allow.press(forDuration: 0.7)
        XCTAssertEqual(watch(app).answers.count, 1)
    }

    func testASlowPressOnACardThatStandsAnswers() {
        let app = open(["-agentsStay"])
        for i in 0..<3 {
            app.buttons.matching(identifier: "agent-approve").element(boundBy: i).press(forDuration: 0.3)
            XCTAssertEqual(watch(app).answers.count, i + 1, "one slow press, one answer")
        }
    }

    /// The agent opened by itself.
    func testTheOpenedAgentTakesATapAndASlowPress() {
        let app = open(["-agentsStay"])
        app.descendants(matching: .any).matching(identifier: "agent-row").firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.15)).tap()
        let allow = app.buttons.matching(identifier: "agent-open-approve").firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
        sleep(2)
        allow.tap()
        XCTAssertEqual(watch(app).answers.count, 1)
        allow.press(forDuration: 0.7)
        XCTAssertEqual(watch(app).answers.count, 2)
    }

    func testANormalTapAnswersAtOnce() {
        let app = open(["-agentsStay"])
        for i in 0..<3 {
            app.buttons.matching(identifier: "agent-approve").element(boundBy: i).tap()
            XCTAssertEqual(watch(app).answers.count, i + 1, "one tap, one answer")
        }
        XCTAssertEqual(Set(watch(app).answers.map(\.answered)).count, 3)
        for a in watch(app).answers { XCTAssertEqual(a.answered, a.drawn) }
    }
}
