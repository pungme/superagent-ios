import XCTest

/// iPad Conductor (2026-12-02): in landscape the project/chat sidebar stays beside the Conductor chat and its agents;
/// an agent's session opens in the right pane (the Conductor chat stays on the left), Back returns to the agents list.
/// Portrait keeps the sidebar collapsed. `SHOTS_DIR` keeps screenshots.
@MainActor
final class IPadConductorPaneUITests: XCTestCase {
    private func run(landscape: Bool, dark: Bool, many: Bool) throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
            + (many ? ["-conductorMany"] : [])
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        let agents = app.descendants(matching: .any).matching(identifier: "conductor-agents").firstMatch
        XCTAssertTrue(agents.waitForExistence(timeout: 15), "the agents column shows")
        sleep(2)
        // The sidebar's Conductor row is still on screen in landscape, gone in portrait.
        XCTAssertEqual(row.isHittable, landscape, "sidebar beside the Conductor only when there is room")
        let tag = "\(landscape ? "land" : "port")-\(dark ? "dark" : "light")\(many ? "-many" : "")"
        shot(app, "list-\(tag)")
        if !many {
            let card = app.staticTexts["Darken the footer"].firstMatch
            XCTAssertTrue(card.waitForExistence(timeout: 10))
            card.tap()
            let back = app.buttons["Back to agents"]
            XCTAssertTrue(back.waitForExistence(timeout: 10), "the agent opens in the right pane")
            sleep(1)
            if landscape { XCTAssertTrue(row.isHittable, "sidebar still there") }
            shot(app, "agent-\(tag)")
            back.tap()
            XCTAssertTrue(agents.waitForExistence(timeout: 5))
        }
        app.terminate()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        // A pause lets `simctl io screenshot` take the whole landscape screen (XCUIScreenshot crops it).
        if ProcessInfo.processInfo.environment["HOLD"] != nil { sleep(8) }
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ipad-\(name).png"))
    }

    func testLandscapeDark() throws { try run(landscape: true, dark: true, many: false) }
    func testLandscapeLight() throws { try run(landscape: true, dark: false, many: false) }
    func testPortraitDark() throws { try run(landscape: false, dark: true, many: false) }
    func testPortraitLight() throws { try run(landscape: false, dark: false, many: false) }
    func testLandscapeManyAgents() throws { try run(landscape: true, dark: true, many: true) }
}
