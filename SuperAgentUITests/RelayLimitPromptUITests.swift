import XCTest

/// The daily relay limit: the notice and Settings say what happens and when it ends, and offer nothing to buy.
@MainActor
final class RelayLimitPromptUITests: XCTestCase {
    private func open(_ args: [String], dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness"] + args
        app.launch()
        return app
    }

    private func assertNothingToBuy(_ app: XCUIApplication) {
        let words = NSPredicate(format: "label CONTAINS[c] 'Superagent Plus' OR label CONTAINS[c] 'Upgrade' OR label CONTAINS[c] 'a month'")
        XCTAssertEqual(app.descendants(matching: .any).matching(words).count, 0)
    }

    func testLimitNoticeKeepsTheChatAndTheDraft() {
        for dark in [false, true] {
            let app = open(["-openChat", "c1", "-relayUsage", "over", "-relayQuota"], dark: dark)
            XCTAssertTrue(app.staticTexts["Daily relay limit reached"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["Better. Now check it on a phone."].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["chat-title"].isHittable, "The banner must leave navigation accessible")
            let draft = app.composerField
            draft.tap()
            let previous = draft.value as? String ?? ""
            if previous == "Keep this unsent draft" {
                draft.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
            }
            draft.typeText("Keep this unsent draft")
            shot(app, dark ? "limit-dark" : "limit-light")
            XCTAssertEqual(app.composerField.value as? String, "Keep this unsent draft")
            assertNothingToBuy(app)
            app.terminate()
        }
    }

    /// The phone opens while the Mac is already locked out: the relay sends no usage.
    func testColdStartAtTheLimitShowsTheNotice() {
        let app = open(["-openChat", "c1", "-relayUsage", "none", "-relayQuota"], dark: false)
        XCTAssertTrue(app.staticTexts["Daily relay limit reached"].waitForExistence(timeout: 15))
        assertNothingToBuy(app)
        app.terminate()
    }

    func testSettingsShowsDataUsedOnly() {
        for (usage, name) in [("382000000", "used"), ("over", "over")] {
            for dark in [false, true] {
                let app = open(["-openSettings", "-scrollToRelay", "-relayUsage", usage], dark: dark)
                XCTAssertTrue(app.staticTexts["Data used"].waitForExistence(timeout: 15))
                sleep(2)
                shot(app, "settings-\(name)-\(dark ? "dark" : "light")")
                assertNothingToBuy(app)
                app.terminate()
            }
        }
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let path = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }
    }
}
