import XCTest

/// 2026-12-02, a photo of the folded iPhone Duo's outer screen: "super tight". The Conductor's summary cut its counts
/// off, #263's title and question were squeezed beside Answer, and the composer held +, the logo with its ring, the
/// field, a mic, Stop and Send, leaving the words about twelve characters a line. On a column narrower than
/// `Composer.tightWidth` the counts and the title wrap, Answer sits under the question, the logo steps aside while there
/// is text, and one round button is Stop (nothing to send) or Send. A wider phone keeps both buttons and the logo.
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
            // The column: the composer's row, from + to its last round button, and its margins (8–12 pt a side).
            let attach = app.buttons["Attach"].firstMatch
            let ends = [app.buttons["Send"], app.buttons["Stop"]].filter(\.exists).map(\.frame.maxX)
            let width = (ends.max() ?? 0) - attach.frame.minX + 20
            let tight = width < 390

            // Empty box while the Conductor works: Stop is there; narrow, Send gives it the place.
            clear(app)
            XCTAssertTrue(app.buttons["Stop"].waitForExistence(timeout: 5), "Stop while it works")
            XCTAssertEqual(app.buttons["Send"].exists, !tight, "narrow: Stop or Send, never both")
            XCTAssertTrue(app.buttons["composer-settings"].exists, "the logo is there while the box is empty")
            shot(app, "app-1-empty")

            // A long message: the field gets the row.
            app.composerField.typeText(Self.typed)
            XCTAssertTrue(app.buttons["Send"].waitForExistence(timeout: 5))
            XCTAssertEqual(app.buttons["Stop"].exists, !tight, "narrow: with words to send, Send stands in Stop's place")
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
        let ends = [app.buttons["Send"], app.buttons["Stop"]].filter(\.exists).map(\.frame.maxX)
        let narrow = (ends.max() ?? 0) - app.buttons["Attach"].firstMatch.frame.minX + 20 < 390
        let card = app.descendants(matching: .any).matching(identifier: "conductor-escalation").firstMatch
        if app.descendants(matching: .any).matching(identifier: "conductor-summary").firstMatch.exists {
            XCTAssertTrue(card.waitForExistence(timeout: 10), "#263's question is on the card")
            let question = card.staticTexts["Which did you do right before the white panel showed?"]
            let answer = card.staticTexts["Answer"]
            XCTAssertTrue(question.exists && answer.exists)
            if narrow {
                XCTAssertGreaterThan(answer.frame.minY, question.frame.maxY - 1, "narrow: Answer goes under the question")
            } else {
                XCTAssertLessThan(answer.frame.minY, question.frame.maxY, "wide: Answer stays beside the question")
            }
        }
        shot(app, "app-4-keyboard-down")
        app.terminate()
    }
}
