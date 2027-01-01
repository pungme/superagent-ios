import XCTest

/// Native screenshots of the joined composer; run in each simulator appearance.
@MainActor
final class JoinedDockVisualTests: XCTestCase {
    private func open() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-scrollHarness", "-composerStudy", "-studySnapshot"]
        app.launch()
        XCTAssertTrue(app.buttons["Attach"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "The conversation scrolls beneath")).firstMatch.waitForExistence(timeout: 30))
        return app
    }

    private func capture(_ app: XCUIApplication, _ name: String) throws {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SHOTS_DIR"],
           let label = ProcessInfo.processInfo.environment["SHOT_LABEL"] {
            try shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(label)-\(name).png"))
        }
    }

    func testKeyboardOpen() throws {
        let app = open()
        let field = app.descendants(matching: .any).matching(identifier: "composer-field").firstMatch
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        XCTAssertTrue(app.buttons["Send"].isHittable)
        XCTAssertTrue(app.buttons["Stop"].isHittable)
        try capture(app, "keyboard-open")
    }

    func testContentUnderGlass() throws {
        let app = open()
        let window = app.windows.firstMatch
        let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["Send"].isHittable)
        XCTAssertTrue(app.buttons["account-pill"].exists)
        try capture(app, "content-under-glass")
    }
}
