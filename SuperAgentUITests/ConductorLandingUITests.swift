import XCTest

/// Opening a Conductor lands on the Conductor's own view (2026-12-11): Main's chat with its agents — beside it on a
/// wide iPad, in the bar on a phone or a narrow iPad — from every way in (the sidebar row, a notification, a
/// notification over a split, a relaunch, search / ⌘K), never a plain chat or whatever was open before.
/// iPhone and iPad; iPad portrait by default, `BACKNAV_LANDSCAPE=1` for landscape. `-conductorMany`: many agents.
@MainActor
final class ConductorLandingUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var landscape: Bool { ProcessInfo.processInfo.environment["BACKNAV_LANDSCAPE"] != nil }

    private func launch(_ extra: [String] = [], tab: String = "projects", dark: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        if isPad { XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait }
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMany", "-tab", tab, "-sidebar.mode", "projects",
                               "-draft:cm", ""] + (extra.contains("-restore.chatId") ? [] : ["-restore.chatId", ""]) + extra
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
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("landing-\(device)-\(name).png"))
    }

    /// The Conductor's own view is on screen: Main's chat (message box) and its agents. Wide iPad: the agents list is
    /// beside the chat. Phone / narrow iPad: the bar's project-and-agents title is there, and the agents list opens from it.
    private func assertLanded(_ app: XCUIApplication, _ why: String) {
        if !app.composerField.waitForExistence(timeout: 15) { shot(app, "missing") }
        XCTAssertTrue(app.composerField.exists, "\(why): Main's chat is open")
        if isPad {
            XCTAssertTrue(any(app, "conductor-agents").waitForExistence(timeout: 15), "\(why): the agents list is beside Main's chat")
            XCTAssertFalse(any(app, "conductor-summary").exists, "\(why): not the plain, pushed chat")
        } else {
            let title = any(app, "conductor-summary")
            if !title.waitForExistence(timeout: 15) { shot(app, "missing-title") }
            XCTAssertTrue(title.exists, "\(why): Main's bar names the project and its agents")
        }
        XCTAssertFalse(app.buttons["All agents"].exists, "\(why): not inside an agent")
    }

    private func landed(_ app: XCUIApplication, _ why: String, _ name: String) {
        assertLanded(app, why)
        shot(app, name)
    }

    func testSidebarRow() {
        for dark in [false, true] {
            let app = launch(dark: dark)
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            row.tapConductorRow()
            landed(app, "the sidebar row", "row-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    func testNotification() {
        for dark in [false, true] {
            let app = launch(["-openChat", "cm"], dark: dark)
            landed(app, "a notification", "notification-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    /// A split of two plain chats is on screen when the notification arrives: the Conductor replaces it.
    func testNotificationOverASplit() throws {
        try XCTSkipUnless(isPad, "a split is an iPad's")
        for dark in [false, true] {
            let app = launch(["-splitTileIds", "c2,c3", "-openChat", "cm"], dark: dark)
            landed(app, "a notification over a split", "notification-over-split-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    /// A relaunch puts the Conductor back as its own view.
    func testRelaunch() {
        for dark in [false, true] {
            let app = launch(["-restore.chatId", "cm", "-hang.running", "NO"], dark: dark)
            landed(app, "a relaunch", "relaunch-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }

    /// Search (phone) or ⌘K's palette (iPad): the Conductor hit.
    func testSearchHit() {
        let app = launch(isPad ? ["-palette"] : [], tab: isPad ? "projects" : "search")
        let field = isPad ? app.textFields.firstMatch : app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Conductor")
        let row = app.descendants(matching: .any).matching(identifier: "palette-row")
            .containing(NSPredicate(format: "label CONTAINS 'Conductor'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "a Conductor hit is listed")
        row.tap()
        landed(app, "a search hit", "search")
    }
}
