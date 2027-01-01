import XCTest

/// The bottom bar, on a phone: Projects, Today, Chat, Search, Settings.
/// Each tab is its own stack; these check every tab lands on its screen.
final class TabBarTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-sidebar.collapsedGroups", ""]
        app.launch()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// Tap a tab and make sure the selection actually landed there. The glass
    /// bar animates between selections, and a tap aimed while it is still
    /// moving can land a slot over — that is a stale frame, not a real miss.
    private func select(_ name: String) {
        let button = app.tabBars.buttons[name]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the bar should have a \(name) tab")
        for _ in 0..<4 where !button.isSelected {
            button.tap()
            usleep(400_000)
        }
        XCTAssertTrue(button.isSelected, "\(name) should be the selected tab")
    }

    func testEveryTabLandsOnItsScreen() throws {
        try XCTSkipIf(isPad, "the iPad keeps the Mac's split layout; there is no bar")

        // Projects is the default: the sidebar's rows are already here.
        XCTAssertTrue(app.reveal(app.staticTexts["landing-page"]).exists, "the projects are listed, below Conductor and Pinned")

        // Today: the Mac's day (calendar, to-dos) and, under Recent, the feed
        // of every conversation that Activity used to be.
        select("Today")
        XCTAssertTrue(app.staticTexts["Dashboard review"].waitForExistence(timeout: 5), "today's events")
        XCTAssertTrue(app.staticTexts["Fix the header below 400px"].exists, "every project's open to-dos")
        let hand = app.buttons["hand-k1"]
        XCTAssertTrue(hand.exists, "a to-do can be handed to an agent")
        hand.tap()
        XCTAssertTrue(app.buttons["Working"].waitForExistence(timeout: 5), "and then says an agent is on it")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "today-tab"
        shot.lifetime = .keepAlways
        add(shot)
        let feed = app.staticTexts["Fix the flaky auth test"]
        for _ in 0..<5 where !feed.exists { app.swipeUp() }
        XCTAssertTrue(feed.exists, "Recent is the flat feed of every conversation")

        // Chat is the Computer's conversation list; a session is chosen from
        // here rather than the tab unexpectedly opening the newest one.
        select("Chat")
        XCTAssertTrue(app.staticTexts["Chats"].firstMatch.waitForExistence(timeout: 5))
        let chatRow = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Rename the screenshots")
        ).firstMatch
        XCTAssertTrue(chatRow.waitForExistence(timeout: 5),
                      "Chat should show the Computer conversation list")

        chatRow.tap()
        XCTAssertFalse(app.tabBars.firstMatch.waitForExistence(timeout: 1),
                       "a session should use the whole phone without the bottom bar")
        // Keep the native edge gesture: the hidden tab bar must not turn a
        // session into a dead end that only its button can leave.
        app.swipeRight()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 5),
                      "swiping back to the chat list should restore the bottom bar")

        select("Settings")
        XCTAssertTrue(app.staticTexts["Paired Macs"].waitForExistence(timeout: 5))

        // And back: the Projects stack is where it was left.
        select("Projects")
        XCTAssertTrue(app.staticTexts["landing-page"].waitForExistence(timeout: 5))

        // Search is ⌘K's search over the tab you are in, not a tab of its own.
        // Its circle floats outside the tab bar, so it is a plain button here.
        let search = app.buttons["Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), "the trailing search circle should exist")
        for _ in 0..<2 {
            search.tap()
            XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 5), "it opens ⌘K's search")
            XCTAssertTrue(app.buttons["palette-row"].firstMatch.waitForExistence(timeout: 5), "with rows before a word is typed")
            app.buttons["palette-close"].tap()
            XCTAssertTrue(app.textFields["palette-field"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.tabBars.buttons["Projects"].isSelected, "and leaves the tab as it was")
        }
    }

    /// Someone with no Mac (App Review, a first look) gets the real app with a made-up Mac:
    /// Try the demo from the first screen, and a way back out of it.
    func testTheDemoOpensTheAppWithoutAMacAndCanBeLeft() throws {
        try XCTSkipIf(isPad, "covered on the phone; the iPad shows the same screens in its split layout")
        let fresh = XCUIApplication()
        fresh.launch()  // no harness: the first screen of an app with nothing paired
        let demo = fresh.buttons["try-demo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 10), "the first screen offers the demo")
        XCTAssertTrue(fresh.buttons["Pair a Mac"].exists, "next to pairing a real Mac")
        demo.tap()
        let today = fresh.tabBars.buttons["Today"]
        XCTAssertTrue(today.waitForExistence(timeout: 10), "the app opens with its tabs")
        today.tap()
        XCTAssertTrue(fresh.staticTexts["Dashboard review"].waitForExistence(timeout: 5), "with sample calendar and to-dos")
        fresh.tabBars.buttons["Settings"].tap()
        let leave = fresh.buttons["leave-demo"]
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "Settings offers a way out")
        leave.tap()
        XCTAssertTrue(fresh.buttons["try-demo"].waitForExistence(timeout: 5), "and it is the first screen again")
    }
}
