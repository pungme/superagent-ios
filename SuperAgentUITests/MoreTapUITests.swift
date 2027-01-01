import XCTest

/// A finger on every ⋯ of the wide screen (2026-12-25, an unfolded iPhone Duo with the sidebar open: "3 dot menu still
/// not working"). These tap points on the glass, never an accessibility element: an element's own tap goes to its
/// activation point and passed while the finger's tap did nothing.
@MainActor
final class MoreTapUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private static let quiet: [String] = ["-conductorMany", "-longTranscript"]
    private static let live: [String] = quiet + ["-conductorChurn", "-conductorPollFast", "-streamReply", "-withAskMulti"]

    private func launch(_ extra: [String], dark: Bool = false, chat: String = "cm") -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects", "-sidebar.mode", "projects",
                               "-sidebar.conductorOpen", "YES", "-draft:cm", "", "-restore.chatId", "", "-openChat", chat, "-noKeyboard"] + extra
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] { app.launchEnvironment["TOUCH_PROBE_DIR"] = dir }
        app.launch()
        return app
    }

    private func cardMore(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More for ' AND label ENDSWITH 'Conductor'")).firstMatch
    }

    private func at(_ app: XCUIApplication, _ p: CGPoint) -> XCUICoordinate {
        // From the window: an unfolded Duo's app frame is portrait while its window is landscape.
        app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y))
    }

    private func showSidebar(_ app: XCUIApplication) {
        let more = cardMore(app)
        if more.waitForExistence(timeout: 4), more.frame.minX >= 0 { return }
        let b = app.buttons.matching(NSPredicate(format: "identifier == 'ToggleSidebar' OR label CONTAINS[c] 'sidebar'")).firstMatch
        if b.exists { at(app, CGPoint(x: b.frame.midX, y: b.frame.midY)).tap() }
        sleep(2)
    }

    /// Tap each point; the menu opens and is still there after two seconds of updates.
    private func check(_ app: XCUIApplication, _ name: String, around c: CGPoint, reach: CGFloat, item: String, all: Bool = true) {
        let points: [(String, CGFloat, CGFloat)] = [("centre", 0, 0), ("left", -reach, 0), ("right", reach, 0),
                                                    ("top", 0, -reach), ("bottom", 0, reach)]
        probe(name, points.map { ($0.0, CGPoint(x: c.x + $0.1, y: c.y + $0.2)) })
        var dead: [String] = []
        // While the app never rests every step of a UI test waits a minute for it: two points are enough there.
        for (at_, dx, dy) in all ? points : Array(points.prefix(2)) {
            let p = CGPoint(x: c.x + dx, y: c.y + dy)
            clearTouches()
            at(app, p).tap()
            let entry = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", item, item + ",")).firstMatch
            let opened = entry.waitForExistence(timeout: 3)
            if opened { sleep(2) }
            let stayed = opened && entry.exists
            print("MORETAP \(name) \(at_) aimed \(Int(p.x)),\(Int(p.y)) landed \(touches()) opened=\(opened) stayed=\(stayed)")
            if !stayed { dead.append(at_ + (opened ? " (closed by itself)" : "")) }
            if at_ == "centre" || entry.exists || !opened { shot("\(name)-\(at_)") }
            if entry.exists {
                // Closed by a tap beside it, clear of the keyboard and of every button.
                let w = app.windows.firstMatch.frame
                at(app, CGPoint(x: w.width * 0.45, y: app.keyboards.firstMatch.exists ? w.height * 0.07 : w.height * 0.9)).tap()
                _ = entry.waitForNonExistence(timeout: 3)
            }
        }
        XCTAssertEqual(dead, [], "\(name): a finger there opens nothing")
    }

    /// Which view the app itself gives each point to.
    private func probe(_ name: String, _ points: [(String, CGPoint)]) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? FileManager.default.removeItem(atPath: dir + "/answer")
        try? points.map { "\($0.1.x) \($0.1.y)" }.joined(separator: "\n").write(toFile: dir + "/ask", atomically: true, encoding: .utf8)
        for _ in 0..<20 {
            usleep(200_000)
            guard let a = try? String(contentsOfFile: dir + "/answer", encoding: .utf8) else { continue }
            for (p, line) in zip(points, a.split(separator: "\n")) { print("MORETAP probe \(name) \(p.0) \(p.1): \(line)") }
            return
        }
        print("MORETAP probe \(name): no answer")
    }

    private func clearTouches() {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? FileManager.default.removeItem(atPath: dir + "/touches")
    }

    private func touches() -> String {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return "?" }
        return ((try? String(contentsOfFile: dir + "/touches", encoding: .utf8)) ?? "NOWHERE").replacingOccurrences(of: "\n", with: ";")
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        // On the unfolded Duo this picture is black: the script beside the test photographs that screen.
        let now = dir + "/\(name).now"
        FileManager.default.createFile(atPath: now, contents: nil)
        for _ in 0..<15 where FileManager.default.fileExists(atPath: now) { usleep(200_000) }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func dump(_ app: XCUIApplication) {
        for b in app.buttons.allElementsBoundByIndex.prefix(40) {
            print("MORETAP button '\(b.label)' id='\(b.identifier)' \(b.frame)")
        }
    }

    private func three(_ app: XCUIApplication, _ when: String, all: Bool = true) throws {
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15), "the Conductor is open")
        print("MORETAP app \(app.frame) window \(app.windows.firstMatch.frame)"); try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two columns only")
        showSidebar(app)
        if all { dump(app) }
        print("MORETAP app \(app.frame) window \(app.windows.firstMatch.frame)")
        shot("\(when)-screen")
        let chat = app.buttons["chat-more"].firstMatch
        XCTAssertTrue(chat.exists)
        check(app, "\(when)-chat", around: CGPoint(x: chat.frame.midX, y: chat.frame.midY), reach: min(14, chat.frame.width / 2 - 2), item: "Show the page", all: all)
        let card = cardMore(app)
        XCTAssertTrue(card.exists, "the open Conductor's card shows ⋯")
        check(app, "\(when)-card", around: CGPoint(x: card.frame.midX, y: card.frame.midY), reach: 14, item: "Open Conductor", all: all)
    }

    /// The top of the sidebar with all it holds on the person's phone (the Mac's battery beside Live, workspaces): the
    /// system folded gear and new chat into a ⋯ of its own there.
    func testSidebarBarHoldsItsButtons() throws { try sidebarBar([], folded: false) }
    func testNarrowestSidebarBarHoldsItsButtons() throws { try sidebarBar([], folded: false, narrow: true) }
    /// Should iOS fold them anyway: its ⋯ opens, with both in it.
    func testFoldedSidebarBarOpens() throws { try sidebarBar(["-crowdedBar"], folded: true) }

    private func sidebarBar(_ extra: [String], folded: Bool, narrow: Bool = false) throws {
        let app = launch(Self.quiet + ["-withBattery", "-withSpaces"] + extra)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two columns only")
        showSidebar(app)
        if narrow {
            // As narrow as a person can drag it (280).
            at(app, CGPoint(x: 320, y: 400)).press(forDuration: 0.3, thenDragTo: at(app, CGPoint(x: 240, y: 400)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
        shot("bar\(narrow ? "-narrow" : "")\(extra.joined())-screen")
        for b in app.buttons.allElementsBoundByIndex.prefix(24) where b.frame.midX < 320 && b.frame.midY < 90 {
            print("MORETAP bar '\(b.label)' id='\(b.identifier)' \(b.frame)")
        }
        let gear = app.navigationBars.buttons["Settings"].firstMatch
        let ours = app.buttons["sidebar-more"].firstMatch
        if ours.exists {
            // Beside the search the gear and New chat share a ⋯ of ours (2027-01-01): a finger on it finds both.
            check(app, "bar-more", around: CGPoint(x: ours.frame.midX, y: ours.frame.midY), reach: 14, item: "Settings")
            return
        }
        if !folded { XCTAssertTrue(gear.exists && gear.frame.width > 20, "the gear is in the sidebar's bar, not folded into ⋯") }
        if !gear.exists {
            let dots = app.buttons.matching(NSPredicate(format: "label == 'More' AND identifier != 'chat-more'")).firstMatch
            if dots.exists { check(app, "bar-dots", around: CGPoint(x: dots.frame.midX, y: dots.frame.midY), reach: 14, item: "Settings") }
            return
        }
        clearTouches()
        at(app, CGPoint(x: gear.frame.midX, y: gear.frame.midY)).tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5), "a finger on the gear opens Settings")
        shot("bar-settings")
    }

    /// Every other ⋯ of the wide screen: the agents panel's own (beside the phone's clock), a group's, an open agent's,
    /// an ordinary chat's.
    func testAgentsPanelDots() throws {
        let app = launch(Self.quiet + ["-withBattery", "-withSpaces"])
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two columns only")
        showSidebar(app)
        try dots(app, "conductor-settings-menu", "agents-header", item: "Confirm")
    }

    func testAgentsPanelDotsWithoutSidebar() throws {
        let app = launch(Self.quiet)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "beside the chat only")
        try dots(app, "conductor-settings-menu", "agents-header-wide", item: "Confirm")
    }

    /// A chat of an ordinary project, sidebar open beside it.
    func testOrdinaryChatDots() throws {
        let app = launch([], chat: "c2")
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        try dots(app, "chat-more", "plain-chat", item: "Show the page")
    }

    /// An agent open in the right pane (c1 is one of landing-page's), sidebar open: its own ⋯, the rightmost.
    func testOpenAgentDots() throws {
        let app = launch(Self.quiet, chat: "c1")
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two columns only")
        showSidebar(app)
        let more = app.buttons.matching(identifier: "chat-more").allElementsBoundByIndex.max { $0.frame.midX < $1.frame.midX }!
        shot("agent-pane-screen")
        check(app, "agent-pane", around: CGPoint(x: more.frame.midX, y: more.frame.midY), reach: 14, item: "Show the page")
    }

    func testMeasureClockColumn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MEASURE"] != nil, "a measurement, by hand")
        let app = launch(Self.quiet)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        showSidebar(app)
        for y in stride(from: 90, through: 150, by: 10) {
            var line = ""
            for x in [870, 880, 890, 905, 920, 930, 940] {
                clearTouches(); at(app, CGPoint(x: x, y: y)).tap(); usleep(150_000)
                line += touches() == "NOWHERE" ? " \(x):-" : " \(x):ok"
            }
            print("MORETAP column y=\(y)\(line)")
        }
    }

    private func dots(_ app: XCUIApplication, _ id: String, _ name: String, item: String, all: Bool = true) throws {
        let b = app.buttons[id].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 8), "\(name): ⋯ is on screen")
        print("MORETAP \(name) frame \(b.frame) window \(app.windows.firstMatch.frame)")
        shot("\(name)-screen")
        check(app, name, around: CGPoint(x: b.frame.midX, y: b.frame.midY),
              reach: min(14, b.frame.width / 2 - 2), item: item, all: all)
    }

    /// Outside a system bar ⋯ is as big as a finger: at 18 pt, on 408, its own tap at the exact centre still passed.
    func testChatDotsAreFingerSized() throws {
        let app = launch(Self.quiet)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        try XCTSkipUnless(!isPad && app.windows.firstMatch.frame.width >= 700, "an unfolded phone")
        let f = app.buttons["chat-more"].firstMatch.frame
        XCTAssertGreaterThanOrEqual(min(f.width, f.height), 43.5, "⋯ is \(f.size)")
    }

    /// The person's screen: a card you can tap has scrolled under the chat's ⋯.
    func testCardUnderTheDots() throws {
        let app = launch(Self.quiet)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        print("MORETAP app \(app.frame) window \(app.windows.firstMatch.frame)"); try XCTSkipUnless(app.windows.firstMatch.frame.width >= 700, "two columns only")
        let chat = app.buttons["chat-more"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 8))
        let c = CGPoint(x: chat.frame.midX, y: chat.frame.midY)
        // Up through the messages, held at the end, so nothing glides past.
        let from = CGPoint(x: c.x - 200, y: app.windows.firstMatch.frame.height * 0.75)
        at(app, from).press(forDuration: 0.05, thenDragTo: at(app, CGPoint(x: from.x, y: from.y - app.windows.firstMatch.frame.height * 0.35)),
                            withVelocity: .slow, thenHoldForDuration: 0.4)
        shot("card-under-screen")
        check(app, "card-under-chat", around: c, reach: 14, item: "Show the page")
    }

    /// Any screen, any device: the Conductor chat's ⋯, wherever it stands (a folded Duo, an iPhone, an iPad's bar).
    func testConductorChatDots() throws {
        let app = launch(Self.quiet)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        try dots(app, "chat-more", "conductor-chat", item: "Show the page")
    }

    /// With the message box in use.
    func testDotsWhileTyping() throws {
        let app = launch(Self.quiet)
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        app.composerField.tap()
        app.composerField.typeText("half a thought")
        print("MORETAP keyboard \(app.keyboards.firstMatch.exists)")
        try dots(app, "chat-more", "typing", item: "Show the page")
    }

    /// Folded and unfolded again while the app runs (by hand beside the test: `FOLD=1`).
    func testAfterFolding() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FOLD"] != nil, "someone folds the phone during it")
        let app = launch(Self.quiet + ["-withBattery", "-withSpaces"])
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 15))
        func wait(_ wide: Bool) -> Bool {
            for _ in 0..<90 { if (app.windows.firstMatch.frame.width >= 700) == wide { return true }; sleep(1) }
            return false
        }
        print("MORETAP FOLD NOW"); XCTAssertTrue(wait(false), "folded"); sleep(2)
        try dots(app, "chat-more", "after-fold", item: "Show the page")
        print("MORETAP UNFOLD NOW"); XCTAssertTrue(wait(true), "unfolded"); sleep(2)
        try dots(app, "chat-more", "after-unfold", item: "Show the page")
    }

    func testDark() throws {
        let app = launch(Self.quiet + ["-withBattery", "-withSpaces"], dark: true)
        try three(app, "dark", all: false)
        try dots(app, "conductor-settings-menu", "dark-agents-header", item: "Confirm", all: false)
    }
    func testQuiet() throws { try three(launch(Self.quiet), "quiet") }
    func testLive() throws { try three(launch(Self.live + ["-withBattery", "-withSpaces"]), "live", all: false) }
}
