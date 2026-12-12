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
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-draft:cm", ""]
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
        row.tapConductorRow()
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
            // The agents strip is the page's header on a phone: its Back, not a navigation bar's.
            app.descendants(matching: .any).matching(identifier: "conductor-back").firstMatch.tap()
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

    /// Back one screen, whatever the layout puts the Back button in (an iPhone Duo's rail has it
    /// outside the navigation bar): the button by its name, else the edge swipe.
    private func goBack(_ app: XCUIApplication) {
        let back = app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch
        if back.exists && back.isHittable { back.tap() } else {
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            edge.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        }
        sleep(1)
    }

    /// "When I open the Conductor it should default scrolled to the bottom (don't scroll animate, just
    /// show the last message)" (2026-11-30). The app's `-scrollProbe` writes every scroll-geometry
    /// change after each open to `SCROLL_PROBE_OUT`: every one of them, from the first, must be at the
    /// end. Opens cold, comes back from the sidebar, and comes back from an opened agent; with pictures
    /// (the real log has 200 picture events) and, on it, the many-agents strip.
    func testOpensAtTheNewestMessageOnTheFirstFrame() throws {
        let out = ProcessInfo.processInfo.environment["SCROLL_PROBE_OUT"]
            ?? NSTemporaryDirectory() + "scroll-probe-\(UUID().uuidString).json"
        for dark in [false, true] {
            try? FileManager.default.removeItem(atPath: out)
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects",
                                   "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-scrollProbe", "-noKeyboard"]
                + (real == nil ? [] : ["-conductorMany"]) + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            if let real { app.launchEnvironment["CONDUCTOR_EVENTS"] = real }
            app.launchEnvironment["SCROLL_PROBE_OUT"] = out
            app.launch()
            let tag = dark ? "dark" : "light"

            // 1. Cold open: a few screenshots straight after the tap, then settled.
            openConductor(app)
            for i in 0..<4 { shot(app, "bottom-\(tag)-open-\(i)") }
            XCTAssertTrue(text(app, lastReply).waitForExistence(timeout: 20))
            sleep(3)
            shot(app, "bottom-\(tag)-open-settled")

            // 2. Away to the sidebar and back.
            goBack(app)
            openConductor(app)
            for i in 0..<3 { shot(app, "bottom-\(tag)-back-\(i)") }
            sleep(3)

            // 3. Into an agent and back.
            let summary = app.descendants(matching: .any)["conductor-summary"].firstMatch
            if summary.waitForExistence(timeout: 5) {
                summary.tap()
                let row = app.descendants(matching: .any).matching(identifier: "agent-row").firstMatch
                if row.waitForExistence(timeout: 8) {
                    row.tap()
                    // The row opens the agent's card; Open goes into its conversation.
                    let open = app.buttons["Open"].firstMatch
                    if open.waitForExistence(timeout: 3) { open.tap() }
                    sleep(2)
                    shot(app, "bottom-\(tag)-in-agent")
                    // Back until the Conductor's own chat is on screen again.
                    for _ in 0..<3 where !text(app, lastReply).exists { goBack(app) }
                    for i in 0..<3 { shot(app, "bottom-\(tag)-from-agent-\(i)") }
                    sleep(3)
                    shot(app, "bottom-\(tag)-from-agent-settled")
                }
            }

            // The probe: every sample after each open of the Conductor's chat at its end.
            let data = try XCTUnwrap(FileManager.default.contents(atPath: out), "the probe wrote \(out)")
            let opens = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            let mine = opens.filter { $0["chat"] as? String == "cm" }
            XCTAssertGreaterThanOrEqual(mine.count, 3, "the Conductor was opened, came back from the sidebar and from an agent")
            for (n, o) in mine.enumerated() {
                // What was on screen: the app marks a layout drawn once the transcript is visible.
                let samples = (o["samples"] as? [[String: Any]] ?? []).filter { $0["drawn"] as? Bool == true }
                let off = samples.filter { abs($0["gap"] as? Int ?? 0) > 2 }
                print("BOTTOM \(tag) open \(n): \(samples.count) samples, first gap \(samples.first?["gap"] ?? "-"), \(off.count) off the end \(off.prefix(5))")
                XCTAssertFalse(samples.isEmpty, "open \(n) laid out the transcript")
                XCTAssertTrue(off.isEmpty, "open \(n): every frame at the newest message, not \(off.prefix(5))")
            }
            if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
                try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("bottom-\(tag)-probe.json"))
            }
            app.terminate()
        }
    }
}
