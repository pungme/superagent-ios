import XCTest

/// The Mac's own questions on the iPhone and iPad (2026-12-27): close an agent that holds work, delete one, and the
/// clean-up questions. On the harness Mac (MacAskHarness.swift). `SHOTS_DIR` keeps pictures, light and dark.
@MainActor
final class MacAskUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }
    override func tearDown() async throws { XCUIDevice.shared.appearance = .light }

    private func launch(_ more: [String], dark: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects", "-sidebar.mode", "projects",
                               "-sidebar.conductorOpen", "YES", "-draft:cm", ""] + more
        app.launch()
        return app
    }
    private func any(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func shot(_ name: String, dark: Bool = false) {
        usleep(700_000)
        let shot = XCUIScreen.main.screenshot()
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let a = XCTAttachment(screenshot: shot)
        a.name = "\(device)-\(name)-\(dark ? "dark" : "light")"
        a.lifetime = .keepAlways
        add(a)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(a.name!).png"))
    }
    /// The agents list, and the long press on the agent with commits not on main.
    private func menu(_ app: XCUIApplication, _ item: String) {
        let row = any(app, "conductor-row")
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        if UIDevice.current.userInterfaceIdiom != .pad {
            let summary = any(app, "conductor-summary")
            XCTAssertTrue(summary.waitForExistence(timeout: 15))
            summary.tap()
        }
        let card = app.descendants(matching: .any).matching(identifier: "agent-row")
            .containing(NSPredicate(format: "label CONTAINS 'Tighten the hero copy'")).firstMatch
        let list = any(app, "conductor-agents")
        XCTAssertTrue(list.waitForExistence(timeout: 15))
        // The list is lazy, and a card half under the edge takes no long press.
        for _ in 0..<6 where !card.exists || card.frame.minY > app.frame.height * 0.7 { list.swipeUp(velocity: .slow) }
        XCTAssertTrue(card.exists)
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).press(forDuration: 1.2)
        let b = app.buttons[item]
        XCTAssertTrue(b.waitForExistence(timeout: 5), item)
        b.tap()
    }

    func testCloseAnAgentThatHoldsWork() {
        for dark in [false, true] {
            let app = launch([], dark: dark)
            menu(app, "Close")
            XCTAssertTrue(any(app, "mac-ask-title").waitForExistence(timeout: 8))
            XCTAssertTrue(any(app, "mac-ask-text").label.contains("not on main yet"))
            shot("macClose", dark: dark)
            app.buttons["mac-ask-close"].tap()
            XCTAssertTrue(app.staticTexts["Closed. Its folder and branch are still there."].waitForExistence(timeout: 5))
        }
    }

    func testDeleteAnAgentAndAMergeThatFails() {
        for dark in [false, true] {
            let app = launch([], dark: dark)
            menu(app, "Delete agent…")
            XCTAssertTrue(app.buttons["mac-ask-merge"].waitForExistence(timeout: 8))
            shot("macDelete", dark: dark)
            app.buttons["mac-ask-merge"].tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'conflict with main'")).firstMatch.waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["mac-ask-merge"].exists, "the merge that failed is not offered again")
            app.buttons["mac-ask-discard"].tap()
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Deleting WD-284'")).firstMatch.waitForExistence(timeout: 5))
        }
    }

    func testTheCleanUpQuestion() {
        for dark in [false, true] {
            let app = launch(["-macAskCleanup"], dark: dark)
            let bar = any(app, "mac-ask-bar")
            XCTAssertTrue(bar.waitForExistence(timeout: 15), "it waits in a bar, in nobody's way")
            shot("macBar", dark: dark)
            bar.tap()
            let go = app.buttons["mac-ask-go"]
            XCTAssertTrue(go.waitForExistence(timeout: 5))
            XCTAssertFalse(go.isEnabled, "nothing ticked, nothing to delete")
            app.buttons["mac-ask-item-cache:gradle"].tap()
            app.buttons["mac-ask-item-xcode:18.4"].tap()
            XCTAssertTrue(go.isEnabled)
            XCTAssertTrue(go.label.contains("(2)"))
            shot("macCleanup", dark: dark)
            go.tap()
            XCTAssertTrue(app.staticTexts["You said yes: freed 21.4 GB of disk."].waitForExistence(timeout: 5))
            XCTAssertFalse(bar.exists)
        }
    }

    func testOldAgentsAndTheFirstQuestion() {
        for dark in [false, true] {
            var app = launch(["-macAskOld", "-macAskSheet"], dark: dark)
            XCTAssertTrue(app.buttons["mac-ask-now"].waitForExistence(timeout: 15))
            shot("macOldAgents", dark: dark)
            app.buttons["mac-ask-keep"].tap()
            XCTAssertTrue(app.buttons["mac-ask-now"].waitForNonExistence(timeout: 5))
            XCTAssertFalse(any(app, "mac-ask-bar").exists)
            app.terminate()
            app = launch(["-macAskChoose", "-macAskSheet"], dark: dark)
            XCTAssertTrue(app.buttons["mac-ask-later"].firstMatch.waitForExistence(timeout: 15))
            shot("macChoose", dark: dark)
        }
    }

    func testAnsweredOnTheMacItGoesAway() {
        let app = launch(["-macAskCleanup", "-macAskSheet", "-macAskAnswered"])
        XCTAssertTrue(app.buttons["mac-ask-go"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["mac-ask-go"].waitForNonExistence(timeout: 10))
    }
}
