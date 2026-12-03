import XCTest

/// Remove Conductor on the phone (2026-12-01, "how do i delete conductor?"): long-press a Conductor row → Remove
/// Conductor…, the sheet names the project and says what stops and stays, Remove takes the row away with an Undo
/// line, and Undo brings it back. Swipe left offers the same. On the harness Mac; `SHOTS_DIR` keeps the pictures.
@MainActor
final class RemoveConductorUITests: XCTestCase {
    private func launch(dark: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
            + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
        // Real agents (desktop e2e conductor-remove-real.spec.ts REMOVE_DUMP), so the sheet lists real ones.
        if let real = ProcessInfo.processInfo.environment["CONDUCTOR_STATES"] { app.launchEnvironment["CONDUCTOR_STATES"] = real }
        app.launch()
        return app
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

    private func rows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "conductor-row")
    }

    func testRemoveFromTheListThenUndo() {
        // The app follows the device's appearance: set it from the Mac (`simctl ui <udid> appearance dark`)
        // and pass REMOVE_MODE=dark (or light) to name the pictures; without it both passes run as the device is.
        let mode = ProcessInfo.processInfo.environment["REMOVE_MODE"]
        let passes: [Bool] = mode == "dark" ? [true] : mode == "light" ? [false] : [false, true]
        for dark in passes {
            let look = dark ? "dark" : "light"
            let app = launch(dark: dark)
            let row = rows(app).firstMatch
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10), "a Conductor row is listed")
            let before = rows(app).count
            XCTAssertEqual(before, 2)

            // Long-press → Remove Conductor…
            row.press(forDuration: 1.0)
            let menuItem = app.buttons["Remove Conductor…"]
            XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "the row's menu offers Remove Conductor…")
            shot(app, "phone-remove-menu-\(look)")
            menuItem.tap()

            // The sheet: the project, what stops, what stays.
            let title = app.staticTexts["Remove the Conductor from landing-page?"]
            XCTAssertTrue(title.waitForExistence(timeout: 5), "the sheet names the project")
            XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "and all its chats stay")).firstMatch.exists)
            if ProcessInfo.processInfo.environment["CONDUCTOR_STATES"] != nil {
                let running = app.descendants(matching: .any).matching(identifier: "remove-conductor-running").firstMatch
                XCTAssertTrue(running.exists, "the real agents that are working are listed")
            }
            shot(app, "phone-remove-sheet-\(look)")

            // Cancel changes nothing.
            app.buttons["remove-conductor-cancel"].tap()
            XCTAssertTrue(title.waitForNonExistence(timeout: 5))
            XCTAssertEqual(rows(app).count, before)

            // Swipe left → Remove opens the same sheet; Remove takes the row away.
            rows(app).firstMatch.swipeLeft()
            let swipeRemove = app.buttons["Remove"]
            XCTAssertTrue(swipeRemove.waitForExistence(timeout: 5), "swipe offers Remove")
            swipeRemove.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            app.buttons["remove-conductor-confirm"].tap()
            let toast = app.descendants(matching: .any).matching(identifier: "remove-conductor-toast").firstMatch
            XCTAssertTrue(toast.waitForExistence(timeout: 5), "an Undo line after removing")
            XCTAssertTrue(app.staticTexts["Removed the Conductor from landing-page"].exists)
            // The row and the Undo line change together; the Undo stays 8 s, so look and tap at once.
            XCTAssertEqual(rows(app).count, before - 1, "the row left the list")
            shot(app, "phone-removed-toast-\(look)")

            // Undo puts it back.
            app.buttons["remove-conductor-undo"].tap()
            let back = NSPredicate(format: "count == %d", before)
            expectation(for: back, evaluatedWith: rows(app))
            waitForExpectations(timeout: 10)
            shot(app, "phone-undone-\(look)")
            app.terminate()
        }
    }

    /// Removing the LAST Conductor turns the section into "Start Conductor": that swap crashed the list
    /// ("invalid number of items in section 0") until the section became one Section with switching rows.
    func testRemovingTheLastConductorLeavesTheStartLine() {
        let look = ProcessInfo.processInfo.environment["REMOVE_MODE"] ?? "light"
        let app = launch(dark: look == "dark")
        XCTAssertTrue(app.reveal(rows(app).firstMatch).waitForExistence(timeout: 10))
        for _ in 0..<2 {
            let row = rows(app).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.press(forDuration: 1.0)
            let item = app.buttons["Remove Conductor…"]
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            item.tap()
            let confirm = app.buttons["remove-conductor-confirm"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            confirm.tap()
            XCTAssertTrue(confirm.waitForNonExistence(timeout: 5))
            sleep(2)
        }
        XCTAssertEqual(app.state, .runningForeground, "the app is still running")
        let start = app.descendants(matching: .any).matching(identifier: "conductor-entry").firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 8), "the section now offers to start a Conductor")
        XCTAssertEqual(rows(app).count, 0)
        shot(app, "phone-none-left-\(look)")
    }
}
