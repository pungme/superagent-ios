import XCTest

/// Loading older messages must not move what the reader is looking at.
///
/// The check is on the REAL screen: the accessibility frame of the same row (found by its
/// words, "Round N. …" is unique per row) before and after, never a model value. The earlier
/// version of this test passed while the build jumped 2392 pt, because the keeper's timing
/// depended on how fast the layout ran; so the row is looked up again by its own id/label after
/// the load and must sit at the same y (±4 pt) when nothing but the load moved it.
final class PrependKeepsPlaceTests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-longTranscript", "-noKeyboard"]
        app.launch()
        return app
    }

    /// The topmost reply fully on screen, below the "Show earlier" button (so below the title bar
    /// whatever the device's shape).
    private func anchor(_ app: XCUIApplication) -> (label: String, y: CGFloat)? {
        let screen = app.windows.firstMatch.frame
        let button = app.buttons["show-earlier"]
        let top = button.exists ? button.frame.maxY : 120
        var best: (String, CGFloat)?
        for t in app.staticTexts.allElementsBoundByIndex {
            let f = t.frame, label = t.label
            guard label.hasPrefix("Round "), f.minY > top, f.maxY < screen.height * 0.85, f.height > 8 else { continue }
            if best == nil || f.minY < best!.1 { best = (label, f.minY) }
        }
        if best == nil {
            let a = XCTAttachment(string: app.debugDescription); a.name = "no-anchor-tree"; a.lifetime = .keepAlways; add(a)
            shot(app, "no-anchor")
        }
        return best.map { ($0.0, $0.1) }
    }

    /// Every row carrying these words (a label can repeat) — the one nearest where it was is the one meant.
    private func yOf(_ label: String, near y: CGFloat, _ app: XCUIApplication) -> CGFloat? {
        let all = app.staticTexts.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
        return all.map { $0.frame.minY }.min { abs($0 - y) < abs($1 - y) }
    }

    private func hiddenCount(_ app: XCUIApplication) -> Int {
        let label = app.buttons["show-earlier"].label   // "Show 152 earlier messages"
        return Int(label.split(separator: " ").first(where: { Int($0) != nil }) ?? "") ?? -1
    }

    private func scrollToEarlierButton(_ app: XCUIApplication) -> XCUIElement {
        let button = app.buttons["show-earlier"]
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        for _ in 0..<40 where !(button.exists && button.isHittable) { list.swipeDown(velocity: .fast) }
        XCTAssertTrue(button.exists, "a long conversation has earlier messages to show")
        // Let the scroll's deceleration, and any auto-load it caused, finish.
        Thread.sleep(forTimeInterval: 3)
        return button
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    /// "Show N earlier messages" tapped: no finger moves the page, so the row stays on the same pixel.
    func testShowEarlierButtonKeepsTheSameRowOnTheSamePixel() throws {
        let app = launch()
        let button = scrollToEarlierButton(app)
        let hiddenBefore = hiddenCount(app)
        let before = try XCTUnwrap(anchor(app))
        shot(app, "tap-before")
        button.tap()
        Thread.sleep(forTimeInterval: 4)
        shot(app, "tap-after")
        XCTAssertLessThan(hiddenCount(app), hiddenBefore, "the tap loaded older messages")
        let after = try XCTUnwrap(yOf(before.label, near: before.y, app), "the row you were reading is still on screen")
        XCTAssertEqual(after, before.y, accuracy: 4, "'\(before.label.prefix(14))' moved \(after - before.y) pt")
    }

    /// Scrolling to the top loads the next page by itself. The only thing allowed to move the row
    /// is the finger's own drag (40 pt down, minus the touch slop), never the rows added above it.
    func testAutoLoadAtTheTopKeepsTheSameRowUnderYourEye() throws {
        let app = launch()
        _ = scrollToEarlierButton(app)
        let hiddenBefore = hiddenCount(app)
        let before = try XCTUnwrap(anchor(app))
        shot(app, "drag-before")
        let list = app.scrollViews.firstMatch
        let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35 + 0.04))
        from.press(forDuration: 0.1, thenDragTo: to)
        Thread.sleep(forTimeInterval: 4)
        shot(app, "drag-after")
        XCTAssertLessThan(hiddenCount(app), hiddenBefore, "the drag at the top loaded older messages")
        let after = try XCTUnwrap(yOf(before.label, near: before.y, app), "the row you were reading is still on screen")
        let moved = after - before.y
        XCTAssertGreaterThanOrEqual(moved, -4, "it did not move up (\(moved) pt)")
        XCTAssertLessThanOrEqual(moved, list.frame.height * 0.04 + 4, "the row jumped \(moved) pt")
    }
}
