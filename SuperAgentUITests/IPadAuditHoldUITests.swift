import XCTest

/// Hand-run audit aids for the iPad, skipped unless `AUDIT_DIR` is set. They turn the iPad (`AUDIT_ORIENT` =
/// landscape / portrait), set the appearance (`AUDIT_DARK`), launch on real-shaped Conductor data (`CONDUCTOR_STATES`,
/// `CONDUCTOR_EVENTS`, `CONDUCTOR_AGENT_EVENTS`, passed through) and walk the Conductor's screens. Each screen is
/// named in `AUDIT_DIR/.pending`; a watcher outside takes the whole-screen picture (`simctl io screenshot`, which
/// keeps the landscape frame XCUIScreenshot crops) and deletes the file.
@MainActor
final class IPadAuditHoldUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var tag = ""

    private func launch() throws -> XCUIApplication {
        guard env["AUDIT_DIR"] != nil else { throw XCTSkip("audit aid: set AUDIT_DIR") }
        let land = env["AUDIT_ORIENT"] != "portrait"
        XCUIDevice.shared.orientation = land ? .landscapeLeft : .portrait
        XCUIDevice.shared.appearance = env["AUDIT_DARK"] != nil ? .dark : .light
        tag = "\(land ? "land" : "port")-\(env["AUDIT_DARK"] != nil ? "dark" : "light")"
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-draft:cm", ""]
            + (env["AUDIT_ARGS"].map { $0.split(separator: " ").map(String.init) } ?? [])
        for key in ["CONDUCTOR_STATES", "CONDUCTOR_EVENTS", "CONDUCTOR_AGENT_EVENTS"] { app.launchEnvironment[key] = env[key] }
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        guard let dir = env["AUDIT_DIR"] else { return }
        let pending = URL(fileURLWithPath: dir).appendingPathComponent(".pending")
        sleep(1)
        try? "\(name)-\(tag)".write(to: pending, atomically: true, encoding: .utf8)
        for _ in 0..<40 where FileManager.default.fileExists(atPath: pending.path) { usleep(250_000) }
    }

    private func openConductor(_ app: XCUIApplication) {
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "conductor-agents").firstMatch.waitForExistence(timeout: 15))
        sleep(2)
    }

    func testWalk() throws {
        let app = try launch()
        shot("01-sidebar")
        openConductor(app)
        shot("02-conductor")
        // The chat, scrolled back.
        let chatScroll = app.scrollViews.firstMatch
        chatScroll.swipeDown(); chatScroll.swipeDown()
        shot("03-chat-scrolled")
        // The composer, focused (the keyboard, hardware or on-screen, whatever the simulator has).
        let field = app.composerField
        if field.waitForExistence(timeout: 5) {
            field.tap()
            field.typeText("A long message to the Conductor that wraps over more than one line so the composer grows and we can see whether the keyboard covers it")
            sleep(1)
            shot("04-composer-typing")
        }
        // An agent in the right pane.
        let first = app.descendants(matching: .any).matching(identifier: "conductor-agents").firstMatch.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", env["AUDIT_AGENT"] ?? "Reference videos")).firstMatch
        if first.waitForExistence(timeout: 5) { first.tap() }
        let back = app.buttons["All agents"]
        if back.waitForExistence(timeout: 8) {
            sleep(2)
            shot("05-agent-pane")
            back.tap()
            sleep(1)
        } else {
            shot("05-agent-tap-result")
        }
        // Needs you filter, then the Stopped section.
        let needs = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Needs you'")).firstMatch
        if needs.waitForExistence(timeout: 3) { needs.tap(); sleep(1); shot("06-needs-you") }
        let active = app.buttons["conductor-filter-active"].firstMatch
        if active.exists { active.tap() }
        let stopped = app.descendants(matching: .any).matching(identifier: "conductor-stopped-toggle").firstMatch
        if app.reveal(stopped, swipes: 12).exists, stopped.isHittable { stopped.tap(); sleep(1); shot("07-stopped-open") }
        // Long press: the card's menu.
        let card = app.descendants(matching: .any).matching(identifier: "conductor-agents").firstMatch.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", env["AUDIT_AGENT"] ?? "Reference videos")).firstMatch
        if card.exists { card.press(forDuration: 1.2); sleep(1); shot("08-card-menu"); app.tap() }
        // Memory and rules.
        let memory = app.buttons["conductor-memory"].firstMatch
        if memory.waitForExistence(timeout: 3) { memory.tap(); sleep(2); shot("09-memory"); app.swipeDown(velocity: .fast) }
    }

    /// The Conductor with the Mac asleep (`AUDIT_ARGS=-macAsleep`), or with no agents (`-conductorNone`).
    func testStates() throws {
        let app = try launch()
        openConductor(app)
        shot("10-state")
        let field = app.composerField
        if field.waitForExistence(timeout: 5) { field.tap(); sleep(1); shot("11-state-typing") }
    }
}
