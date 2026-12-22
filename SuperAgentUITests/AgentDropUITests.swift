import XCTest

/// 2026-12-21: an agent card held and dragged from the list beside the Conductor's chat (iPad, an unfolded Duo) and
/// dropped on the chat goes in the message box as a chip, as on the Mac, and is sent as an `agent #N "title"` line
/// at the top of the message. `SHOTS_DIR` keeps screenshots; `DROP_HOLD` holds the card over the chat that many
/// seconds before letting go (for an outside screenshot of the highlight).
@MainActor
final class AgentDropUITests: XCTestCase {
    private func launch(dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = .landscapeLeft
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects",
                                   "-sidebar.conductorOpen", "YES", "-noKeyboard"]
            app.launch()
            let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            row.tapConductorRow()
        } else {
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorDuo",
                                   "-tab", "projects", "-sidebar.mode", "projects", "-openChat", "cm", "-noKeyboard"]
            app.launch()
        }
        return app
    }

    private func run(dark: Bool) throws {
        let app = launch(dark: dark)
        let agents = app.descendants(matching: .any).matching(identifier: "conductor-agents").firstMatch
        guard agents.waitForExistence(timeout: 20) else { throw XCTSkip("no agents beside the chat (not a split layout)") }
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 10))
        sleep(2)
        let title = UIDevice.current.userInterfaceIdiom == .pad ? "Darken the footer" : "Pricing page annual toggle"
        let card = app.staticTexts[title].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let tag = "\(UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "duo")-\(dark ? "dark" : "light")"
        shot(app, "\(tag)-1-before")

        // Hold the card, carry it over the chat's messages, let go.
        let field = app.composerField
        let over = field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: -220))
        let hold = Double(ProcessInfo.processInfo.environment["DROP_HOLD"] ?? "") ?? 1.5
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0, thenDragTo: over, withVelocity: .slow, thenHoldForDuration: hold)

        let chip = app.descendants(matching: .any).matching(identifier: "agent-attachment").firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the dropped agent is a chip in the box")
        XCTAssertTrue(chip.label.contains(title), "the chip names the agent: \(chip.label)")
        // The same agent again, onto the message box itself this time: still one chip.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1.0, thenDragTo: field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(1)
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "agent-attachment").count, 1, "one chip per agent")
        XCTAssertEqual((field.value as? String).map { $0.contains("agent #") } ?? false, false, "nothing written into the field")
        shot(app, "\(tag)-2-chip")

        // Sent: the agent's line first, then the words, drawn as a chip in the bubble; the box is empty again.
        field.tap()
        field.typeText("what is this one waiting on?")
        app.buttons["Send"].firstMatch.tap()
        let bubble = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "what is this one waiting on?")).firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10))
        XCTAssertTrue(bubble.label.contains(title), "the sent message names the agent: \(bubble.label)")
        XCTAssertFalse(chip.exists, "the chip went with the message")
        sleep(1)
        shot(app, "\(tag)-3-sent")
        app.terminate()
    }

    func testDropAnAgentLight() throws { try run(dark: false) }
    func testDropAnAgentDark() throws { try run(dark: true) }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("agent-drop-\(name).png"))
    }
}
