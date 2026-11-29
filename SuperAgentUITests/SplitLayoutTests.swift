import XCTest

/// What a finger does to the two-column layout.
///
/// These exist because the bugs they cover cannot be reasoned about: tapping a
/// project pushed a second copy of the conversation on top of the first, gave
/// it a Back button that led to an empty pane, and left the sidebar unable to
/// say which conversation you were in. Every one of those is a question about
/// what happens when the app is touched, and nothing outside the process can
/// touch it reliably — a simulator's HID injection is not dependable from a
/// shell. XCUITest is in the process, so it is.
///
/// The app is launched against its own harness (`-sidebarHarness`), so the
/// contents are fixed and no Mac is involved.
final class SplitLayoutTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        // Every group open: the collapse state whoever ran the app last left
        // behind must not steer a test. (UserDefaults survive between runs.)
        app.launchArguments = ["-sidebarHarness", "-sidebar.collapsedGroups", ""]
        app.launch()
    }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// A project's row, scrolled into view: on a phone the first page opens with
    /// Conductor and Pinned, so the projects can start below the fold.
    private func project(_ name: String) -> XCUIElement {
        app.reveal(app.buttons.containing(.staticText, identifier: name).firstMatch)
    }

    func testTappingAProjectOpensItsConversation() {
        let row = project("landing-page")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the sidebar should list the harness projects")
        row.tap()
        XCTAssertTrue(
            app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5),
            "tapping a project should show its conversation"
        )
    }

    /// The sidebar stays put on an iPad. That is the whole difference between a
    /// second column and a pushed screen, and it is what the first version got
    /// wrong.
    func testTheSidebarStaysWhileAConversationIsOpen() throws {
        try XCTSkipUnless(isPad, "one column has no sidebar to keep")
        project("landing-page").tap()
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5))
        XCTAssertTrue(project("mobile-app").exists, "the other projects should still be reachable")
    }

    /// Tapping the same project twice used to stack a second copy of the
    /// conversation, which is how a Back button appeared in a layout that has
    /// nothing to go back to.
    func testTappingTwiceDoesNotStackAndLeavesNoBackButton() throws {
        try XCTSkipUnless(isPad, "one column is a stack; Back belongs there")
        let row = project("landing-page")
        row.tap()
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5))
        row.tap()
        row.tap()
        XCTAssertFalse(
            app.navigationBars.buttons["Back"].exists,
            "a conversation in the second column is the root; there is nothing behind it"
        )
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].exists, "and it is still the one on screen")
    }

    /// Opening a second conversation replaces the first rather than piling on.
    func testASecondConversationReplacesTheFirst() throws {
        try XCTSkipUnless(isPad, "one column pushes, and that is correct there")
        project("landing-page").tap()
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5))
        project("mobile-app").tap()
        XCTAssertTrue(
            app.staticTexts["Fix the flaky auth test"].waitForExistence(timeout: 5),
            "the second column should now be the other conversation"
        )
        XCTAssertFalse(app.navigationBars.buttons["Back"].exists)
    }

    /// Reported on iPadOS as a crash: open a conversation, Todo, Back. The
    /// cause never reproduced here — but the shape that crashed is gone on an
    /// iPad: Todo opens BESIDE the conversation like the Mac's panel, so there
    /// is no push and nothing to come back from. The conversation must stay on
    /// screen the whole time, and the × must put things back exactly.
    func testTodoOpensBesideTheConversationOnIPad() throws {
        try XCTSkipUnless(isPad, "a phone pushes Todo; beside-the-chat needs the room")
        project("landing-page").tap()
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5))
        app.moreMenuItem("Todo").tap()
        XCTAssertTrue(app.buttons["Close Todo"].waitForExistence(timeout: 5), "the board panel opens")
        XCTAssertTrue(
            app.staticTexts["Tighten the hero copy"].exists,
            "the conversation stays on screen next to the board — that is the point"
        )
        XCTAssertFalse(app.navigationBars.buttons["Back"].exists, "nothing was pushed")
        app.buttons["Close Todo"].tap()
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// The phone keeps the push — there is no room for two columns, and a
    /// pushed screen with a Back is the right shape there.
    func testTodoStillPushesOnAPhone() throws {
        try XCTSkipIf(isPad, "covered by the side-panel test above")
        project("landing-page").tap()
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5))
        app.moreMenuItem("Todo").tap()
        let back = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// Activity is the other way of reading the same Mac: one flat list.
    func testActivityModeListsEveryConversation() throws {
        // The phone has no Activity switch: its Today tab carries that feed (TabBarTests).
        try XCTSkipUnless(isPad, "the phone's Today tab is the flat list")
        app.buttons["Activity"].firstMatch.tap()
        XCTAssertTrue(
            app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5),
            "Activity should list conversations from every project"
        )
        XCTAssertTrue(app.staticTexts["Fix the flaky auth test"].exists)
        XCTAssertTrue(app.staticTexts["Rename the screenshots on my desktop"].exists)
    }

    /// The bug that started this: opening a project must never wait on the Mac,
    /// and must never leave the sidebar unable to answer the next tap.
    func testTheSidebarKeepsAnsweringAfterOpeningAProject() {
        project("landing-page").tap()
        XCTAssertTrue(app.staticTexts["Tighten the hero copy"].waitForExistence(timeout: 5))
        // One column pushed the conversation over the sidebar, so come back to
        // it first. Two columns never left it.
        if !isPad {
            let back = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(back.waitForExistence(timeout: 3), "a pushed conversation has a way back")
            back.tap()
        }
        let other = project("api")
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        other.tap()
        XCTAssertTrue(
            app.staticTexts["Why is the staging deploy slow?"].waitForExistence(timeout: 5),
            "a second tap should be answered, not swallowed by a lock"
        )
    }
}
