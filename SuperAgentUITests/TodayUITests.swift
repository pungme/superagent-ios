import XCTest

/// The Today tab in the Conductor's model (2026-12-03), on the Mac's real agents (`CONDUCTOR_STATES` = a JSON
/// file of real agents, the desktop's e2e/today-real.spec.ts TODAY_DUMP). Pictures: light and dark, portrait and
/// landscape, into `SHOTS_DIR` named by `TODAY_TAG` (before / after). Every agent row lies inside the screen, and
/// a row opens its agent (no dead ends).
@MainActor
final class TodayUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let picture = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: picture)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    /// Today's agent rows. In a section with a name of its own ("today-needs-you") they answer to that one.
    private func agentRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier IN %@", ["today-agent", "today-needs-you", "today-moving", "today-landed"]))
    }

    func testTodayOnRealAgents() throws {
        let real = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        let tag = env["TODAY_TAG"] ?? "after"
        let device = env["TODAY_DEVICE"] ?? (UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone")
        let orientations: [(String, UIDeviceOrientation)] = UIDevice.current.userInterfaceIdiom == .pad
            ? [("portrait", .portrait), ("landscape", .landscapeLeft)]
            : env["TODAY_LANDSCAPE"] != nil ? [("landscape", .landscapeLeft)] : [("portrait", .portrait)]
        for (oname, orientation) in orientations {
            // The simulator's own appearance (`simctl ui … appearance`, TODAY_MODE) when set: some devices ignore
            // the launch argument.
            let modes: [Bool] = env["TODAY_MODE"].map { [$0 == "dark"] } ?? [false, true]
            let viaDevice = env["TODAY_MODE"] != nil
            for dark in modes {
                XCUIDevice.shared.orientation = orientation
                let app = XCUIApplication()
                app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "activity"]
                    + (dark && !viaDevice ? ["-AppleInterfaceStyle", "Dark"] : [])
                app.launchEnvironment["CONDUCTOR_STATES"] = real
                app.launch()
                // Turn after the launch too: a device turned before it can hand back a half-turned picture.
                XCUIDevice.shared.orientation = orientation
                Thread.sleep(forTimeInterval: 2)
                let mode = dark ? "dark" : "light"
                let name = "ios-today-\(tag)-\(device)-\(oname)-\(mode)"
                // The old Today has no agent rows: wait for the screen itself, then a moment for the agents.
                XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 20))
                _ = agentRows(app).firstMatch.waitForExistence(timeout: 12)
                Thread.sleep(forTimeInterval: 1.5)
                shot(app, name)

                if tag != "before" {
                    // Every agent row lies inside the screen, however far down.
                    let screen = app.frame
                    let rows = agentRows(app)
                    XCTAssertGreaterThan(rows.count, 0, "Today lists the agents")
                    for i in 0..<rows.count {
                        let f = rows.element(boundBy: i).frame
                        if f.height < 2 { continue }
                        XCTAssertGreaterThanOrEqual(f.minX, -0.5, "row \(i) inside the screen")
                        XCTAssertLessThanOrEqual(f.maxX, screen.width + 0.5, "row \(i) inside the screen")
                    }
                }
                // Further down: Moving (running agents, long titles) and Landed today.
                let moving = app.staticTexts["Moving"].firstMatch
                for _ in 0..<8 where !(moving.exists && moving.isHittable && moving.frame.minY < app.frame.height * 0.5) { app.swipeUp() }
                if tag != "before" { shot(app, name + "-moving") }
                if env["TODAY_PAGES"] != nil {
                    // And the whole way down, for the calendar, the to-dos and the recent chats.
                    for page in 1...4 {
                        app.swipeUp(velocity: .slow)
                        Thread.sleep(forTimeInterval: 0.8)
                        shot(app, name + "-page\(page)")
                    }
                }

                if tag != "before", !dark, oname == "portrait" {
                    // A row opens its agent: Today's own headline leaves the screen.
                    let first = agentRows(app).firstMatch
                    for _ in 0..<6 where !first.isHittable { app.swipeDown() }
                    if first.isHittable {
                        first.tap()
                        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "today-headline").firstMatch.waitForNonExistence(timeout: 8),
                                      "tapping an agent opens it")
                    }
                }
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: Today beside the app's other pages (2026-12-27: "This page on ios doesnt feel like the whole app at all")

    /// Made-up agents shaped like a real day: many projects, 31 waiting, long titles.
    private func busyDay() throws -> String {
        let now = Date().timeIntervalSince1970 * 1000
        var out: [String: [[String: Any]]] = [:]
        var n = 100
        func add(_ project: String, _ title: String, _ status: String, _ state: String, _ more: [String: Any] = [:]) {
            n += 1
            let a: [String: Any] = ["chatId": "x\(n)", "title": title, "ticket": n, "status": status, "state": state, "icon": "bug",
                                    "summary": "Paused until the release is out.", "updatedAt": now - Double(n - 100) * 1000, "messages": 3]
            out[project, default: []].append(a.merging(more) { $1 })
        }
        let projects = ["w-site", "w-api", "w-film-projects", "w-supercut", "w-opencrew", "w-levantto"]
        for p in projects { out[p] = [] }
        for i in 0..<2 {
            add(projects[4 + i], "Checkout totals rounded differently on the invoice PDF and the confirmation mail", "needs-you", "needs-you",
                ["ask": ["question": "May I put them live?", "multiple": false, "options": [["label": "Yes"], ["label": "No"]]] as [String: Any]])
        }
        for i in 0..<3 { add(projects[i], "Playhead freeze and backstep while the proxy is written", "working", "working") }
        for i in 0..<31 { add(projects[i % 6], "Rename scripts while open \(i)", "idle", "waiting") }
        for i in 0..<8 { add(projects[i % 6], "Landed work \(i)", "idle", "done") }
        return try write(out)
    }

    private func write(_ states: [String: [[String: Any]]]) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("today-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: states).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url.path
    }

    private func today(_ states: String, _ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-withBattery", "-tab", "activity"] + args
        app.launchEnvironment["CONDUCTOR_STATES"] = states
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 20))
        return app
    }

    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    /// One left edge for the line, the projects, the headings and the cards; the line is one line; cards stand close
    /// together and under their heading; the mic sits inside the message box.
    func testTodayLinesUp() throws {
        let app = today(try busyDay())
        let row = agentRows(app).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        let line = any(app, "today-headline"), chip = any(app, "today-conductor"), heading = app.staticTexts["Needs you"].firstMatch
        XCTAssertTrue(line.exists, "the day's line")
        // (The list reports a card as its whole row, so the cards' own edge is checked on the pictures.)
        for (what, e) in [("the first project", chip), ("the heading", heading)] {
            XCTAssertTrue(e.exists, what)
            XCTAssertEqual(e.frame.minX, 16, accuracy: 1.5, "\(what) starts at the page's margin")
        }
        XCTAssertLessThan(line.frame.height, 24, "the day is one line")
        XCTAssertTrue(line.label.contains("31 waiting") && line.label.contains("8 landed today"), "VoiceOver hears all of it: \(line.label)")
        XCTAssertLessThan(row.frame.minY - heading.frame.maxY, 24, "a heading stands close to its cards")
        let second = agentRows(app).element(boundBy: 1)
        XCTAssertLessThan(second.frame.minY - row.frame.maxY, 8, "cards stand close, as in Projects")
        let mic = any(app, "field-mic"), field = any(app, "today-ask"), send = app.buttons.matching(NSPredicate(format: "label == %@", "Send")).firstMatch
        XCTAssertGreaterThanOrEqual(mic.frame.minX, field.frame.minX)
        XCTAssertLessThan(mic.frame.maxX, send.frame.minX, "the mic is in the box, before Send")
        XCTAssertFalse(send.isEnabled, "nothing to send yet")
        shot(app, "today-lines-up")
    }

    /// What Today does is all still there: a project's Conductor, show all, asking a question.
    func testTodayStillDoesItsWork() throws {
        let app = today(try busyDay())
        XCTAssertTrue(agentRows(app).firstMatch.waitForExistence(timeout: 12))
        // 34 agents and the chat that is working: the heading's number.
        let all = app.buttons["Show all 35"].firstMatch
        for _ in 0..<8 where !all.isHittable { app.swipeUp(velocity: .slow) }
        // The working chat is one of the section's cards, and the button closes the section.
        let chat = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Tighten the hero copy")).firstMatch
        XCTAssertTrue(chat.exists, "the working chat is in Moving")
        XCTAssertLessThanOrEqual(chat.frame.maxY, all.frame.minY + 1, "Show all comes after the chat")
        all.tap()
        XCTAssertTrue(all.waitForNonExistence(timeout: 5), "all of Moving is listed")

        let field = any(app, "today-ask")
        field.tap()
        field.typeText("What is left today?")
        let send = app.buttons.matching(NSPredicate(format: "label == %@", "Send")).firstMatch
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(any(app, "composer-field").waitForExistence(timeout: 10), "the question opens its chat")
    }

    /// The mic in the box writes what you say into the question (scripted words: a simulator hears nothing).
    func testDictatingAQuestion() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "activity"]
        app.launchEnvironment["DICTATION_TEST_WORDS"] = "What is waiting on a build slot today?"
        app.launch()
        let mic = app.buttons["field-mic"], field = any(app, "today-ask")
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        mic.tap()
        let heard = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS[c] %@", "build slot"), object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [heard], timeout: 25), .completed, "the words land in the box: \(field.value ?? "")")
        mic.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@", "Send")).firstMatch.isEnabled, "and can be sent")
        shot(app, "today-dictated")
    }

    func testAProjectOpensItsConductor() throws {
        let app = today(try busyDay())
        let chip = any(app, "today-conductor")
        XCTAssertTrue(chip.waitForExistence(timeout: 12))
        chip.tap()
        XCTAssertTrue(any(app, "composer-field").waitForExistence(timeout: 10), "a project opens its Conductor")
    }

    func testAnEmptyDaySaysSo() throws {
        let app = today(try write(["w-site": [], "w-api": []]), ["-emptyDay"])
        XCTAssertTrue(app.staticTexts["Nothing needs you right now."].waitForExistence(timeout: 12) || app.staticTexts["Nothing needs you."].exists)
        XCTAssertTrue(app.staticTexts["Nothing on the calendar today."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["No open to-dos in any project."].exists)
        XCTAssertFalse(any(app, "today-headline").exists, "nothing to count, no line")
        shot(app, "today-empty")
    }
}
