import XCTest

/// What waits stands right above the message box of the Conductor's chat, also with the agents list beside it
/// (2027-01-01: "why i dont see the decision in the main conductor here?"). Made-up requests only.
/// Pictures: `TEST_RUNNER_SHOTS_DIR=<folder>`, `TEST_RUNNER_SHOTS_NAME` before each name.
@MainActor
final class DecisionBarUITests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var bars: XCUIElementQuery { app.buttons.matching(identifier: "conductor-needs-line") }
    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func shot(_ name: String) {
        guard let dir = env["SHOTS_DIR"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
    }
    private func open(_ extra: [String], landscape: Bool = true) {
        if pad { XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait }
        app.launchArguments = ["-sidebarHarness", "-diagnostics.askedAt", "99999999999", "-withConductor", "-conductorMac", "-macConductor", "18",
                               "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-openChat", "cm"] + extra
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
    }
    /// One card, above the message box and close to it.
    private func check(_ place: String) {
        XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 12), "\(place): the decision is there")
        sleep(1)
        XCTAssertEqual(bars.count, 1, "\(place): once")
        let bar = bars.firstMatch.frame, box = app.composerField.frame
        XCTAssertLessThanOrEqual(bar.maxY, box.minY + 1, "\(place): above the box")
        XCTAssertLessThan(box.minY - bar.maxY, 60, "\(place): right above it")
        XCTAssertTrue(bars.firstMatch.isHittable, place)
    }

    func testAboveTheMessageBox() {
        open(["-decisions", "-decisionFeed", "-noKeyboard"])
        check("chat")
        XCTAssertTrue(bars.firstMatch.label.hasPrefix("7 need your decision"), bars.firstMatch.label)
        shot("1-chat")
        bars.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "decision-count").firstMatch.waitForExistence(timeout: 8), "it opens the sheet")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "decision-count").firstMatch.label, "Decision 1 of 7")
        sleep(1)
        shot("2-sheet")
        app.buttons["request-close"].firstMatch.tap()
        check("after closing, nothing answered")
        XCTAssertTrue(bars.firstMatch.label.hasPrefix("7 need your decision"), bars.firstMatch.label)
    }

    func testWithTheKeyboardOpen() {
        open(["-decisions", "-decisionFeed"])
        app.composerField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 8))
        sleep(1)
        check("keyboard")
        XCTAssertLessThanOrEqual(app.composerField.frame.maxY, app.keyboards.firstMatch.frame.minY + 1)
        shot("3-keyboard")
    }

    func testNarrow() throws {
        try XCTSkipUnless(pad)
        open(["-decisions", "-decisionFeed", "-noKeyboard"], landscape: false)
        check("portrait")
        shot("4-portrait")
    }

    func testASplitTile() throws {
        try XCTSkipUnless(pad)
        open(["-decisions", "-decisionFeed", "-noKeyboard", "-split", "cm,c1", "-splitLate"])
        sleep(5)
        XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 12))
        sleep(1)
        XCTAssertEqual(bars.count, 1)
        shot("5-split")
    }

    /// The largest text: the card fits its column. Heading and button side by side once made the whole chat wider than it,
    /// cut off on both sides (2027-01-01).
    func testTheLargestTextStaysInItsColumn() {
        for landscape in pad ? [false, true] : [false] {
            open(["-decisions", "-decisionFeed", "-noKeyboard", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], landscape: landscape)
            XCTAssertTrue(bars.firstMatch.waitForExistence(timeout: 12))
            sleep(1)
            let bar = bars.firstMatch.frame, plus = app.buttons["Attach"].firstMatch.frame, send = app.buttons["Send"].firstMatch.frame
            XCTAssertGreaterThanOrEqual(bar.minX, 0)
            XCTAssertEqual(bar.minX, plus.minX, accuracy: 8, "as wide as the message box's row")
            XCTAssertEqual(bar.maxX, send.maxX, accuracy: 12, "as wide as the message box's row")
            XCTAssertLessThanOrEqual(send.maxX, app.frame.maxX)
            shot(landscape ? "6-largest-text-landscape" : "6-largest-text")
        }
    }

    /// A Mac that does not send the whole list: beside the agents the chat stays as it was.
    func testAnOlderMacStaysAsItWas() throws {
        try XCTSkipUnless(pad)
        open(["-decisions", "-noKeyboard"])
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "agent-row").firstMatch.waitForExistence(timeout: 12))
        sleep(4)
        XCTAssertFalse(bars.firstMatch.exists)
    }
}
