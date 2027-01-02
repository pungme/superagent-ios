import XCTest

/// Swiping between the requests of "Waiting for you" ("Maybe i should be able to swipe to go left and right here",
/// 2027-01-02). `TEST_RUNNER_SHOTS_DIR=<folder>` and `TEST_RUNNER_SHOTS_NAME` for pictures, as in `DecisionsUITests`.
@MainActor
final class DecisionSwipeUITests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    private var count: String { any("decision-count").label }
    private var allow: XCUIElement { app.buttons["Allow"].firstMatch }

    private func shot(_ name: String) {
        guard let dir = env["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
    }

    private func open(_ extra: [String] = ["-decisionSwipe"]) {
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-macConductor", "17", "-noKeyboard",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-decisions", "-buriedKey"] + extra
            + (env["MORE"] ?? "").split(separator: " ").map(String.init)
        app.launch()
        let row = any("conductor-row")
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        let line = any("conductor-needs-line"), card = app.buttons["decisions-one-by-one"].firstMatch
        let end = Date().addingTimeInterval(15)
        while Date() < end, !line.exists, !card.exists { usleep(200_000) }
        if line.exists { line.tap() } else { card.tap() }
        XCTAssertTrue(any("decision-count").waitForExistence(timeout: 10))
    }

    /// A place on the card, measured by the bar over it: on an iPad and an open iPhone Duo the sheet is not the window.
    private func place(_ x: CGFloat, _ dy: CGFloat = 330) -> XCUICoordinate {
        let count = any("decision-count").frame, later = app.buttons.matching(NSPredicate(format: "identifier IN {'decision-later', 'decision-next'}")).firstMatch.frame
        let l = min(count.minX, later.minX), r = max(later.maxX, count.maxX)
        return spot(CGPoint(x: l + (r - l) * x, y: min(count.maxY + dy, later.minY - 30)))
    }
    private func spot(_ p: CGPoint) -> XCUICoordinate {
        let w = app.drawn
        return w.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x - w.frame.minX, dy: p.y - w.frame.minY))
    }
    private func swipe(from: CGFloat, to: CGFloat, hold: Double = 0, speed: XCUIGestureVelocity = .fast) {
        place(from).press(forDuration: 0.02, thenDragTo: place(to), withVelocity: speed, thenHoldForDuration: hold)
    }
    private var mirrored: Bool { (env["MORE"] ?? "").contains("RightToLeft") }
    private func next() { swipe(from: mirrored ? 0.2 : 0.8, to: mirrored ? 0.8 : 0.2); usleep(900_000) }
    private func before() { swipe(from: mirrored ? 0.8 : 0.2, to: mirrored ? 0.2 : 0.8); usleep(900_000) }

    /// Next, back, the soft stops, and that looking leaves everything as it was.
    func testSwipesOnlyLook() {
        open()
        XCTAssertEqual(count, "Decision 1 of 5")
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        shot("swipe-1")
        before()
        XCTAssertEqual(count, "Decision 1 of 5", "nothing before the first")
        for n in 2...5 { next(); XCTAssertEqual(count, "Decision \(n) of 5") }
        next()
        XCTAssertEqual(count, "Decision 5 of 5", "nothing after the last, and not the end page")
        XCTAssertFalse(any("decision-end").exists)
        for n in (1...4).reversed() { before(); XCTAssertEqual(count, "Decision \(n) of 5") }
        XCTAssertFalse(any("decision-answered").exists)
        XCTAssertTrue(allow.isHittable, "it still waits")
        // Half-way and slowly: back to its place.
        swipe(from: mirrored ? 0.4 : 0.7, to: mirrored ? 0.7 : 0.4, hold: 0.3, speed: .slow)
        usleep(900_000)
        XCTAssertEqual(count, "Decision 1 of 5")
        // Later and Back are what they were.
        app.buttons["decision-later"].firstMatch.tap()
        XCTAssertEqual(count, "Decision 2 of 5")
        app.buttons["decision-back"].firstMatch.tap()
        XCTAssertEqual(count, "Decision 1 of 5")
        // An answer goes to the one on screen, and to no other.
        next()
        allow.tap()
        sleep(2)
        XCTAssertEqual(count, "Decision 3 of 5", "on to the next by itself")
        before()
        XCTAssertTrue(any("decision-answered").waitForExistence(timeout: 3))
        before()
        XCTAssertEqual(count, "Decision 1 of 5")
        XCTAssertFalse(any("decision-answered").exists)
        XCTAssertTrue(allow.isHittable, "the one before was not answered with it")
    }

    /// What was ticked or typed and not sent is there again.
    func testHalfAnAnswerStays() {
        open()
        for _ in 0..<3 { next() }
        XCTAssertEqual(count, "Decision 4 of 5")
        app.buttons.matching(NSPredicate(format: "identifier == 'ask-option' AND label == 'Amount'")).firstMatch.tap()
        XCTAssertEqual(app.buttons["ask-send"].firstMatch.label, "Send 1 choice")
        next()
        let other = app.buttons["decision-other"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 3))
        other.tap()
        let own = any("decision-own")
        XCTAssertTrue(own.waitForExistence(timeout: 4))
        own.typeText("After lunch")
        shot("swipe-typing")
        // Beside the field, with the keyboard up.
        place(mirrored ? 0.8 : 0.2, 60).press(forDuration: 0.02, thenDragTo: place(mirrored ? 0.2 : 0.8, 60), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(1)
        XCTAssertEqual(count, "Decision 4 of 5")
        XCTAssertEqual(app.buttons["ask-send"].firstMatch.label, "Send 1 choice", "the tick is still there")
        shot("swipe-ticked")
        next()
        XCTAssertEqual(any("decision-own").value as? String, "After lunch")
        XCTAssertFalse(any("decision-answered").exists)
        shot("swipe-typed-after")
        // The sheet is still pulled down from its top.
        let bar = any("decision-count").frame
        let top = spot(CGPoint(x: bar.midX + 60, y: bar.minY - 30))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 600)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(any("decision-count").waitForNonExistence(timeout: 5), "pulled down it closes")
    }

    /// The end of a long command is seen before a yes, again after a swipe; up and down in it stays its own.
    func testALongCommandIsReadToItsEnd() {
        open(["-decisionSwipe", "-keyLong"])
        next(); next()
        let yes = app.buttons["secure-allow"].firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 8))
        XCTAssertFalse(yes.isEnabled)
        XCTAssertTrue(any("secure-read-first").exists)
        let box = any("command-text").frame, at = spot(CGPoint(x: box.minX + 60, y: max(box.minY, any("decision-count").frame.maxY) + 200))
        let end = Date().addingTimeInterval(40)
        while Date() < end, !yes.isEnabled {
            at.press(forDuration: 0.02, thenDragTo: at.withOffset(CGVector(dx: 0, dy: -180)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        XCTAssertTrue(yes.isEnabled, "read to its end")
        XCTAssertEqual(count, "Decision 3 of 5", "up and down goes nowhere else")
        next(); before()
        XCTAssertEqual(count, "Decision 3 of 5")
        XCTAssertFalse(app.buttons["secure-allow"].firstMatch.isEnabled, "another look, read again")
    }

    /// An answer that fails while another card is on screen is said on its own card, when that one stands there again; and
    /// a key's answer under way takes no second one.
    func testAFailedAnswerIsSaidOnItsOwnCard() {
        open(["-decisionSwipe", "-answerFails"])
        next()
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        allow.tap()
        next()
        XCTAssertEqual(count, "Decision 3 of 5")
        let yes = app.buttons["secure-allow"].firstMatch
        XCTAssertTrue(yes.waitForExistence(timeout: 5))
        yes.tap()
        next(); before()
        XCTAssertEqual(count, "Decision 3 of 5")
        XCTAssertFalse(app.buttons["secure-allow"].firstMatch.isEnabled, "still being sent")
        XCTAssertTrue(any("secure-problem").waitForExistence(timeout: 25), "said on its card")
        XCTAssertTrue(app.buttons["secure-allow"].firstMatch.isEnabled)
        XCTAssertFalse(app.alerts.firstMatch.exists, "not the other one's, here")
        shot("swipe-failed-key")
        before()
        XCTAssertTrue(app.alerts["Not answered"].waitForExistence(timeout: 4), "said once it stands there again")
        shot("swipe-failed-command")
        app.alerts.buttons["OK"].firstMatch.tap()
        XCTAssertEqual(count, "Decision 2 of 5")
        XCTAssertTrue(allow.isHittable, "it still waits")
        before(); next()
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 2), "said once")
    }

    /// Answered, and Back at once to an older answer: a swipe that springs back leaves the person there.
    func testBackAfterAnAnswerStaysBack() throws {
        open()
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        sleep(1)
        allow.tap()
        sleep(2)
        XCTAssertEqual(count, "Decision 2 of 5")
        let yes = allow.frame, back = app.buttons["decision-back"].firstMatch.frame
        try play([(CGPoint(x: yes.midX, y: yes.midY), 0), (CGPoint(x: yes.midX, y: yes.midY), 0.05)])
        usleep(150_000)
        try play([(CGPoint(x: back.midX, y: back.midY), 0), (CGPoint(x: back.midX, y: back.midY), 0.05)])
        sleep(1)
        XCTAssertEqual(count, "Decision 1 of 5")
        XCTAssertTrue(app.buttons["decision-next"].firstMatch.exists, "and there is a way on")
        swipe(from: 0.6, to: 0.4, hold: 0.3, speed: .slow)
        sleep(2)
        XCTAssertEqual(count, "Decision 1 of 5")
        next()
        XCTAssertTrue(any("decision-answered").waitForExistence(timeout: 3), "the second was answered")
    }

    /// The Mac ends the one under the finger and sends a new one: the card stays, and says so once it stands.
    func testTheOneUnderTheFingerIsNeverSwapped() {
        open(["-decisionElsewhere", "-decisionLate"])
        XCTAssertEqual(count, "Decision 1 of 4")
        swipe(from: 0.8, to: 0.5, hold: 11, speed: .default)
        sleep(1)
        XCTAssertEqual(count, "Decision 1 of 5", "the new one is in the list")
        XCTAssertTrue(any("decision-answered").waitForExistence(timeout: 3))
        XCTAssertTrue(any("decision-answered").label.contains("somewhere else"))
        XCTAssertFalse(app.buttons["secure-allow"].exists)
    }

    /// Held half-way for a picture from outside: a file says when (`TEST_RUNNER_SHOTS_DIR`).
    func testHeldHalfWay() throws {
        guard let dir = env["SHOTS_DIR"] else { throw XCTSkip("for pictures only") }
        let name = env["SHOTS_NAME"] ?? ""
        for (i, steps) in [0, 3].enumerated() {
            open()
            sleep(1)
            for _ in 0..<steps { next() }
            try "\(name)mid-\(i + 1)".write(toFile: dir + "/holding", atomically: true, encoding: .utf8)
            swipe(from: mirrored ? 0.3 : 0.9, to: mirrored ? 0.85 : 0.35, hold: 7, speed: .default)
        }
    }

    // MARK: Taps by the millisecond

    /// One finger at set times: XCTest's own taps wait for the app to come to rest first. One at a time: of two in one
    /// record only the last arrives.
    private func play(_ stroke: [(CGPoint, Double)]) throws {
        typealias MakePath = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Unmanaged<AnyObject>
        typealias Move = @convention(c) (AnyObject, Selector, CGPoint, Double) -> Void
        typealias Lift = @convention(c) (AnyObject, Selector, Double) -> Void
        typealias MakeRecord = @convention(c) (AnyObject, Selector, NSString, Int) -> Unmanaged<AnyObject>
        typealias Add = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        typealias Go = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>) -> Bool
        func imp<T>(_ o: AnyObject, _ s: Selector, _: T.Type) -> T { unsafeBitCast((o as! NSObject).method(for: s), to: T.self) }
        func alloc(_ n: String) throws -> AnyObject {
            let c = try XCTUnwrap(NSClassFromString(n) as? NSObject.Type, n)
            return (c as AnyObject).perform(NSSelectorFromString("alloc")).takeUnretainedValue()
        }
        let sRecord = NSSelectorFromString("initWithName:interfaceOrientation:"), sPath = NSSelectorFromString("initForTouchAtPoint:offset:")
        let sMove = NSSelectorFromString("moveToPoint:atOffset:"), sLift = NSSelectorFromString("liftUpAtOffset:")
        let sAdd = NSSelectorFromString("addPointerEventPath:"), sGo = NSSelectorFromString("synthesizeWithError:")
        let r0 = try alloc("XCSynthesizedEventRecord")
        let record = imp(r0, sRecord, MakeRecord.self)(r0, sRecord, "swipe and tap", 1).takeUnretainedValue()
        let p0 = try alloc("XCPointerEventPath")
        let path = imp(p0, sPath, MakePath.self)(p0, sPath, stroke[0].0, stroke[0].1).takeUnretainedValue()
        for (p, t) in stroke.dropFirst() { imp(path, sMove, Move.self)(path, sMove, p, t) }
        imp(path, sLift, Lift.self)(path, sLift, stroke.last!.1 + 0.01)
        imp(record, sAdd, Add.self)(record, sAdd, path)
        var error: NSError?
        XCTAssertTrue(imp(record, sGo, Go.self)(record, sGo, &error), "\(String(describing: error))")
    }
    private func line(_ a: CGPoint, _ b: CGPoint, from t: Double, for d: Double) -> [(CGPoint, Double)] {
        (0...12).map { i in
            let f = Double(i) / 12
            return (CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f), t + d * f)
        }
    }

    /// The finger that swiped taps again at once, where the next card has its Allow: on its way, and right after.
    func testATapRightAfterASwipeAnswersNothing() throws {
        open()
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        sleep(1)
        next()
        let there = allow.frame
        before()
        XCTAssertEqual(allow.frame, there, "both have it in the same place")
        let button = CGPoint(x: there.midX, y: there.midY), a = place(0.85).screenPoint, b = place(0.25).screenPoint
        for after in [0, 0.1, 0.2, 0.35, 0.5] {
            try play(line(a, b, from: 0, for: 0.35))
            if after > 0 { usleep(UInt32(after * 1_000_000)) }
            try play([(button, 0), (button, 0.05)])
            sleep(2)
            XCTAssertEqual(count, "Decision 2 of 5", "\(after) s after")
            XCTAssertFalse(any("decision-answered").exists, "\(after) s after: nothing answered")
            XCTAssertTrue(allow.isHittable)
            before()
            XCTAssertEqual(count, "Decision 1 of 5")
            XCTAssertFalse(any("decision-answered").exists)
        }
        // The swipe itself starts and ends on the button, and springs back.
        let from = CGPoint(x: there.maxX - 12, y: there.midY), to = CGPoint(x: there.minX + 12, y: there.midY)
        try play(line(from, to, from: 0, for: 0.5) + [(to, 0.9)])
        sleep(2)
        XCTAssertFalse(any("decision-answered").exists, "a drag over Allow is no tap")
        XCTAssertTrue(allow.isHittable)
        // The same fingers do answer once the card has stood for a while.
        let here = count
        try play([(button, 0), (button, 0.08)])
        sleep(2)
        XCTAssertNotEqual(count, here, "a calm tap answers")
    }
}
