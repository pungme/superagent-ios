import XCTest

/// A conversation pins from inside it, not only by holding its row.
final class PinFromChatTests: XCTestCase {
    func testThePinButtonPinsAndUnpins() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects"]
        app.launch()

        let pin = app.buttons["pin-chat"]
        XCTAssertTrue(pin.waitForExistence(timeout: 10), "the conversation offers Pin")
        let before = pin.label
        pin.tap()
        var flipped = false
        for _ in 0..<20 where !flipped {
            flipped = pin.label != before
            if !flipped { usleep(250_000) }
        }
        XCTAssertTrue(flipped, "tapping it flips Pin and Unpin: \(before) → \(pin.label)")
        pin.tap()
        var back = false
        for _ in 0..<20 where !back {
            back = pin.label == before
            if !back { usleep(250_000) }
        }
        XCTAssertTrue(back, "and back again")
    }

    /// A project's own row is its conversation: holding it offers Pin.
    func testAProjectRowPins() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-tab", "projects", "-sidebar.mode", "projects",
                               "-sidebar.collapsedGroups", ""]
        app.launch()
        // The project's row, by its branch chip: a pinned chat of that project says "api" too (its second line), so the
        // bare text found two rows on an iPad and, on a phone, the pinned chat instead of the project.
        let row = app.cells.containing(.staticText, identifier: "api")
            .containing(NSPredicate(format: "label BEGINSWITH '⎇'")).firstMatch
        XCTAssertTrue(app.reveal(row).exists, "the api project is listed")
        // Clear of the sidebar's sticky foot, which covers the list's last rows until it is scrolled (an iPad on its
        // side: the press landed on the foot and opened Usage).
        let foot = app.buttons["usage-footer"].firstMatch
        for _ in 0..<4 where foot.exists && row.frame.maxY > foot.frame.minY - 60 {
            let from = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0)).withOffset(CGVector(dx: 0, dy: -200))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -250)))
        }
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 1.2)
        let conductor = app.buttons.matching(NSPredicate(format: "label == 'Start Conductor' OR label BEGINSWITH 'Remove Conductor'")).firstMatch
        XCTAssertTrue(conductor.waitForExistence(timeout: 5), "it is the project's own menu, not a chat's")
        let pin = app.buttons.matching(NSPredicate(format: "label == 'Pin' OR label == 'Unpin'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 5), "holding the project offers Pin")
    }
}
