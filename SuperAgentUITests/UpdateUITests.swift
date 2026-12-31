import XCTest

/// Settings → Update and the sidebar's notice, against the stand-in Mac (`-macUpdate`, UpdateHarness).
/// `TEST_RUNNER_SHOTS_DIR` keeps a light and a dark picture of each.
@MainActor
final class UpdateUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws { continueAfterFailure = false }
    override func tearDown() async throws { XCUIDevice.shared.appearance = .light }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    private func shot(_ name: String) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SHOTS_DIR"] else { return }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        for (look, a) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
            XCUIDevice.shared.appearance = a
            usleep(900_000)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(device)-\(look)-\(name).png"))
        }
        XCUIDevice.shared.appearance = .light
    }

    private func launch(_ state: String, settings: Bool = true) {
        app.launchArguments = ["-sidebarHarness", "-macUpdate", state, "-tab", "projects"] + (settings ? ["-openSettings"] : [])
        app.launch()
    }

    /// Down to the Update section, under Appearance, Dictation and the paired Macs.
    private func find(_ id: String) -> XCUIElement {
        let e = any(id)
        for _ in 0..<12 where !(e.waitForExistence(timeout: 1.5) && e.isHittable) {
            let c = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            c.press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: 0, dy: -150)), withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(e.exists, id)
        return e
    }

    func testEachStandingOfAnUpdate() {
        for (state, id) in [("upToDate", "update-check"), ("checking", "update-checking"), ("downloading", "update-downloading"),
                            ("ready", "update-install"), ("failed", "update-failed")] {
            launch(state)
            _ = find(id)
            // The last row of the section too, so the picture holds all of it.
            let busy = state == "checking" || state == "downloading"
            if !busy { _ = find("update-check") }
            XCTAssertEqual(any("update-check").exists, !busy, state)
            XCTAssertEqual(any("update-install").exists, state == "ready", state)
            shot("update-\(state)")
        }
    }

    func testCheckingWalksToTheRestart() {
        launch("idle")
        find("update-check").tap()
        XCTAssertTrue(any("update-install").waitForExistence(timeout: 15), "checking, downloading, ready")
        find("update-install").tap()
        XCTAssertTrue(app.alerts.buttons["Restart and update"].waitForExistence(timeout: 5), "asks first")
        app.alerts.buttons["Cancel"].tap()
    }

    func testTheSidebarSaysAnUpdateIsReadyAndLeadsThere() {
        launch("ready", settings: false)
        let row = any("sidebar-update")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shot("sidebar-ready")
        row.tap()
        XCTAssertTrue(any("update-install").waitForExistence(timeout: 8), "straight to the update")
        XCTAssertTrue(any("update-install").isHittable)
    }

    func testTheRestartAsksAndThenWaits() {
        launch("ready")
        find("update-install").tap()
        XCTAssertTrue(app.alerts.buttons["Restart and update"].waitForExistence(timeout: 5), "asks first")
        shot("restart-ask")
        app.alerts.buttons["Restart and update"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Restarting into'")).firstMatch.waitForExistence(timeout: 8))
        shot("restarting")
    }

    func testAnUpdateThatDidNotInstallIsSaid() {
        launch("notInstalled")
        _ = find("update-not-installed")
        _ = find("update-check")
        shot("not-installed")
    }

    /// Settings left on one of its pages: the sidebar's row still shows the update, not that page.
    func testTheSidebarRowLeavesAPageSettingsWasLeftOn() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "the iPad's Settings is a sheet, new each time")
        launch("ready", settings: false)
        app.tabBars.buttons["Settings"].tap()
        find("settings-statistics").tap()
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Projects"].tap()
        any("sidebar-update").tap()
        XCTAssertTrue(any("update-install").waitForExistence(timeout: 8), "the update itself")
        XCTAssertTrue(any("update-install").isHittable)
        XCTAssertFalse(app.navigationBars["Statistics"].exists)
    }

    func testAMacFromBeforeOffersTheRestartAndNoCheck() {
        launch("old")
        _ = find("update-install")
        XCTAssertFalse(any("update-check").exists)
        shot("update-old-mac")
    }

    func testNoNoticeWithoutAWaitingUpdate() {
        launch("upToDate", settings: false)
        XCTAssertTrue(app.buttons["New chat"].waitForExistence(timeout: 10))
        XCTAssertFalse(any("sidebar-update").exists)
    }
}
