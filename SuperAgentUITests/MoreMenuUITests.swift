import XCTest

/// Every ⋯ opens its menu (2026-12-21, the person: "3 dot menu on ios does nothing on duo when upfold"). Two columns
/// (an iPad, an unfolded iPhone Duo): the open Conductor's card in the sidebar shows ⋯; under the card's own tap it
/// opened the Conductor again (and put the sidebar away) instead of its menu. The chat's ⋯ in the bar too.
/// `SHOTS_DIR` keeps the screenshots, light and dark.
@MainActor
final class MoreMenuUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func launch(dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.appearance = dark ? .dark : .light
        if isPad { XCUIDevice.shared.orientation = .landscapeLeft }
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "projects", "-sidebar.mode", "projects",
                               "-sidebar.conductorOpen", "YES", "-draft:cm", "", "-restore.chatId", ""]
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
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("more-\(name).png"))
    }

    /// The card's ⋯, by its label: the list row's identifier (`conductor-row`) replaces the button's own.
    private func cardMore(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'More for ' AND label ENDSWITH 'Conductor'")).firstMatch
    }

    private func showSidebar(_ app: XCUIApplication) {
        // The button toggles: only when the card is not on screen, or it would put the sidebar away.
        let more = cardMore(app)
        if more.waitForExistence(timeout: 4), more.frame.minX >= 0 { return }
        let b = app.buttons.matching(NSPredicate(format: "identifier == 'ToggleSidebar' OR label CONTAINS[c] 'sidebar'")).firstMatch
        if b.exists, b.isHittable { b.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.04)).tap() }
    }

    func testSidebarConductorCardMoreOpensItsMenu() throws {
        let wide = launch(dark: false).windows.firstMatch.frame.width >= 700
        XCUIApplication().terminate()
        guard wide else { throw XCTSkip("two columns only: the card's ⋯ shows on the open Conductor beside the sidebar") }
        for dark in [false, true] {
            let app = launch(dark: dark)
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            row.tapConductorRow()
            XCTAssertTrue(app.composerField.waitForExistence(timeout: 15), "the Conductor is open")
            showSidebar(app)
            let more = cardMore(app)
            XCTAssertTrue(more.waitForExistence(timeout: 5), "the open Conductor's card shows ⋯")
            more.tap()
            let item = app.buttons["Open Conductor"].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5), "⋯ opens the card's menu")
            shot(app, "sidebar-card-\(dark ? "dark" : "light")")
            item.tap()
            app.terminate()
        }
    }

    func testChatMoreOpensItsMenu() {
        for dark in [false, true] {
            let app = launch(dark: dark)
            let row = any(app, "conductor-row")
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            row.tapConductorRow()
            XCTAssertTrue(app.composerField.waitForExistence(timeout: 15), "the Conductor is open")
            let more = app.buttons["chat-more"].firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 8))
            more.tap()
            XCTAssertTrue(app.buttons["Show the page"].firstMatch.waitForExistence(timeout: 5), "⋯ opens the chat's menu (not the sidebar's own New chat)")
            shot(app, "chat-\(dark ? "dark" : "light")")
            app.terminate()
        }
    }
}
