import XCTest

/// The Conductor's chat on the iPhone (2026-11-30): replies gone after leaving and coming back,
/// and a sent message showing above the reply that was still being written. The chat comes from
/// the harness's stand-in Mac (`-conductorMac`), over the wire's decoder, with the id-less lines
/// and the hole that froze it. `CONDUCTOR_EVENTS` (passed through `TEST_RUNNER_CONDUCTOR_EVENTS`)
/// runs it on the user's real Conductor log instead; `SHOTS_DIR` keeps the screenshots.
@MainActor
final class ConductorChatUITests: XCTestCase {
    private var real: String? { ProcessInfo.processInfo.environment["CONDUCTOR_EVENTS"] }

    private func launch(dark: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects"]
            + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        if let real { app.launchEnvironment["CONDUCTOR_EVENTS"] = real }
        app.launch()
        return app
    }

    private func text(_ app: XCUIApplication, _ words: String) -> XCUIElement {
        app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    private func openConductor(_ app: XCUIApplication) {
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10), "the Conductor row is listed")
        row.tap()
    }

    /// The newest reply in the log, which sits past both id-less lines and the hole.
    private var lastReply: String {
        real == nil ? "Reply 39" : (ProcessInfo.processInfo.environment["CONDUCTOR_LAST"] ?? "")
    }

    /// Where the chat is scrolled to, read off the last paragraph of a long reply (the harness's, or
    /// any text for a real log): the same place after leaving and coming back.
    private func place(_ app: XCUIApplication) -> CGFloat? {
        let words = real == nil ? "Paragraph 6" : lastReply
        let hits = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words))
        let n = hits.count
        return n > 0 ? hits.element(boundBy: n - 1).frame.minY : nil
    }

    func testRepliesStayWhenYouLeaveAndComeBack() {
        for dark in [false, true] {
            let app = launch(dark: dark)
            openConductor(app)
            XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 20),
                          "the replies after the id-less line and the hole arrive")
            sleep(4)
            let before = place(app)
            shot(app, "conductor-open-\(dark ? "dark" : "light")")

            // Away to the sidebar and back.
            app.navigationBars.buttons.firstMatch.tap()
            openConductor(app)
            XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 8), "still there on coming back")
            sleep(2)
            shot(app, "conductor-back-\(dark ? "dark" : "light")")
            if let before, let after = place(app) {
                XCTAssertEqual(after, before, accuracy: 60, "and where it was")
            }

            // Away to the background and back.
            XCUIDevice.shared.press(.home)
            sleep(2)
            app.activate()
            XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 8), "still there after the app was put away")
            app.terminate()
        }
    }

    func testASendWhileTheConductorIsAnsweringStaysAtTheBottom() {
        let app = launch()
        openConductor(app)
        XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 12))
        let field = app.composerField
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("and #170?")
        app.buttons["Send"].tap()
        // At once: under the reply being written, and still the last thing once all of it lands.
        let mine = text(app, "and #170?")
        XCTAssertTrue(mine.waitForExistence(timeout: 3))
        let finishing = text(app, "Still finishing the last one")
        XCTAssertTrue(finishing.waitForExistence(timeout: 5))
        shot(app, "conductor-send-streaming")
        let answer = text(app, "Got it: and #170?")
        XCTAssertTrue(answer.waitForExistence(timeout: 8))
        let sent = app.staticTexts.matching(NSPredicate(format: "label == %@", "and #170?")).firstMatch
        XCTAssertTrue(sent.exists)
        XCTAssertLessThan(finishing.frame.minY, sent.frame.minY, "the reply being written stays above your message")
        XCTAssertLessThan(sent.frame.minY, answer.frame.minY, "and the answer to it comes under it")
        shot(app, "conductor-send-answered")
    }
}
