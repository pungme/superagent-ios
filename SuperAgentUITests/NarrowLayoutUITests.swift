import XCTest

/// 2026-12-02, a photo of the folded iPhone Duo's outer screen: "super tight". The Conductor's summary cut its counts
/// off, #263's title and question were squeezed beside Answer, and the composer held +, the logo with its ring, the
/// field, a mic, Stop and Send, leaving the words about twelve characters a line. On a column narrower than
/// `Composer.tightWidth` the counts and the title wrap, Answer sits under the question and the logo steps aside while
/// there is text. A wider phone keeps the logo. In the glass dock (2027-01-01) the buttons have a row of their own: while
/// the agent works Stop and Send are both there at every width, whole and apart (also in ComposerDockTests).
/// Runs on whichever simulator it is given (fold a Duo first for the outer screen); SHOTS_DIR keeps pictures,
/// SHOT_TAG names them.
@MainActor
final class NarrowLayoutUITests: XCTestCase {
    static let typed = "Ios iphone duo is super tight on the outer screen man, can you make the conductor fit"

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = env["SHOTS_DIR"] ?? env["TEST_RUNNER_SHOTS_DIR"] else { return }
        let tag = env["SHOT_TAG"] ?? env["TEST_RUNNER_SHOT_TAG"] ?? "device"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(name).png"))
    }

    private func wait(_ seconds: TimeInterval, until check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline { if check() { return true }; usleep(100_000) }
        return check()
    }

    /// The chat's own column, which is what the composer goes by: the list of messages, edge to edge above the box. Not
    /// guessed from the box's buttons: how far they stand from the edge changed with the floating box (2027-01-01).
    private func chatColumn(_ app: XCUIApplication) -> CGRect {
        let attach = app.buttons["Attach"].firstMatch.frame
        let end = [app.buttons["Send"], app.buttons["Stop"]].filter(\.exists).map(\.frame.maxX).max() ?? 0
        XCTAssertGreaterThan(end, attach.maxX, "the box's row, from + to its last round button")
        let list = app.scrollViews.allElementsBoundByIndex.map(\.frame)
            .filter { $0.minX <= attach.minX && $0.maxX >= end }.max { $0.height < $1.height }
        XCTAssertNotNil(list, "the list of messages over the box")
        return list ?? .zero
    }

    /// Stop and Send while the agent works: both there, whole inside the column, a full touch target each, tappable, apart.
    private func checkStopAndSend(_ app: XCUIApplication, in column: CGRect, _ when: String) {
        let stop = app.buttons["Stop"], send = app.buttons["Send"]
        for (name, button) in [("Stop", stop), ("Send", send)] {
            guard button.waitForExistence(timeout: 5) else { XCTFail("\(when): \(name) is there"); continue }
            let f = button.frame
            XCTAssertTrue(f.minX >= column.minX && f.maxX <= column.maxX, "\(when): \(name) \(f) is whole inside \(column)")
            XCTAssertGreaterThanOrEqual(min(f.width, f.height), 43.5, "\(when): \(name) is a full touch target")
            XCTAssertTrue(button.isHittable, "\(when): \(name) is tappable")
        }
        if stop.exists, send.exists { XCTAssertFalse(stop.frame.intersects(send.frame), "\(when): Stop and Send stand apart") }
    }

    private func clear(_ app: XCUIApplication) {
        let field = app.composerField
        // At the end of the words, so the deletes take them all.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.95)).tap()
        for _ in 0..<4 {
            let n = ((field.value as? String) ?? "").count
            if n == 0 { break }
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: n + 4))
            usleep(300_000)
        }
    }

    func testConductorFitsTheColumn() {
        do {
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorDuo", "-conductorStreaming",
                                   "-tab", "projects", "-sidebar.mode", "projects", "-openChat", "cm",
                                   // An empty box to start, whatever an earlier run left in it.
                                   "-draft:cm", ""]
            app.launchEnvironment["DICTATION_TEST_WORDS"] = "and the ask card should put answer under the question"
            app.launch()
            // Light or dark is the simulator's own setting (`simctl ui <id> appearance`), named in SHOT_TAG.
            // The project and its agents are in the navigation bar; with the agents in their own column beside
            // the chat (an unfolded Duo, an iPad) they are not.
            XCTAssertTrue(app.composerField.waitForExistence(timeout: 20), "the Conductor's chat opens")
            _ = app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch.waitForExistence(timeout: 8)
            let column = chatColumn(app), width = column.width
            let tight = width < 390
            print("COLUMN \(width) tight \(tight)")

            // Empty box while the Conductor works: Stop, and Send beside it.
            clear(app)
            checkStopAndSend(app, in: column, "empty box")
            XCTAssertFalse(app.buttons["Send"].isEnabled, "nothing to send yet")
            XCTAssertTrue(app.buttons["composer-settings"].exists, "the logo is there while the box is empty")
            shot(app, "app-1-empty")

            // A long message: the field gets the row.
            app.composerField.typeText(Self.typed)
            checkStopAndSend(app, in: column, "with words")
            XCTAssertTrue(app.buttons["Send"].isEnabled, "the words can go")
            XCTAssertEqual(app.buttons["composer-settings"].exists, !tight, "narrow: the logo steps aside for the words")
            if tight {
                XCTAssertGreaterThan(app.composerField.frame.width, width * 0.55, "the field has most of the row")
            }
            shot(app, "app-2-typed")

            // Dictation goes after the typed words, from the one mic in the box.
            let mic = app.buttons["dictation-mic"]
            XCTAssertTrue(mic.exists)
            mic.tap()
            XCTAssertTrue(wait(30) { (mic.value as? String) == "listening" }, "the mic listens")
            XCTAssertTrue(wait(20) { ((app.composerField.value as? String) ?? "").contains("ask card") }, "words come while speaking")
            shot(app, "app-3-dictating")
            mic.tap()
            app.terminate()
        }
        // The keyboard down with a message waiting: the question and Answer back above, the box as tall as its words.
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorDuo", "-conductorStreaming",
                               "-tab", "projects", "-sidebar.mode", "projects", "-openChat", "cm", "-noKeyboard",
                               "-draft:cm", Self.typed]
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        sleep(2)
        // The question card shows with the keyboard down (up, on the folded screen, it steps aside for the box).
        // The Conductor's page carries one amber line for who waits, not the agent's question card.
        if app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch.exists {
            XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "conductor-needs-line").firstMatch.waitForExistence(timeout: 10),
                          "the amber needs-you line shows with the keyboard down")
            XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "conductor-escalation").firstMatch.exists)
        }
        shot(app, "app-4-keyboard-down")
        app.terminate()
    }
}
