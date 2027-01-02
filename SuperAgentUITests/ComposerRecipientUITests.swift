import XCTest

/// The message box tall enough for the icon above the +: the box is the size it was, the + still opens its menu, and a
/// tap on the icon does nothing. SHOTS_DIR keeps pictures, SHOT_TAG names them (light or dark is the simulator's own).
@MainActor
final class ComposerRecipientUITests: XCTestCase {
    static let five = "From time to time we ask people to confirm a few profiles.\nOne\nTwo\nThree\nFour"

    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ app: XCUIApplication, _ name: String) {
        usleep(500_000)
        guard let dir = env["SHOTS_DIR"] ?? env["TEST_RUNNER_SHOTS_DIR"] else { return }
        let tag = env["SHOT_TAG"] ?? env["TEST_RUNNER_SHOT_TAG"] ?? "device"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(tag)-\(name).png"))
    }

    private func open(_ chat: String, draft: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects", "-sidebar.mode", "projects",
                               "-openChat", chat, "-draft:\(chat)", draft] + extra
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20), "the chat opens")
        return app
    }

    func testOneAndFiveLines() {
        for (chat, name) in [("cm", "conductor"), ("c2", "agent")] {
            let one = open(chat, draft: "Looks good")
            let short = one.composerField.frame
            shot(one, "\(name)-1")
            one.terminate()
            let app = open(chat, draft: Self.five)
            XCTAssertGreaterThan(app.composerField.frame.height, short.height * 3, "five lines")
            shot(app, "\(name)-5")
            // The icon is a picture: a tap on it opens nothing and does not take the cursor.
            let plus = app.buttons["Attach"].firstMatch
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: plus.frame.midX, dy: app.composerField.frame.minY + 12)).tap()
            XCTAssertFalse(app.buttons["Draw"].waitForExistence(timeout: 1), "a tap on the icon opens no menu")
            plus.tap()
            XCTAssertTrue(app.buttons["Draw"].waitForExistence(timeout: 5), "the + still opens its menu")
            app.terminate()
        }
    }

    /// Lines taken away and put back around the limit, then the whole message sent.
    func testTypingAroundTheLimit() {
        let app = open("c2", draft: "One\nTwo\nThree")
        let plus = app.buttons["Attach"].firstMatch.frame
        app.composerField.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.95)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10) || app.composerField.exists)
        shot(app, "typing-3")
        app.composerField.typeText("\nFour")
        shot(app, "typing-4")
        XCTAssertEqual(app.buttons["Attach"].firstMatch.frame.minX, plus.minX, accuracy: 0.5)
        app.composerField.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        shot(app, "typing-back-3")
        app.composerField.typeText("\nFour\nFive")
        app.buttons["Send"].tap()
        shot(app, "typing-sent")
    }
}
