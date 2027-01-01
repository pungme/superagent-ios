import XCTest

/// The search list under a finger, typed on the on-screen keyboard's own keys: XCTest's `typeText` is a hardware
/// keyboard to iOS, puts the on-screen one away while the field keeps the cursor, and it comes back a moment later.
@MainActor
final class PaletteTouchScrollUITests: XCTestCase {
    private var app: XCUIApplication!
    private var list: XCUIElement { app.scrollViews.containing(.button, identifier: "palette-row").firstMatch }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    /// The first heading is above the list's top edge, or not built any more.
    private var scrolled: Bool {
        let first = list.staticTexts.matching(NSPredicate(format: "label ==[c] 'Conductors'")).firstMatch
        return !first.exists || first.frame.minY < list.frame.minY
    }
    private func typeAndSwipe() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-paletteScope", "-palette", "-AppleInterfaceStyle", "Light",
                               "-restore.chatId", "", "-restore.tab", "projects"]
        app.launch()
        XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 10))
        try XCTSkipUnless(app.keyboards.firstMatch.waitForExistence(timeout: 5), "This simulator shows no on-screen keyboard")
        for key in ["p", "r", "o", "j"] { app.keys[key].tap() }
        XCTAssertEqual(app.textFields["palette-field"].value as? String, "proj")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "typed on the on-screen keyboard")
        XCTAssertFalse(scrolled, "results start at the top")
        // Within what shows of the list: it goes on behind the keyboard, and its own swipeUp() starts on the keys.
        let window = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        // On an iPad it is a card that ends well above the keyboard.
        let top = list.frame.minY, low = min(app.keyboards.firstMatch.frame.minY - 90, list.frame.maxY - 20)
        window.withOffset(CGVector(dx: list.frame.midX, dy: low))
            .press(forDuration: 0.05, thenDragTo: window.withOffset(CGVector(dx: list.frame.midX, dy: top + 20)))
    }

    func testAFingerScrollStaysAndTheKeyboardStaysAway() async throws {
        try typeAndSwipe()
        for moment in 1...6 {
            try await Task.sleep(for: .milliseconds(500))
            XCTAssertTrue(scrolled, "the list stays where the finger left it (\(moment))")
            XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard stays away (\(moment))")
        }
        shot("after-the-swipe")
    }

    func testTappingTheFieldAgainKeepsThePlace() async throws {
        try typeAndSwipe()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(scrolled, "the swipe scrolled the list")
        app.textFields["palette-field"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1.5))
        shot("keyboard-back")
        XCTAssertTrue(scrolled, "the keyboard coming back does not move the list")
    }
}
