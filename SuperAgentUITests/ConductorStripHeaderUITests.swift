import XCTest

/// The Conductor's chat on a phone (2026-12-12, "get rid of the top line and combine it with the second"): no
/// navigation bar over the agents strip; the strip is the header, with Back, the project and its counts, the cards
/// and ⋯. Where the agents sit beside the chat, or the chat is a stack's root (an iPad), the bar stays. `SHOTS_DIR` keeps the screenshots.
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

    func testThePhoneStripIsTheHeader() throws {
        try XCTSkipIf(pad, "a phone's layout")
        // A phone is portrait only (the app's Info.plist); the simulator's own appearance decides light or dark.
        do {
            let app = launch()
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
            row.tapConductorRow()
            let back = any(app, "conductor-back")
            XCTAssertTrue(back.waitForExistence(timeout: 10), "the strip carries Back")
            XCTAssertTrue(any(app, "mini-agents-strip").exists)
            XCTAssertFalse(any(app, "mini-agents-all").exists, "no separate \"N AGENTS\" cell any more")
            XCTAssertFalse(app.navigationBars.firstMatch.exists, "no navigation bar over the strip")
            let summary = any(app, "conductor-summary")
            XCTAssertTrue(summary.exists && summary.isHittable, "the project and its counts, tappable")
            XCTAssertTrue(summary.label.contains("superagent-relay-and-companion-apps"), summary.label)
            XCTAssertTrue(summary.label.contains("agents"), "the counts are in its label: \(summary.label)")
            // The strip sits right under the status bar: the room the bar took is the chat's now.
            XCTAssertLessThan(any(app, "mini-agents-strip").frame.minY, 80)
            shot(app, "strip-header-phone-\(Int(app.frame.width))pt")

            // ⋯ holds Pin now.
            any(app, "chat-more").tap()
            XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 4) || app.buttons["Unpin"].exists, "Pin moved into ⋯")
            // Away from the menu, in the page's left margin (a phone's status bar is on the side on a Duo).
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons["Pin"].waitForNonExistence(timeout: 4))

            // The counts open the agents list, and Back from it returns to the bar-less page.
            summary.tap()
            XCTAssertTrue(any(app, "conductor-agents").waitForExistence(timeout: 8), "the agents list opens")
            // The system's edge swipe (a Duo keeps its Back in the side column, not a bar).
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
            XCTAssertTrue(back.waitForExistence(timeout: 8))
            XCTAssertFalse(app.navigationBars.firstMatch.exists)

            // The edge swipe works on the bar-less page too (the bar's hiding turns it off; KeepsSwipeBack brings it back).
            sleep(1)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.6)))
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 8), "swiping back returns to the projects")
            row.tapConductorRow()
            XCTAssertTrue(back.waitForExistence(timeout: 10))

            // And Back leaves it.
            any(app, "conductor-back").tap()
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 8), "Back returns to the projects")
            app.terminate()
        }
    }

    /// A folded Duo (a side status column) keeps the system navigation bar: its own Back and ⋯ (2026-12-13, "use native
    /// button"), which the system puts in the side column. A plain phone keeps the strip's Back on the left and no bar.
    /// `-backOnRight` stands in for the column's insets (right > 24, left < 8), which the simulator only has on a folded Duo.
    func testBackSideFollowsTheStatusColumn() throws {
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
            if onRight {
                // The system's own Back (its identifier is UIKit's), in a bar on a phone or the side rail on a folded Duo.
                let back = app.buttons["BackButton"]
                XCTAssertTrue(back.waitForExistence(timeout: 5) && back.isHittable, "the system bar's own Back")
                XCTAssertFalse(any(app, "conductor-back").exists, "no drawn Back beside the native one")
                // Under Back in a folded Duo's side rail, beside it in a phone's bar (the forced case).
                XCTAssertTrue(more.frame.midY > back.frame.midY || more.frame.minX > back.frame.maxX, "⋯ is a bar item with Back")
                XCTAssertTrue(any(app, "mini-agents-strip").exists, "the strip stays, with the project and the cards")
            } else {
                let back = any(app, "conductor-back")
                XCTAssertTrue(back.exists)
                XCTAssertGreaterThan(summary.frame.minX, 8, "the project name keeps a left margin")
                XCTAssertLessThanOrEqual(back.frame.maxX, summary.frame.minX + 1, "Back on the left")
                XCTAssertFalse(app.navigationBars.firstMatch.exists)
            }
            XCTAssertTrue(more.isHittable, "⋯ is tappable")
            more.tap()
            XCTAssertTrue(app.buttons["Pin"].waitForExistence(timeout: 4) || app.buttons["Unpin"].exists, "⋯ opens its menu")
            shot(app, "back-\(onRight ? "native-bar" : "left")")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
            if onRight {
                XCTAssertTrue(app.buttons["Pin"].waitForNonExistence(timeout: 4))
                app.buttons["BackButton"].tap()
                XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 8), "the native Back returns to the projects")
            }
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
