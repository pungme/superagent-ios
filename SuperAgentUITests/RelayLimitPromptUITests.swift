import XCTest

@MainActor
final class RelayLimitPromptUITests: XCTestCase {
    func testFreeQuotaOpensPlusAndReturnsToChat() {
        for dark in [false, true] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-relayUsage", "over", "-relayQuota"]
            app.launch()
            let upgrade = app.buttons["relay-upgrade"]
            XCTAssertTrue(upgrade.waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["Better. Now check it on a phone."].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["chat-title"].isHittable, "The banner must leave navigation accessible")
            let draft = app.composerField
            draft.tap()
            let previous = draft.value as? String ?? ""
            if previous == "Keep this unsent draft" {
                draft.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count))
            }
            draft.typeText("Keep this unsent draft")
            shot(app, dark ? "quota-dark" : "quota-light")
            upgrade.tap()
            XCTAssertTrue(app.staticTexts["Superagent Plus"].waitForExistence(timeout: 5))
            shot(app, dark ? "plus-dark" : "plus-light")
            app.buttons["Done"].tap()
            XCTAssertTrue(upgrade.waitForExistence(timeout: 5))
            XCTAssertEqual(app.composerField.value as? String, "Keep this unsent draft")
            XCTAssertTrue(app.staticTexts["Better. Now check it on a phone."].exists)
            app.terminate()
        }
    }

    /// The phone opens while the Mac is already locked out: the relay's only word is
    /// `{"t":"offline","reason":"quota"}`, with no usage and no plan.
    func testColdStartAtLimitOffersUpgrade() {
        for dark in [false, true] {
            XCUIDevice.shared.appearance = dark ? .dark : .light
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-relayUsage", "none", "-relayTierKnown", "forget", "-relayQuota"]
            app.launch()
            let upgrade = app.buttons["relay-upgrade"]
            XCTAssertTrue(upgrade.waitForExistence(timeout: 15), "Cold start at the limit must still offer Plus")
            XCTAssertTrue(app.staticTexts["Better. Now check it on a phone."].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["chat-title"].isHittable)
            shot(app, dark ? "coldstart-dark" : "coldstart-light")
            upgrade.tap()
            XCTAssertTrue(app.staticTexts["Superagent Plus"].waitForExistence(timeout: 5))
            app.buttons["Done"].tap()
            XCTAssertTrue(upgrade.waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    func testColdStartOnRememberedPlusDoesNotOfferUpgrade() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-relayUsage", "none", "-relayTierKnown", "plus", "-relayQuota"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Daily relay limit reached"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["relay-upgrade"].exists)
        app.terminate()
    }

    func testUnavailableProductOffersRecoveryWithoutPurchase() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-relayUsage", "over", "-relayQuota", "-plusProductUnavailable", "-plusStore", "none"]
        app.launch()
        let upgrade = app.buttons["relay-upgrade"]
        XCTAssertTrue(upgrade.waitForExistence(timeout: 15))
        upgrade.tap()
        let retry = app.buttons["Try Again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["plus-subscribe"].isEnabled)
        retry.tap()
        XCTAssertTrue(retry.exists)
        XCTAssertFalse(app.buttons["plus-subscribe"].isEnabled)
        shot(app, "plus-unavailable")
        app.buttons["Done"].tap()
        XCTAssertTrue(upgrade.waitForExistence(timeout: 5))
        app.terminate()
    }

    func testPaidQuotaDoesNotOfferUpgrade() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-relayUsage", "plus", "-relayQuota"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Daily relay limit reached"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["relay-upgrade"].exists)
        app.terminate()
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
