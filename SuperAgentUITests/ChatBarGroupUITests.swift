import XCTest

/// The chat's bar while the agent writes its to-do list (2026-12-22, a folded iPhone Duo: an empty sheet of glass over
/// half the chat, "What is going on"). Pin, Tasks and ⋯ share one glass; a Duo's side column keeps only some of them, so
/// the glass had to reach Tasks elsewhere on the screen. There Tasks lives in ⋯, and the bar never changes under an open menu.
/// `SHOTS_DIR` keeps the screenshots.
@MainActor
final class ChatBarGroupUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ extra: [String], dark: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-noKeyboard"] + extra
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let s = app.screenshot()
        let a = XCTAttachment(screenshot: s)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    /// A phone that is nearly square (folded) or as wide as a tablet (unfolded).
    private func isDuo(_ app: XCUIApplication) -> Bool {
        let f = app.windows.firstMatch.frame
        return UIDevice.current.userInterfaceIdiom == .phone && max(f.width, f.height) / min(f.width, f.height) < 1.7
    }

    func testTasksIsInMoreOnADuoAndInTheBarElsewhere() {
        for dark in [false, true] {
            let app = launch(["-planAt", "1"], dark: dark)
            let more = app.buttons["chat-more"].firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 15))
            let inBar = app.buttons["Tasks"].firstMatch
            if isDuo(app) {
                XCTAssertFalse(inBar.waitForExistence(timeout: 4), "Tasks never shares the bar's glass on a Duo")
                shot(app, "bar-\(dark ? "dark" : "light")")
                more.tap()
                let item = app.buttons["Tasks (1 open)"].firstMatch
                XCTAssertTrue(item.waitForExistence(timeout: 5), "Tasks is in ⋯")
                shot(app, "menu-\(dark ? "dark" : "light")")
                item.tap()
            } else {
                XCTAssertTrue(inBar.waitForExistence(timeout: 8), "Tasks is in the bar")
                shot(app, "bar-\(dark ? "dark" : "light")")
                inBar.tap()
            }
            XCTAssertTrue(app.staticTexts["Check the review states"].firstMatch.waitForExistence(timeout: 5), "the list opens")
            app.terminate()
        }
    }

    func testAnOpenMenuStaysWhenTheListArrivesOnADuo() throws {
        let app = launch(["-planAt", "9"])
        let more = app.buttons["chat-more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        try XCTSkipUnless(isDuo(app), "the side column of a Duo")
        more.tap()
        let newChat = app.buttons["New chat"].firstMatch
        XCTAssertTrue(newChat.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Tasks (1 open)"].exists, "opened before the list was there")
        XCTAssertTrue(app.buttons["Tasks (1 open)"].firstMatch.waitForExistence(timeout: 12), "the open menu gets the list")
        XCTAssertTrue(newChat.exists, "the to-do list arriving threw the open menu away")
        shot(app, "menu-stayed")
    }

    /// The way out of a broken bar: Back, then the chat again. The unsent text must still be there.
    func testUnsentTextSurvivesBackAndReopen() throws {
        let app = launch([])
        let box = app.composerField
        XCTAssertTrue(box.waitForExistence(timeout: 15))
        box.tap()
        box.typeText("What is in the aub")
        // The box may hold an earlier run's text (no `-draft:c1` argument here: it would win over the saved draft).
        let typed = box.value as? String ?? ""
        XCTAssertTrue(typed.contains("What is in the aub"), typed)
        let back = app.buttons["BackButton"].firstMatch
        try XCTSkipUnless(back.exists, "a pushed chat")
        back.tap()
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Tighten the hero copy'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 8))
        XCTAssertEqual(app.composerField.value as? String, typed)
        shot(app, "draft-kept")
    }
}
