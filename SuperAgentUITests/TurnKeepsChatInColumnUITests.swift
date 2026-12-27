import XCTest

/// The conversation is as wide as its column after the width changed under it (2026-12-27, the person, on an unfolded
/// iPhone Duo: "when turned the layout is not adjusted"): their own messages ran under the Conductor's agents.
/// `-widthTwiceInAFrame` gives the pane its three widths of an unfolding inside one update, where SwiftUI drops
/// geometry callbacks. iPhone Duo (unfolded) and iPad; an iPad is turned as well.
@MainActor
final class TurnKeepsChatInColumnUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMany", "-conductorAsked", "-tab", "projects",
                               "-sidebar.mode", "projects", "-draft:cm", "", "-restore.chatId", "", "-openChat", "cm"] + extra
        app.launch()
        return app
    }

    /// Where the person's last message ends.
    private func edge(_ app: XCUIApplication) -> CGFloat {
        let mine = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Still running?'")).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 15), "your own message is there")
        sleep(2)
        return mine.frame.maxX
    }

    func testWidthsInsideOneUpdate() throws {
        var app = launch()
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two panes only: an unfolded iPhone Duo or an iPad")
        let right = edge(app)
        app.terminate()
        app = launch(["-widthTwiceInAFrame"])
        sleep(7)
        XCTAssertEqual(edge(app), right, accuracy: 1, "your message ends where its column does")
    }

    func testTurningAnIPad() throws {
        try XCTSkipUnless(isPad, "the simulator's Duo keeps one orientation")
        XCUIDevice.shared.orientation = .landscapeLeft
        var app = launch()
        let landscape = edge(app)
        XCUIDevice.shared.orientation = .portrait
        let turned = edge(app)
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertEqual(edge(app), landscape, accuracy: 1, "turned back")
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app = launch()
        XCTAssertEqual(turned, edge(app), accuracy: 1, "turned to portrait is as wide as opened in portrait")
    }
}
