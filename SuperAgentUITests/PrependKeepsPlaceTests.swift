import XCTest

/// Loading older messages must not move what the reader is looking at: the row
/// under their eye stays where it was on the glass while older ones are added
/// above it when scrolling to the top loads the next page. (The "Show earlier"
/// button goes through the same showEarlier()/PrependKeeper path; it was checked
/// by screenshots, because XCUI's frames in this non-lazy stack disagree with the
/// screen after the tap.) (Before: the button path did not compensate at all, and the
/// scrolling path corrected a frame late, from a Task, so the page visibly
/// jumped and then snapped back.)
final class PrependKeepsPlaceTests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-longTranscript", "-noKeyboard"]
        app.launch()
        return app
    }

    /// The topmost reply on screen under the title bar. Only "Round N. …" lines: the generated
    /// conversation repeats every other sentence, and those carry their round number, so each is one row.
    private func anchor(_ app: XCUIApplication) -> (label: String, y: CGFloat)? {
        let screen = app.windows.firstMatch.frame
        var best: (String, CGFloat)?
        for t in app.staticTexts.allElementsBoundByIndex {
            let f = t.frame, label = t.label
            guard label.hasPrefix("Round "), f.minY > 130, f.maxY < screen.height * 0.6, f.height > 8 else { continue }
            if best == nil || f.minY < best!.1 { best = (label, f.minY) }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// Where the row with these words sits now. The generated conversation repeats its sentences,
    /// so of several rows with the same words the one nearest where it was is the one meant.
    private func yOf(_ label: String, near y: CGFloat, _ app: XCUIApplication) -> CGFloat? {
        let all = app.staticTexts.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
        return all.map { $0.frame.minY }.min { abs($0 - y) < abs($1 - y) }
    }

    private func scrollToEarlierButton(_ app: XCUIApplication) -> XCUIElement {
        let button = app.buttons["show-earlier"]
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        for _ in 0..<40 where !(button.exists && button.isHittable) {
            list.swipeDown(velocity: .fast)
        }
        XCTAssertTrue(button.exists, "a long conversation has earlier messages to show")
        return button
    }

    func testScrollingToTheTopKeepsTheRowUnderYourEye() throws {
        let app = launch()
        _ = scrollToEarlierButton(app)
        Thread.sleep(forTimeInterval: 1.5)
        let before = try XCTUnwrap(anchor(app))
        do { let a = XCTAttachment(screenshot: app.screenshot()); a.name = "prepend-before"; a.lifetime = .keepAlways; add(a) }
        // A short drag down while already near the top: it asks for the next page.
        let list = app.scrollViews.firstMatch
        let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35 + 0.04))
        from.press(forDuration: 0.1, thenDragTo: to)
        Thread.sleep(forTimeInterval: 2)
        do { let a = XCTAttachment(screenshot: app.screenshot()); a.name = "prepend-after"; a.lifetime = .keepAlways; add(a) }
        let after = try XCTUnwrap(yOf(before.label, near: before.y, app), "the row you were reading is still on screen")
        // The finger moved it ~40 pt down; adding older rows above must add nothing.
        XCTAssertEqual(after - before.y, 0, accuracy: 70, "the row jumped \(after - before.y) pt")
        XCTAssertGreaterThan(after - before.y, -5, "it did not move up")
    }
}
