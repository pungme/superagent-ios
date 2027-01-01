import XCTest

/// An agent always has its agents list under it (2026-12-07, "in the Conductor I go inside an agent and can't go
/// back to the agent list anymore"). Today and a notification pushed the agent
/// alone: on a phone its Back went to Projects or Today, on an iPad it replaced the Conductor with no Back at all;
/// the iPad's agent pane had no swipe back. Every way in now lands on [Conductor chat, All agents, agent].
/// Runs on iPhone and iPad (both orientations of the iPad in the pane tests). `SHOTS_DIR` keeps screenshots.
@MainActor
final class AgentBackNavUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var landscape: Bool { ProcessInfo.processInfo.environment["BACKNAV_LANDSCAPE"] != nil }

    private func launch(_ extra: [String] = [], tab: String = "projects", dark: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        // `BACKNAV_LANDSCAPE`: an iPad turned sideways (the sidebar stays beside the Conductor there).
        if isPad { XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", tab, "-sidebar.mode", "projects",
                               "-sidebar.conductorOpen", "YES", "-draft:cm", ""] + extra
        if let real = ProcessInfo.processInfo.environment["CONDUCTOR_STATES"] { app.launchEnvironment["CONDUCTOR_STATES"] = real }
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
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let device = isPad ? (landscape ? "ipad-landscape" : "ipad-portrait") : "iphone"
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(device)-\(name).png"))
    }

    /// The agent's conversation is on screen: its message box, and the way back to All agents.
    private func assertInAgent(_ app: XCUIApplication, _ why: String) -> XCUIElement {
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 10), "\(why): the agent's conversation is open")
        let back = app.buttons["All agents"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), "\(why): Back says All agents")
        return back
    }

    /// The agents list is what Back shows, and it stays: no cue pushes the agent again a moment later.
    private func assertOnList(_ app: XCUIApplication, _ why: String) {
        let row = any(app, "agent-row")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(why): the agents list is on screen")
        sleep(3)
        XCTAssertTrue(row.isHittable, "\(why): still on the agents list a few seconds later")
        if !isPad {
            XCTAssertFalse(app.buttons["All agents"].exists, "\(why): the agent is gone, not pushed again")
        } else {
            XCTAssertFalse(any(app, "pane-back").exists, "\(why): the agent pane is closed")
        }
    }

    /// The system's swipe back on a phone; on an iPad, the agent pane's own (from the pane's left edge).
    private func swipeBack(_ app: XCUIApplication) {
        let y = 0.5
        let startX: CGFloat
        if isPad, any(app, "agent-pane-edge").exists {
            startX = any(app, "agent-pane-edge").frame.midX / app.frame.width
        } else {
            startX = 0.005
        }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: y))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: min(startX + 0.6, 0.98), dy: y))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    private func openConductor(_ app: XCUIApplication) {
        let row = any(app, "conductor-row")
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        if !isPad || !any(app, "conductor-agents").waitForExistence(timeout: 4) {
            // A phone (or a narrow iPad): the project and its agents in the bar open the list.
            let title = any(app, "conductor-summary")
            XCTAssertTrue(title.waitForExistence(timeout: 10), "the Conductor's title opens its agents")
            title.tap()
        }
        XCTAssertTrue(any(app, "conductor-agents").waitForExistence(timeout: 15), "the agents list shows")
    }

    // MARK: From the agents list

    private func listBackAndSwipe(dark: Bool) {
        let app = launch(dark: dark)
        openConductor(app)
        let tag = dark ? "dark" : "light"
        shot(app, "list-\(tag)")
        any(app, "agent-row").tap()
        let back = assertInAgent(app, "agent from the list")
        shot(app, "agent-\(tag)")
        back.tap()
        assertOnList(app, "Back from the agent")
        any(app, "agent-row").tap()
        _ = assertInAgent(app, "the agent again")
        swipeBack(app)
        assertOnList(app, "swipe back from the agent")
        shot(app, "back-\(tag)")
    }

    func testFromTheListBackAndSwipeLight() { listBackAndSwipe(dark: false) }
    func testFromTheListBackAndSwipeDark() { listBackAndSwipe(dark: true) }

    // MARK: From the sidebar's Conductor row

    /// A tap on the small agent icons of the row is a tap on the row: the Conductor, never one agent (2026-12-19,
    /// "tap on the small icon of the conductor should not go to specific agent. It is confusing!").
    private func iconTapOpensTheConductor(dark: Bool) {
        let app = launch(dark: dark)
        let row = any(app, "conductor-row")
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        shot(app, "sidebar-icons-\(dark ? "dark" : "light")")
        // The icon strip is the card's bottom line, starting under the project's name.
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.78)).tap()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 10), "the Conductor's chat is open")
        if isPad {
            XCTAssertTrue(any(app, "conductor-agents").waitForExistence(timeout: 10), "its agents list is beside it")
        } else {
            XCTAssertTrue(any(app, "conductor-summary").waitForExistence(timeout: 10), "the bar names the project and its agents")
        }
        sleep(2)
        XCTAssertFalse(app.buttons["All agents"].exists, "not inside an agent")
        XCTAssertFalse(any(app, "pane-back").exists, "no agent open in the pane")
        shot(app, "sidebar-icon-tap-\(dark ? "dark" : "light")")
    }

    func testSidebarAgentIconOpensTheConductorLight() { iconTapOpensTheConductor(dark: false) }
    func testSidebarAgentIconOpensTheConductorDark() { iconTapOpensTheConductor(dark: true) }

    // MARK: From a notification

    /// A tapped notification for an agent (c6, #102): the agent, with All agents under it.
    func testNotificationLandsOnTheListStack() {
        let app = launch(["-openChat", "c6"])
        let back = assertInAgent(app, "agent from a notification")
        shot(app, "notification-agent")
        back.tap()
        assertOnList(app, "Back from the notification's agent")
    }

    // MARK: Today

    /// An agent from Today (phone: the Today tab; iPad: the empty detail pane): All agents under it, not Today.
    func testTodayAgentHasTheListUnderIt() throws {
        // Today's agent rows come from the Mac's real agents (the harness's own Today has none).
        guard ProcessInfo.processInfo.environment["CONDUCTOR_STATES"] != nil else { throw XCTSkip("set TEST_RUNNER_CONDUCTOR_STATES") }
        let app = launch(tab: isPad ? "projects" : "activity")
        let row = app.buttons.matching(identifier: "today-needs-you").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tap()
        let back = assertInAgent(app, "agent from Today")
        back.tap()
        assertOnList(app, "Back from Today's agent")
    }
}
