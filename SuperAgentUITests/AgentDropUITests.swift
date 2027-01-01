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
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 10))
        // The card in the list, not a receipt in the chat that names the same agent.
        let left = agents.frame.minX
        let card = try XCTUnwrap(app.staticTexts.matching(identifier: title).allElementsBoundByIndex.first { $0.frame.minX > left && $0.isHittable })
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

    // MARK: The slim column and the strip (2026-12-22: "Cant drag and drop agent to conductor here?")

    /// An unfolded Duo held upright, an iPad upright: the chat with the slim AGENTS column. Folded, a phone: the strip.
    private func launchMini(dark: Bool, extra: [String] = [], keyboard: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorLater", "-tab", "projects",
                               "-sidebar.mode", "projects", "-openChat", "cm"] + (keyboard ? [] : ["-noKeyboard"]) + extra
        app.launch()
        // The simulator does not turn an unfolded Duo upright: give the app that screen's width (669 of 951 pt) instead.
        // On an iPad that is Split View's width, where it draws the same column.
        if app.windows.firstMatch.frame.width > 800 {
            app.terminate()
            app.launchArguments += ["-forceWidth", "669"]
            app.launch()
        }
        return app
    }

    private func mini(_ app: XCUIApplication, _ number: Int) -> XCUIElement {
        app.buttons.matching(identifier: "mini-agent").matching(NSPredicate(format: "label BEGINSWITH %@", "#\(number),")).firstMatch
    }
    private func chips(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "agent-attachment")
    }
    private func middle(_ e: XCUIElement) -> XCUICoordinate { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)) }

    /// A person's own drag: the finger rests 0.4 s (iOS lifts a card at about 0.3; less is a tap or a scroll), moves at an ordinary speed and lets go on arrival.
    private var rest: Double { Double(ProcessInfo.processInfo.environment["DRAG_REST"] ?? "") ?? 0.4 }
    private func drag(_ card: XCUIElement, to: XCUICoordinate) {
        let hold = Double(ProcessInfo.processInfo.environment["DROP_HOLD"] ?? "") ?? 0.1
        middle(card).press(forDuration: rest, thenDragTo: to, withVelocity: .default, thenHoldForDuration: hold)
    }

    /// One card of every group, onto the messages and onto the box: a chip each.
    private func runMini(dark: Bool, extra: [String] = [], keyboard: Bool = false) throws {
        let app = launchMini(dark: dark, extra: extra, keyboard: keyboard)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        guard mini(app, 244).waitForExistence(timeout: 10) else { throw XCTSkip("no slim column or strip here (the wide split)") }
        sleep(2)
        let field = app.composerField
        if keyboard { field.tap(); XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "the keyboard is up") }
        // The strip shows two cards at a time: each group's card by itself there, a launch each.
        let strip = app.descendants(matching: .any).matching(identifier: "mini-agents-strip").firstMatch.exists
        for (i, n) in [244, 107, 264, 265].enumerated() {
            if strip {
                app.terminate()
                app.launchArguments += ["-conductorOnly", "\(n)"]
                app.launch()
                XCTAssertTrue(mini(app, n).waitForExistence(timeout: 20))
                sleep(2)
                if keyboard { field.tap(); XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "the keyboard is up") }
            }
            // The column: a card behind the keyboard or below the screen is scrolled up first.
            let floor = keyboard ? app.keyboards.firstMatch.frame.minY : app.windows.firstMatch.frame.maxY
            if !strip, !mini(app, n).exists || mini(app, n).frame.maxY > floor { mini(app, 107).swipeUp(); sleep(1) }
            let box = middle(field)
            drag(mini(app, n), to: i % 2 == 0 ? box.withOffset(CGVector(dx: 0, dy: -170)) : box)
            let got = NSPredicate(format: "count == %d", strip ? 1 : i + 1)
            XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: got, evaluatedWith: chips(app))], timeout: 8), .completed,
                           "#\(n) dropped on the \(i % 2 == 0 ? "messages" : "box") is a chip")
        }
        XCTAssertFalse(((field.value as? String) ?? "").contains("agent #"), "nothing written into the field")
        app.terminate()
    }

    func testMiniColumnLight() throws { try runMini(dark: false) }
    func testMiniColumnDarkMidTurnWithAnOpenQuestion() throws { try runMini(dark: true, extra: ["-conductorStreaming", "-conductorOpenAsk"]) }
    func testMiniColumnKeyboardUp() throws { try runMini(dark: true, keyboard: true) }

    /// The drag takes nothing from the card: a flick still scrolls, a tap still opens, and a card let go where it came from attaches nothing.
    func testMiniCardStillTapsAndScrolls() throws {
        let app = launchMini(dark: true)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        let first = mini(app, 244)
        guard first.waitForExistence(timeout: 10) else { throw XCTSkip("no slim column or strip here") }
        sleep(2)
        let strip = app.descendants(matching: .any).matching(identifier: "mini-agents-strip").firstMatch.exists
        // Put down on the cards again: nothing attached.
        let near = middle(first).withOffset(strip ? CGVector(dx: 60, dy: 0) : CGVector(dx: 0, dy: 120))
        middle(first).press(forDuration: rest, thenDragTo: near, withVelocity: .default, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertEqual(chips(app).count, 0, "let go on the cards, nothing is attached")
        XCTAssertTrue(first.exists, "and no agent opened")
        // A flick scrolls the cards (when there are more than fit).
        let before = first.frame
        let last = mini(app, 262)
        if !last.exists || !last.isHittable {
            if strip { mini(app, 107).swipeLeft() } else { mini(app, 107).swipeUp() }
            XCTAssertTrue(!first.exists || !first.isHittable || (strip ? first.frame.minX < before.minX - 20 : first.frame.minY < before.minY - 20), "a flick scrolls the cards")
            XCTAssertEqual(chips(app).count, 0, "and drags nothing")
        }
        app.terminate()

        // A tap opens the agent (the default harness: its agents have chats to open).
        app.launchArguments.removeAll { $0 == "-conductorLater" }
        app.launch()
        let agent = app.buttons.matching(identifier: "mini-agent").matching(NSPredicate(format: "label CONTAINS %@", "Darken the footer")).firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 20))
        sleep(2)
        agent.tap()
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: agent)], timeout: 8), .completed, "a tap opens the agent")
        app.terminate()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("agent-drop-\(name).png"))
    }
}
