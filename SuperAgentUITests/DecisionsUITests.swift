import XCTest

/// Everything that waits, one after another, on one sheet (2026-12-30, "user can go through it one by one").
@MainActor
final class DecisionsUITests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private var count: String { any("decision-count").label }
    /// The sheet itself: the innermost thing that holds both its close button and its Later. Beside it an iPad shows the
    /// agents list, whose cards carry options, pictures and the same questions.
    private var sheet: XCUIElement {
        let holds = app.descendants(matching: .any).containing(.button, identifier: "request-close").containing(.button, identifier: "decision-later")
        let n = holds.count
        XCTAssertGreaterThan(n, 0, "the sheet is up")
        return holds.element(boundBy: max(n - 1, 0))
    }
    private func inSheet(_ id: String) -> XCUIElementQuery { sheet.descendants(matching: .any).matching(identifier: id) }

    /// Until it has not moved for a while: a card that moved takes no answer for half a second, on purpose, and how long
    /// the keyboard moves the sheet differs by device.
    private func waitUntilStill(_ e: XCUIElement) {
        let end = Date().addingTimeInterval(20)
        var was = e.frame, since = Date()
        while Date() < end {
            usleep(100_000)
            let now = e.frame
            if now != was { (was, since) = (now, Date()) } else if Date().timeIntervalSince(since) >= 1.5 { return }
        }
        XCTFail("the sheet never stood still")
    }

    /// Pictures only of a newer Mac's list, and when asked: `TEST_RUNNER_SHOTS_DIR=<folder>`; `TEST_RUNNER_SHOTS_NAME` goes before each name (dark: `simctl ui <udid> appearance dark`).
    private func shot(_ name: String) {
        guard pictures, let dir = env["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
    }

    private var pictures = false
    private func open(_ extra: [String] = [], pictures wanted: Bool = false) {
        pictures = wanted
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-macConductor", "17",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-decisions", "-buriedKey"] + extra
        app.launch()
        let row = any("conductor-row")
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        let line = any("conductor-needs-line"), card = app.buttons["decisions-one-by-one"].firstMatch
        let end = Date().addingTimeInterval(15)
        while Date() < end, !line.exists, !card.exists { usleep(200_000) }
        if pictures { sleep(2) }
        shot("0-where-it-says-so")
        if line.exists { line.tap() } else { card.tap() }
        XCTAssertTrue(any("decision-count").waitForExistence(timeout: 10))
        sleep(1)
    }

    /// A Conductor's row tapped on the Live Activity while an answer is being typed: its sessions come up, nothing is
    /// answered, and the words are there again.
    private func rowWhileTyping(_ name: String, _ sheetUp: () -> Void) {
        sheetUp()
        for _ in 0..<2 { app.buttons["decision-later"].firstMatch.tap(); usleep(700_000) }
        let other = app.reveal(app.buttons["decision-other"].firstMatch, swipes: 20)
        other.tap()
        let own = any("decision-own")
        XCTAssertTrue(own.waitForExistence(timeout: 4))
        own.typeText("After lunch")
        shot("\(name)-1-typed")
        XCUIDevice.shared.system.open(URL(string: "superagent://summary?machine=harness&project=w2&open=sessions")!)
        XCTAssertTrue(any("sessions-answer").waitForExistence(timeout: 8), "the list is up")
        XCTAssertFalse(any("decision-own").exists)
        sleep(1)
        shot("\(name)-2-list")
        any("sessions-answer").tap()
        XCTAssertTrue(any("decision-count").waitForExistence(timeout: 8))
        XCTAssertEqual(count, "Decision 1 of 4", "nothing was answered")
        for _ in 0..<2 { app.buttons["decision-later"].firstMatch.tap(); usleep(700_000) }
        XCTAssertTrue(any("decision-own").waitForExistence(timeout: 4))
        XCTAssertEqual(any("decision-own").value as? String, "After lunch")
        shot("\(name)-3-again")
    }
    func testARowOnTheCardWhileTypingOnAConductorsPage() { rowWhileTyping("page") { open(); pictures = true } }
    func testARowOnTheCardWhileTypingOnTheCardsOwnSheet() {
        rowWhileTyping("card") {
            pictures = true
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-macConductor", "17", "-decisions", "-buriedKey"]
            app.launch()
            sleep(3)
            XCUIDevice.shared.system.open(URL(string: "superagent://summary?machine=harness&open=needs")!)
            XCTAssertTrue(any("decision-count").waitForExistence(timeout: 12))
        }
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
        let send = app.buttons["decision-own-send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        waitUntilStill(send) // the keyboard moves the card
        send.tap()

        XCTAssertTrue(any("decision-end").waitForExistence(timeout: 8))
        sleep(1)
        shot("5-end")
        app.buttons["decision-now"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Deny"].firstMatch.waitForExistence(timeout: 4), "what was kept for later still waits")
    }

    /// A technical question leads with the agent's plain words and ALWAYS has the whole question under them, also when it is
    /// long and asks in its last line; the sheet scrolls, and nothing lies over a word or a choice.
    /// `TEST_RUNNER_BIG=1`: at the largest text size.
    func testATechnicalQuestionInPlainWords() {
        let big = env["BIG"] == "1", name = big ? "big-" : ""
        open(["-decisionPlain"] + (big ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []), pictures: true)
        // Looked up each time, and only on the sheet: beside it an iPad shows the agents list.
        var plain: XCUIElement { inSheet("ask-plain").firstMatch }
        var original: XCUIElement { inSheet("ask-original").firstMatch }
        var options: XCUIElementQuery { inSheet("ask-option") }
        func next(_ want: String) {
            app.buttons["decision-later"].firstMatch.tap()
            XCTAssertEqual(count, want)
            sleep(1)
        }
        func whole() {
            XCTAssertFalse(sheet.buttons["Show all"].exists)
            XCTAssertLessThanOrEqual(plain.frame.maxY, original.frame.minY)
            XCTAssertLessThanOrEqual(original.frame.maxY, options.firstMatch.frame.minY, "no button over the text")
            XCTAssertGreaterThanOrEqual(original.frame.minX, sheet.frame.minX)
            XCTAssertLessThanOrEqual(original.frame.maxX, sheet.frame.maxX)
        }
        XCTAssertEqual(count, "Decision 1 of 3")
        XCTAssertTrue(plain.waitForExistence(timeout: 8))
        XCTAssertTrue(original.label.hasPrefix("The sorter in `src/list/order.ts`"))
        XCTAssertTrue(original.label.hasSuffix("Turn off two-factor and take the site offline while I change it?"))
        XCTAssertEqual(options.count, 3)
        whole()
        // As tall as its words need: about 560 characters never fit in three lines.
        let line = original.frame.width / (big ? 20 : 7)
        XCTAssertGreaterThan(original.frame.height, CGFloat(original.label.count) / line * 8)
        sleep(1)
        shot("\(name)plain-1-long")
        // Its last line, the one that asks, comes into sight between the bars.
        let bar = app.buttons["decision-later"].firstMatch.frame.minY, top = any("decision-count").frame.maxY
        for _ in 0..<30 where original.frame.maxY > bar {
            let c = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            c.press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: 0, dy: -200)), withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTAssertLessThanOrEqual(original.frame.maxY, bar, "the last line is above the buttons")
        XCTAssertGreaterThan(original.frame.maxY, top + 40, "and below the bar at the top")
        sleep(1)
        shot("\(name)plain-1-long-last-line")
        let last = app.reveal(options.element(boundBy: 2))
        XCTAssertTrue(last.isHittable, "every choice can be reached")
        sleep(1)
        shot("\(name)plain-2-long-end")
        XCTAssertEqual(count, "Decision 1 of 3", "looking answers nothing")
        next("Decision 2 of 3")
        XCTAssertEqual(original.label, "Push --force to origin/main (drops 3 commits of Ceren)?")
        whole()
        if !big { XCTAssertTrue(original.isHittable, "in sight without a tap") }
        XCTAssertTrue(plain.label.contains("[shared version](https://evil.example/x)"), "bare text, no link")
        shot("\(name)plain-3-force-push")
        next("Decision 3 of 3")
        XCTAssertFalse(plain.exists, "without a summary the question stands as ever")
        XCTAssertEqual(options.count, 3)
        shot("\(name)plain-4-without")
    }

    private func drag(_ dy: CGFloat, _ times: Int) {
        let c = app.drawn.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        for _ in 0..<times { c.press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: 0, dy: dy)), withVelocity: .default, thenHoldForDuration: 0.1) }
        sleep(1)
    }
    private func openLong(_ extra: [String] = []) -> String {
        let big = env["BIG"] == "1"
        open(["-decisionLong"] + extra + (big ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []), pictures: true)
        return big ? "big-" : ""
    }

    /// The next question opens at its top, its summary in sight, however far down the one before was read: after Later, after
    /// Back and after an answer. A permission request stays as it was: where it lands is only written down here.
    func testTheNextQuestionOpensAtItsTop() {
        let name = openLong()
        var top: CGFloat { any("decision-count").frame.maxY }
        func opensAtTop(_ word: String, _ want: String, _ how: String) {
            XCTAssertEqual(count, want, how)
            let plain = inSheet("ask-plain").firstMatch
            XCTAssertTrue(plain.label.hasPrefix("The \(word) list"), how)
            XCTAssertGreaterThanOrEqual(plain.frame.minY, top, "\(how): its summary is below the bar at the top")
            XCTAssertLessThan(plain.frame.minY, app.buttons["decision-later"].firstMatch.frame.minY, how)
            shot("\(name)top-\(how)")
        }
        let back = app.buttons["decision-back"].firstMatch, later = app.buttons["decision-later"].firstMatch
        XCTAssertLessThanOrEqual(back.frame.height, later.frame.height + 1, "Back is on one line, as Later")
        for b in [back, later] {
            XCTAssertGreaterThanOrEqual(b.frame.height, 44)
            XCTAssertGreaterThanOrEqual(b.frame.minX, 0)
            XCTAssertLessThanOrEqual(b.frame.maxX, app.drawn.frame.maxX)
        }
        XCTAssertLessThan(back.frame.maxX, later.frame.minX)
        XCTAssertTrue(app.buttons["Allow"].firstMatch.waitForExistence(timeout: 5))
        later.tap(); sleep(1)
        opensAtTop("first", "Decision 2 of 3", "from-a-permission")
        drag(-250, 4)
        XCTAssertLessThan(inSheet("ask-plain").firstMatch.frame.maxY, top, "read on, the summary is out of sight")
        shot("\(name)read-down")
        later.tap(); sleep(1)
        opensAtTop("second", "Decision 3 of 3", "later")
        drag(-250, 4)
        back.tap(); sleep(1)
        opensAtTop("first", "Decision 2 of 3", "back")
        let option = app.reveal(inSheet("ask-option").firstMatch, swipes: 20)
        sleep(1)
        option.tap(); sleep(3)
        opensAtTop("second", "Decision 3 of 3", "answer")
        drag(-250, 4)
        back.tap(); sleep(1)
        drag(-250, 4)
        back.tap(); sleep(1)
        XCTAssertEqual(count, "Decision 1 of 3")
        let allow = app.buttons["Allow"].firstMatch
        XCTAssertTrue(allow.exists)
        print("PERMISSION-PLACE \(name) allow \(allow.frame) bar \(top)")
        shot("\(name)permission-after-back")
    }

    /// Nothing scrolls by itself while the same question is on screen: not when the list updates, not while an answer is typed.
    func testTheQuestionStaysWhereItIsRead() {
        let name = openLong(["-decisionLate"])
        app.buttons["decision-later"].firstMatch.tap(); sleep(1)
        drag(-200, 2)
        let was = inSheet("ask-original").firstMatch.frame
        XCTAssertEqual(count, "Decision 2 of 3")
        let end = Date().addingTimeInterval(50)
        while Date() < end, count == "Decision 2 of 3" { usleep(300_000) }
        XCTAssertEqual(count, "Decision 2 of 4", "something new waits")
        sleep(3)
        XCTAssertEqual(inSheet("ask-original").firstMatch.frame, was, "the list updated, the words stand still")
        let other = app.reveal(app.buttons["decision-other"].firstMatch, swipes: 20)
        sleep(1)
        other.tap()
        let own = any("decision-own")
        XCTAssertTrue(own.waitForExistence(timeout: 4))
        own.typeText("After")
        waitUntilStill(own)
        let typed = own.frame
        sleep(5)
        XCTAssertEqual(own.frame, typed, "nor while an answer is typed")
        own.typeText(" lunch")
        XCTAssertEqual(own.value as? String, "After lunch")
        XCTAssertEqual(count, "Decision 2 of 4")
        shot("\(name)typing")
    }

    /// Questions about something to look at (2027-01-01, "images should be attached no?"): pictures above the options or
    /// each with its own; a tap enlarges and answers nothing. `TEST_RUNNER_ONLY_DRAW=1` for an older build.
    func testQuestionsWithPictures() {
        open(["-decisionPictures"], pictures: true)
        let old = env["ONLY_DRAW"] == "1", pics = inSheet("agent-ask-picture")
        func next(_ want: String) {
            app.buttons["decision-later"].firstMatch.tap()
            XCTAssertEqual(count, want)
            sleep(2)
        }
        XCTAssertEqual(count, "Decision 1 of 4")
        XCTAssertTrue(pics.firstMatch.waitForExistence(timeout: 8))
        sleep(2)
        shot("pictures-1-sheets")
        if !old {
            XCTAssertTrue(inSheet("ask-option").firstMatch.isHittable, "the options stay in reach")
            pics.firstMatch.tap()
            sleep(2)
            shot("pictures-2-enlarged")
            app.buttons["Close"].firstMatch.tap()
            sleep(1)
            XCTAssertEqual(count, "Decision 1 of 4", "looking answers nothing")
        }
        next("Decision 2 of 4")
        shot("pictures-3-each-option")
        if !old {
            XCTAssertEqual(pics.count, 4)
            let first = inSheet("ask-option").firstMatch.frame, its = pics.firstMatch.frame
            XCTAssertEqual(first.minX, its.minX, accuracy: 1)
            XCTAssertEqual(first.width, its.width, accuracy: 1)
            XCTAssertLessThan(first.minY - its.maxY, 12, "the option stands right under its picture")
            XCTAssertLessThanOrEqual(pics.element(boundBy: 3).frame.maxX, app.frame.maxX)
        }
        next("Decision 3 of 4")
        shot("pictures-4-two-wide")
        next("Decision 4 of 4")
        XCTAssertEqual(inSheet("agent-ask-picture").count, 0, "no picture of another question")
        app.buttons["decision-back"].firstMatch.tap()
        sleep(1)
        app.reveal(inSheet("ask-option").element(boundBy: 1)).tap()
        // The answered card stays for a moment, without its Later; only then does the sheet go on to the next.
        let end = Date().addingTimeInterval(8)
        while Date() < end, count != "Decision 4 of 4" { usleep(200_000) }
        XCTAssertEqual(count, "Decision 4 of 4", "a tap on the option answers")
        XCTAssertTrue(app.buttons["decision-later"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(sheet.staticTexts["Keep the old exports?"].waitForExistence(timeout: 6), "the next question shows on the sheet")
    }

    /// A picture that cannot be shown keeps its place (2027-01-01): left out, the button that answers jumped to where the
    /// person was about to tap. Found missing 6 s after the card came, on purpose.
    func testAPictureThatCannotBeShownKeepsItsPlace() {
        open(["-decisionMissing"], pictures: true)
        let options = inSheet("ask-option"), missing = inSheet("agent-ask-picture-missing")
        func places() -> [CGRect] { options.allElementsBoundByIndex.map(\.frame) }
        func wait(for n: Int) {
            let end = Date().addingTimeInterval(20)
            while Date() < end, missing.count < n { usleep(200_000) }
            XCTAssertEqual(missing.count, n)
            sleep(1)
        }
        XCTAssertEqual(count, "Decision 1 of 2")
        XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 8))
        let before = places()
        XCTAssertEqual(before.count, 4)
        XCTAssertEqual(missing.count, 0, "measured before it is known")
        wait(for: 2)
        XCTAssertEqual(places(), before, "no answer moved")
        shot("missing-1-each-option")
        let tile = missing.firstMatch
        XCTAssertGreaterThan(tile.frame.height, 250, "as large as the picture would be")
        app.reveal(tile).tap()
        sleep(1)
        XCTAssertEqual(count, "Decision 1 of 2", "a tap on it answers nothing")
        XCTAssertTrue(sheet.staticTexts["Which version should I build?"].exists)

        app.buttons["decision-later"].firstMatch.tap()
        XCTAssertEqual(count, "Decision 2 of 2")
        XCTAssertTrue(options.firstMatch.waitForExistence(timeout: 8))
        let above = places()
        wait(for: 1)
        XCTAssertEqual(places(), above, "no answer moved")
        shot("missing-2-above")
    }

    /// Something new while one is on screen, and one the Mac answered: neither moves what the person looks at.
    func testNothingTakesThePlaceOfTheOneOnScreen() {
        open(["-decisionLate", "-decisionElsewhere"])
        let gone = any("decision-answered")
        XCTAssertTrue(gone.waitForExistence(timeout: 25))
        XCTAssertTrue(gone.label.contains("somewhere else"), gone.label)
        XCTAssertEqual(count, "Decision 1 of 5")
        XCTAssertFalse(app.buttons["secure-allow"].exists, "nothing left to tap")
        XCTAssertTrue(app.navigationBars["No longer waiting"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.navigationBars["Waiting for you"].exists)
        pictures = true
        shot("over-on-the-mac")
        app.buttons["decision-next"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Allow"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.navigationBars["Waiting for you"].waitForExistence(timeout: 3))
        sleep(1)
        shot("next-one-waits")
        // Answered here, and looked at again.
        let here = count
        app.reveal(app.buttons["Allow"].firstMatch).tap()
        let end = Date().addingTimeInterval(6)
        while Date() < end, count == here { usleep(200_000) }
        XCTAssertNotEqual(count, here, "goes on by itself")
        XCTAssertTrue(app.navigationBars["Waiting for you"].waitForExistence(timeout: 3))
        app.buttons["decision-back"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Already answered"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Allow"].firstMatch.isHittable)
        sleep(1)
        shot("answered-here")
    }

    /// A Mac that sends the whole list: the cards only lead to the sheet, which has every request of an agent and the
    /// Conductor's own.
    func testOnePlaceWithTheConductorsOwn() {
        open(["-decisionFeed"], pictures: true)
        for id in ["agent-approve", "agent-deny", "agent-turn", "agent-open-to-answer", "agent-ask", "conductor-escalation"] {
            XCTAssertFalse(any(id).exists, "\(id) answers beside the sheet")
        }
        XCTAssertEqual(count, "Decision 1 of 7")
        sleep(1)
        shot("1-key")
        app.buttons["secure-allow"].firstMatch.tap()
        let allow = app.buttons["Allow"].firstMatch
        // Two of the same agent, the older one first; then the Conductor's own.
        for (n, words) in [(2, "npm test"), (3, "force-with-lease"), (4, "git push origin main")] {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == 'approval-line' AND label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 8), words)
            XCTAssertEqual(count, "Decision \(n) of 7")
            sleep(1)
            shot(["2-command", "3-careful-command", "4-conductors-own"][n - 2])
            app.reveal(allow).tap()
        }
        XCTAssertTrue(app.staticTexts["Which header should the pricing page get?"].waitForExistence(timeout: 8))
        sleep(2)
        shot("5-question")
        app.buttons["decision-later"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Start the invoice export next?"].waitForExistence(timeout: 5))
        sleep(1)
        shot("6-conductors-question")
        app.reveal(app.buttons.matching(identifier: "ask-option").firstMatch).tap()
        XCTAssertTrue(app.staticTexts["Merge the shorter checkout into main?"].waitForExistence(timeout: 8))
        app.buttons["decision-later"].firstMatch.tap()
        XCTAssertTrue(any("decision-end").waitForExistence(timeout: 8))
        sleep(1)
        shot("7-end")
        app.buttons["decision-close"].firstMatch.tap()
        // The way back in, on the page: words and no answer.
        let line = any("conductor-needs-line"), card = any("agent-decide")
        XCTAssertTrue(line.waitForExistence(timeout: 6) || card.exists)
        XCTAssertFalse(app.buttons.matching(identifier: "ask-option").firstMatch.exists)
        shot("8-what-is-left")
    }
}
