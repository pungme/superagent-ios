import XCTest

/// The Conductor's page on a wide screen and a phone (2026-11-30, from the user's iPad):
/// - with the agents column beside the chat, the chat's own "Conducting N agents" card only repeated it;
/// - switching to another project's Conductor changed the chat but left the last project's agents in the column.
/// The harness has two Conductors: `landing-page` (its many agents) and `api` (two of its own, "API …").
/// `SHOTS_DIR` keeps the screenshots.
@MainActor
final class ConductorSwitchUITests: XCTestCase {
    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// `CONDUCTOR_STATES` (through `TEST_RUNNER_CONDUCTOR_STATES`): real agents per project, read-only from a Mac's
    /// store; the checks then name the first agent of each instead of the harness's own.
    private var real: String? { ProcessInfo.processInfo.environment["CONDUCTOR_STATES"] }
    private var firstAgent: String { ProcessInfo.processInfo.environment["AGENT_A"] ?? "Tighten the hero copy" }
    private var secondAgent: String { ProcessInfo.processInfo.environment["AGENT_B"] ?? "API rate limiter" }

    private func launch(dark: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects", "-sidebar.mode", "projects"]
            + extra + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        if let real { app.launchEnvironment["CONDUCTOR_STATES"] = real }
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

    /// The sidebar's Conductor row for one project (the rows read out their project's name).
    private func conductorRow(_ app: XCUIApplication, _ project: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "conductor-row")
            .matching(NSPredicate(format: "label CONTAINS %@", project)).firstMatch
    }

    /// The Conductor steps the sidebar aside on an iPad; bring it back to pick another one.
    private func showSidebar(_ app: XCUIApplication) {
        guard isPad else { return }
        let toggle = app.buttons["ToggleSidebar"].exists ? app.buttons["ToggleSidebar"] : app.navigationBars.buttons.firstMatch
        toggle.tap()
    }

    private func strip(_ app: XCUIApplication) -> XCUIElement { text(app, "Conducting") }

    func testTheStripOnlyShowsWhereItIsTheWayToTheAgents() {
        for dark in [false, true] {
            let app = launch(dark: dark)
            let row = conductorRow(app, "landing-page")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
            row.tap()
            if isPad {
                XCTAssertTrue(text(app, firstAgent).waitForExistence(timeout: 10), "the agents column is beside the chat")
                sleep(1)
                XCTAssertFalse(strip(app).exists, "no Conducting card above the chat when the column already shows the agents")
            } else {
                XCTAssertTrue(strip(app).waitForExistence(timeout: 10), "on a phone the card is the way into the agents")
            }
            shot(app, "strip-\(isPad ? "pad" : "phone")-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testSwitchingConductorShowsTheNewProjectsAgents() {
        for landscape in isPad ? [false, true] : [false] { switchConductor(landscape: landscape) }
    }

    private func switchConductor(landscape: Bool) {
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let tag = (isPad ? "pad" : "phone") + (landscape ? "-landscape" : "")
        let app = launch()
        let first = conductorRow(app, "landing-page")
        XCTAssertTrue(app.reveal(first).waitForExistence(timeout: 10))
        first.tap()
        if !isPad {
            XCTAssertTrue(strip(app).waitForExistence(timeout: 10))
            strip(app).tap()
        }
        XCTAssertTrue(text(app, firstAgent).waitForExistence(timeout: 10), "landing-page's agents")
        shot(app, "switch-\(tag)-1-landing")

        // To the other project's Conductor.
        if isPad { showSidebar(app) } else {
            // Back out of the agents list and the chat to the sidebar.
            // The system Back button: in the bar on a phone, down the side on a foldable's cover screen.
            for _ in 0..<4 where !conductorRow(app, "api").isHittable {
                let back = app.buttons["BackButton"].exists ? app.buttons["BackButton"] : app.navigationBars.buttons.firstMatch
                guard back.exists else { break }
                back.tap()
                sleep(1)
            }
        }
        let second = conductorRow(app, "api")
        XCTAssertTrue(app.reveal(second).waitForExistence(timeout: 10))
        second.tap()
        if !isPad {
            XCTAssertTrue(text(app, real == nil ? "Conducting 2 agents" : "Conducting").waitForExistence(timeout: 10), "the card counts api's agents")
            strip(app).tap()
        }
        XCTAssertTrue(text(app, secondAgent).waitForExistence(timeout: 10), "api's agents arrive")
        if real == nil { XCTAssertTrue(text(app, "API schema migration").exists) }
        XCTAssertFalse(text(app, firstAgent).exists, "none of landing-page's agents are left")
        if real == nil { XCTAssertFalse(text(app, "Darken the footer").exists) }
        shot(app, "switch-\(tag)-2-api")
        if isPad { XCTAssertFalse(strip(app).exists, "the column is beside the chat again, so no card") }
        app.terminate()
    }
}
