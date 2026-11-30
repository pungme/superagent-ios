import XCTest

/// The Conductor's chat on the iPhone (2026-11-30): replies gone after leaving and coming back,
/// and a sent message showing above the reply that was still being written. The chat comes from
/// the harness's stand-in Mac (`-conductorMac`), over the wire's decoder, with the id-less lines
/// and the hole that froze it. `CONDUCTOR_EVENTS` (passed through `TEST_RUNNER_CONDUCTOR_EVENTS`)
/// runs it on the user's real Conductor log instead; `SHOTS_DIR` keeps the screenshots.
@MainActor
final class ConductorChatUITests: XCTestCase {
    private var real: String? { ProcessInfo.processInfo.environment["CONDUCTOR_EVENTS"] }

    private func launch(dark: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects"]
            + (dark ? ["-AppleInterfaceStyle", "Dark"] : []) + extra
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

    func testRepliesStayWhenYouLeaveAndComeBack() {
        for dark in [false, true] {
            let app = launch(dark: dark)
            openConductor(app)
            XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 20),
                          "the replies after the id-less line and the hole arrive")
            sleep(4)
            XCTAssertTrue(text(app, lastReply).isHittable, "the chat opens at its newest reply")
            shot(app, "conductor-open-\(dark ? "dark" : "light")")

            // Away to the sidebar and back.
            app.navigationBars.buttons.firstMatch.tap()
            openConductor(app)
            XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 8), "still there on coming back")
            sleep(2)
            shot(app, "conductor-back-\(dark ? "dark" : "light")")
            XCTAssertTrue(text(app, lastReply).isHittable, "and at the end, where it was")

            // Away to the background and back.
            XCUIDevice.shared.press(.home)
            sleep(2)
            app.activate()
            XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 8), "still there after the app was put away")
            XCTAssertTrue(text(app, lastReply).isHittable, "and in view")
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

    /// 2026-11-30, iPhone Duo, build 232: "sometimes when I'm trying to scroll on the Conductor view it
    /// doesn't work". The Conductor was writing (it nearly always is), and every word put the chat
    /// back at its end under the finger. A slow drag down through the history must move it and keep it
    /// there, with the reply still streaming and the needs-you card above.
    func testDraggingThroughTheHistoryWhileTheConductorWrites() {
        for dark in [false, true] {
            let app = launch(dark: dark, extra: ["-conductorStreaming", "-noKeyboard"]
                             // The user's real log: with the many-agents strip (17+), as on their phone.
                             + (real == nil ? ["-conductorLongAsk"] : ["-conductorMany"]))
            openConductor(app)
            let streaming = app.descendants(matching: .any).matching(identifier: "streaming-reply").firstMatch
            XCTAssertTrue(streaming.waitForExistence(timeout: 20), "the Conductor is writing")
            sleep(2)
            XCTAssertTrue(streaming.isHittable, "the chat opens at its end")
            shot(app, "conductor-scroll-start-\(dark ? "dark" : "light")")
            let tail = streaming.frame.minY

            // Slow drags, finger held at the end of each, the way a reader goes back up a page.
            let window = app.windows.firstMatch
            for _ in 0..<2 {
                // Inside the transcript (the chat's column, wherever the layout puts it), under
                // however tall the card above it is.
                let origin = window.coordinate(withNormalizedOffset: .zero)
                let x = streaming.frame.midX, h = window.frame.height
                let from = origin.withOffset(CGVector(dx: x, dy: h * 0.55))
                let to = origin.withOffset(CGVector(dx: x, dy: h * 0.85))
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: 150, thenHoldForDuration: 0.6)
            }
            sleep(2)
            shot(app, "conductor-scroll-dragged-\(dark ? "dark" : "light")")
            XCTAssertTrue(!streaming.exists || streaming.frame.minY > tail + 200,
                          "the drag moved the chat back through its history, and it stayed there (tail \(tail) -> \(streaming.exists ? streaming.frame.minY : -1))")
            XCTAssertTrue(app.buttons["scroll-to-latest"].waitForExistence(timeout: 3), "and offers the way back to the end")
            app.terminate()
        }
    }
}
