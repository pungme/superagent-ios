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

    /// Reading back in a long conversation: the row under your eye is still there after turning, and at the same
    /// height once turned back. What you typed stays, too.
    func testTurningKeepsYourPlaceAndYourDraft() throws {
        try XCTSkipUnless(isPad, "the simulator's Duo keeps one orientation")
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-longTranscript", "-tab", "projects", "-sidebar.mode", "projects",
                               "-draft:c1", "keep this draft", "-restore.chatId", "", "-openChat", "c1"]
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        sleep(2)
        let chat = app.windows.firstMatch
        for _ in 0..<3 { chat.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.3)).press(forDuration: 0.05, thenDragTo: chat.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.7))) }
        sleep(2)
        let rows = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Round ' AND label CONTAINS 'check the layout'"))
        let seen = try XCTUnwrap(rows.allElementsBoundByIndex.first { $0.frame.minY > 160 && $0.frame.maxY < 700 }, "one of your messages is on screen")
        let label = seen.label, before = seen.frame
        let row = app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
        XCUIDevice.shared.orientation = .portrait
        sleep(3)
        print("PLACE before \(before) turned \(row.frame) window \(app.windows.firstMatch.frame)")
        XCTAssertTrue(app.windows.firstMatch.frame.intersects(row.frame), "still on screen after turning")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        print("PLACE back \(row.frame)")
        XCTAssertEqual(row.frame.maxX, before.maxX, accuracy: 1, "as wide as its column again")
        XCTAssertEqual(row.frame.minY, before.minY, accuracy: 40, "the same place")
        XCTAssertEqual(app.composerField.value as? String, "keep this draft")
    }
}
