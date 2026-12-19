import XCTest

/// Tapping a Conductor again and again (2026-12-18, the person: "if u press conductor again and again it broken. Like
/// show empty page"): fast repeat taps on the sidebar row, on Today's Conductor chip and on the Conductor's own title
/// must keep the Conductor on screen with its content, and one Back must leave it (nothing stacked twice).
/// iPhone, iPad and the iPhone Duo (folded it is a phone; unfolded, two columns), light and dark. `SHOTS_DIR` keeps
/// the screenshots.
@MainActor
final class ConductorRepeatTapUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// Two columns: an iPad, or an unfolded iPhone Duo (a phone by idiom, about 950 pt wide).
    private var isWide = false
    private var device: String { isPad ? "ipad" : isWide ? "duo-open" : "iphone" }

    private func launch(tab: String = "projects", dark: Bool, extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        if isPad { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMany", "-tab", tab, "-sidebar.mode", "projects",
                               "-sidebar.conductorOpen", "YES", "-draft:cm", "", "-restore.chatId", ""] + extra
        app.launch()
        isWide = isPad || app.windows.firstMatch.frame.width >= 700
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let file = "repeat-\(device)-\(name).png"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
    }

    /// The Conductor's own view, with content: Main's chat (message box and messages) and its agents.
    private func assertConductor(_ app: XCUIApplication, _ why: String) {
        if !app.composerField.waitForExistence(timeout: 15) { shot(app, "missing") }
        XCTAssertTrue(app.composerField.exists, "\(why): Main's chat is open")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Two separate pieces of work"))
            .firstMatch.waitForExistence(timeout: 10), "\(why): Main's messages show (not an empty page)")
        if isWide {
            XCTAssertTrue(any(app, "conductor-agents").waitForExistence(timeout: 10), "\(why): the agents list is beside Main")
        } else {
            XCTAssertTrue(any(app, "conductor-summary").waitForExistence(timeout: 10), "\(why): Main's bar names its agents")
        }
    }

    /// The window's sidebar button (top left), by name when the system gives it one.
    private func showSidebar(_ app: XCUIApplication) {
        let b = app.buttons.matching(NSPredicate(format: "identifier == 'ToggleSidebar' OR label CONTAINS[c] 'sidebar'")).firstMatch
        if b.exists, b.isHittable { b.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.04)).tap() }
        _ = any(app, "conductor-row").waitForExistence(timeout: 3)
    }

    private func back(_ app: XCUIApplication) {
        let b = app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 5), "a Back button")
        b.tap()
    }

    /// Back once, on a phone: the screen under the Conductor, never a second copy of it.
    private func assertOneBackLeaves(_ app: XCUIApplication, _ why: String) {
        guard !isWide else { return }
        back(app)
        XCTAssertTrue(any(app, "conductor-row").waitForExistence(timeout: 5) || any(app, "today-conductor").exists,
                      "\(why): one Back leaves the Conductor (it was not stacked twice)")
        XCTAssertFalse(app.composerField.exists, "\(why): no second Conductor under it")
    }

    func testRepeatTapsOnTheSidebarRow() {
        for dark in [false, true] {
            let app = launch(dark: dark)
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            // Fast, as a person does when the first tap seems slow: a double and a triple tap.
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.2)).doubleTap()
            assertConductor(app, "a double tap on the row")
            if isPad {
                // (The unfolded Duo's inner screen takes no test taps: testRepeatPicksOnAWideScreen covers it.)
                // Again and again on the one already open: the sidebar back, then fast taps on the same row.
                for round in 1...3 {
                    showSidebar(app)
                    let again = any(app, "conductor-row")
                    XCTAssertTrue(again.waitForExistence(timeout: 5), "round \(round): the sidebar is back")
                    again.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.2)).doubleTap()
                    assertConductor(app, "round \(round): repeat taps on the open Conductor's row")
                    // Portrait: the sidebar steps aside for the Conductor, never left over a squeezed, empty chat.
                    expectation(for: NSPredicate(format: "exists == false OR hittable == false"), evaluatedWith: again)
                    waitForExpectations(timeout: 5)
                    XCTAssertTrue(any(app, "conductor-agents").isHittable, "round \(round): the agents list is beside the chat")
                }
            }
            shot(app, "row-\(dark ? "dark" : "light")")
            assertOneBackLeaves(app, "the row")
            app.terminate()
        }
    }

    func testRepeatTapsOnTheConductorTitle() throws {
        for dark in [false, true] {
            let app = launch(dark: dark)
            if isWide { app.terminate(); throw XCTSkip("the phone's bar title opens the agents list") }
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            row.tapConductorRow()
            assertConductor(app, "the row")
            let title = any(app, "conductor-summary")
            title.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            XCTAssertTrue(any(app, "conductor-agents").waitForExistence(timeout: 10), "the agents list opens")
            shot(app, "title-\(dark ? "dark" : "light")")
            // One Back: Main's chat again, not a second agents list.
            back(app)
            assertConductor(app, "Back from the agents list opened by repeat taps")
            app.terminate()
        }
    }

    func testRepeatTapsOnTodaysChip() {
        for dark in [false, true] {
            let app = launch(tab: "activity", dark: dark)
            let chip = any(app, "today-conductor")
            XCTAssertTrue(chip.waitForExistence(timeout: 15))
            chip.tap(withNumberOfTaps: 3, numberOfTouches: 1)
            assertConductor(app, "repeat taps on Today's chip")
            shot(app, "today-\(dark ? "dark" : "light")")
            assertOneBackLeaves(app, "Today's chip")
            app.terminate()
        }
    }

    /// Two columns, picked again and again with the sidebar coming back between picks, as fast taps do: the
    /// Conductor's chat keeps its messages on screen the whole time. On an unfolded iPhone Duo (about 950 pt) the
    /// sidebar left the chat under the two-pane width, so each pick switched the Conductor narrow and wide again,
    /// built its chat anew, and the new one stayed blank until it landed: an empty page for as long as the taps
    /// went on (2026-12-19). The simulator's taps do not reach the Duo's inner screen, so the harness picks
    /// (`-repeatConductorPicks`, the sidebar row's own action) and this watches.
    func testRepeatPicksOnAWideScreenKeepTheChat() throws {
        for dark in [false, true] {
            let app = launch(dark: dark, extra: ["-repeatConductorPicks", "8", "-repeatConductorGapMs", "250",
                                                 "-repeatConductorShowSidebar"])
            if !isWide { app.terminate(); throw XCTSkip("two columns only (an iPad, an unfolded iPhone Duo)") }
            let messages = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Two separate pieces of work")).firstMatch
            // The first pick opens it (landing takes a moment); from then on it never goes blank.
            XCTAssertTrue(messages.waitForExistence(timeout: 15), "the first pick opens the Conductor with its messages")
            var blank = 0
            let until = Date().addingTimeInterval(5)
            while Date() < until {
                if !messages.exists || !app.composerField.exists { blank += 1 }
                Thread.sleep(forTimeInterval: 0.1)
            }
            XCTAssertEqual(blank, 0, "the Conductor's chat never goes blank while it is picked again and again")
            assertConductor(app, "after the picks")
            shot(app, "picks-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }
}
