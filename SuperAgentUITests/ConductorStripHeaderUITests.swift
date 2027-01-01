import XCTest

/// The Conductor's chat on a phone, a folded Duo or a narrow split: the agents strip is the page's header (the project
/// icon with its counts, then the cards) under the system navigation bar, whose own Back and ⋯ lead the page in every
/// posture (2026-12-21: "the back button should be native back button, on the left side"). Where the agents sit beside
/// the chat, or the chat is a stack's root (an iPad), the bar is the ordinary one. `SHOTS_DIR` keeps the screenshots.
@MainActor
final class ConductorStripHeaderUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMany", "-tab", "projects", "-sidebar.mode", "projects",
                               "-sidebar.conductorOpen", "YES", "-siteName", "superagent-relay-and-companion-apps"]
        // `CONDUCTOR_STATES` (through `TEST_RUNNER_CONDUCTOR_STATES`): real-shaped agents, e.g. 34 of them.
        if let states = ProcessInfo.processInfo.environment["CONDUCTOR_STATES"] { app.launchEnvironment["CONDUCTOR_STATES"] = states }
        app.launch()
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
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

    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    /// The system's own Back: its identifier is UIKit's.
    private func nativeBack(_ app: XCUIApplication) -> XCUIElement { app.buttons["BackButton"] }

    func testThePhoneStripIsTheHeader() throws {
        try XCTSkipIf(pad, "a phone's layout")
        // A phone is portrait only (the app's Info.plist); the simulator's own appearance decides light or dark.
        do {
            let app = launch()
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
            row.tapConductorRow()
            let back = nativeBack(app)
            XCTAssertTrue(back.waitForExistence(timeout: 10) && back.isHittable, "the system bar's own Back")
            XCTAssertFalse(any(app, "conductor-back").exists, "no drawn Back")
            XCTAssertTrue(any(app, "mini-agents-strip").exists)
            XCTAssertFalse(any(app, "mini-agents-all").exists, "no separate \"N AGENTS\" cell any more")
            let summary = any(app, "conductor-summary")
            XCTAssertTrue(summary.exists && summary.isHittable, "the project and its counts, tappable")
            XCTAssertTrue(summary.label.contains("superagent-relay-and-companion-apps"), summary.label)
            XCTAssertTrue(summary.label.contains("agents"), "the counts are in its label: \(summary.label)")
            // Back is the bar's, not drawn in the strip: above it (a phone), or in a folded Duo's side rail.
            XCTAssertTrue(back.frame.maxY <= summary.frame.minY + 1 || back.frame.minX >= summary.frame.maxX,
                          "Back is the bar's, not in the strip: \(back.frame) vs \(summary.frame)")
            shot(app, "strip-header-phone-\(Int(app.frame.width))pt")

            // ⋯ is the bar's and holds Pin.
            any(app, "chat-more").tap()
            XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 4) || app.buttons["Unpin"].exists, "Pin is in ⋯")
            // Away from the menu, in the page's left margin (a phone's status bar is on the side on a Duo).
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons["Pin"].waitForNonExistence(timeout: 4))

            // The counts open the agents list, and the edge swipe comes back.
            summary.tap()
            XCTAssertTrue(any(app, "conductor-agents").waitForExistence(timeout: 8), "the agents list opens")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
            XCTAssertTrue(summary.waitForExistence(timeout: 8))

            // The system's edge swipe leaves the Conductor's page too.
            sleep(1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 8), "swiping back returns to the projects")
            row.tapConductorRow()
            XCTAssertTrue(back.waitForExistence(timeout: 10))

            // And Back leaves it.
            back.tap()
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 8), "Back returns to the projects")
            app.terminate()
        }
    }

    /// With or without a side status column (a folded Duo; `-backOnRight` stands in for its insets, right > 24 and
    /// left < 8), the page keeps the system bar: its own Back and ⋯, never drawn ones.
    func testBackIsNativeWithAndWithoutTheStatusColumn() throws {
        try XCTSkipIf(pad, "a phone's layout")
        for onRight in [true, false] {
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMany", "-tab", "projects", "-sidebar.mode", "projects",
                                   "-sidebar.conductorOpen", "YES", "-siteName", "superagent",
                                   // Start on the projects, not on a chat the last run left open.
                                   "-restore.chatId", ""] + (onRight ? ["-backOnRight"] : [])
            if let states = ProcessInfo.processInfo.environment["CONDUCTOR_STATES"] { app.launchEnvironment["CONDUCTOR_STATES"] = states }
            app.launch()
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
            row.tapConductorRow()
            let summary = any(app, "conductor-summary")
            let more = any(app, "chat-more")
            XCTAssertTrue(summary.waitForExistence(timeout: 10))
            let back = nativeBack(app)
            XCTAssertTrue(back.waitForExistence(timeout: 5) && back.isHittable, "the system bar's own Back")
            XCTAssertFalse(any(app, "conductor-back").exists, "no drawn Back beside the native one")
            XCTAssertTrue(more.frame.midY > back.frame.midY || more.frame.minX > back.frame.maxX, "⋯ is a bar item with Back")
            XCTAssertTrue(any(app, "mini-agents-strip").exists, "the strip stays, with the project and the cards")
            XCTAssertTrue(more.isHittable, "⋯ is tappable")
            more.tap()
            XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 4) || app.buttons["Unpin"].exists, "⋯ opens its menu")
            shot(app, "back-native-\(onRight ? "side-column" : "bar")")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons["Pin"].waitForNonExistence(timeout: 4))
            back.tap()
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 8), "the native Back returns to the projects")
            app.terminate()
        }
    }

    func testAnIPadKeepsItsBar() throws {
        try XCTSkipIf(!pad, "an iPad's layout")
        for (orientation, name) in [(UIDeviceOrientation.portrait, "portrait"), (.landscapeLeft, "landscape")] {
            XCUIDevice.shared.orientation = orientation
            let app = launch()
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
            row.tapConductorRow()
            sleep(3)
            shot(app, "strip-header-ipad-\(name)")
            // At the root of the detail column there is nothing to go back to: the bar (and its sidebar button) stays.
            XCTAssertFalse(any(app, "conductor-back").exists, "no strip Back on an iPad's detail column")
            app.terminate()
        }
    }
}
