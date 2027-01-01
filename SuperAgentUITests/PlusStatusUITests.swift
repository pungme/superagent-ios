import XCTest

/// The Plus screen in each state the person can meet, in light and dark, from the harness.
/// `-relayUsage` is what the relay says (the only source of "Plus is on"); `-plusStore` is what
/// the App Store says this Apple Account holds for this Mac.
@MainActor
final class PlusStatusUITests: XCTestCase {
    private func open(_ args: [String], dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openSettings", "-openPlus", "-relayTierKnown", "forget"] + args
        app.launch()
        return app
    }

    /// Before the fix this is where "Plus is active" appeared while the relay still said free.
    func testBeforeShots() {
        for dark in [false, true] {
            let app = open(["-relayUsage", "over"], dark: dark)
            XCTAssertTrue(app.staticTexts["Superagent Plus"].firstMatch.waitForExistence(timeout: 15))
            shot(app, "before-free-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    /// The App Store has the subscription but the relay still says free: never "active".
    func testStorePaidRelayFreeSaysNotOnYetAndOffersFix() {
        for dark in [false, true] {
            let app = open(["-relayUsage", "over", "-plusStore", "subscribed"], dark: dark)
            XCTAssertTrue(app.staticTexts["plus-status-title"].waitForExistence(timeout: 15))
            XCTAssertEqual(app.staticTexts["plus-status-title"].label, "Not switched on yet")
            XCTAssertTrue(app.buttons["plus-fix"].exists)
            XCTAssertFalse(app.staticTexts["Plus is on"].exists)
            shot(app, "mismatch-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testRelayPlusIsTheOnlyActive() {
        for dark in [false, true] {
            let app = open(["-relayUsage", "plus", "-plusStore", "subscribed"], dark: dark)
            XCTAssertTrue(app.staticTexts["plus-status-title"].waitForExistence(timeout: 15))
            XCTAssertEqual(app.staticTexts["plus-status-title"].label, "Plus is on")
            XCTAssertFalse(app.buttons["plus-subscribe"].exists)
            shot(app, "active-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testNoRelayAnswerSaysChecking() {
        for dark in [false, true] {
            let app = open(["-relayUsage", "none", "-macAsleep", "-plusStore", "subscribed"], dark: dark)
            XCTAssertTrue(app.staticTexts["plus-status-title"].waitForExistence(timeout: 15))
            XCTAssertEqual(app.staticTexts["plus-status-title"].label, "Can't reach your Mac")
            XCTAssertFalse(app.staticTexts["Plus is on"].exists)
            shot(app, "offline-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testFreeOffersSubscribe() {
        for dark in [false, true] {
            let app = open(["-relayUsage", "over", "-plusStore", "none", "-plusFakePrice"], dark: dark)
            XCTAssertTrue(app.buttons["plus-subscribe"].waitForExistence(timeout: 15))
            XCTAssertFalse(app.staticTexts["plus-status-title"].exists)
            shot(app, "free-\(dark ? "dark" : "light")")
            app.terminate()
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
