import XCTest

/// Failed reviews after somebody checked their findings (2026-12-26, "then the agent should be able to change it no?"):
/// the card says "problems resolved" or how many are still open, with where it was fixed and who looked. iPhone and iPad.
/// `CONDUCTOR_STATES_DIR` (states-before/half/after.json, from the desktop's check-review-real spec): the same on supercut's
/// real agents, as the Mac sends them, landscape and portrait on an iPad. `SHOTS_DIR` keeps screenshots, with the same cards as they were before any check.
@MainActor
final class ReviewedCardsUITests: XCTestCase {
    private func open(dark: Bool, unchecked: Bool, states: String? = nil, portrait: Bool = false) -> XCUIApplication {
        XCUIDevice.shared.orientation = UIDevice.current.userInterfaceIdiom == .pad && !portrait ? .landscapeLeft : .portrait
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = XCUIApplication()
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorReviewed", "-tab", "projects"]
            + (pad ? ["-conductorMac", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"] : ["-openChat", "cm"])
            + (unchecked ? ["-conductorUnchecked"] : [])
        if let states { app.launchEnvironment["CONDUCTOR_STATES"] = states }
        app.launch()
        if pad {
            let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
            row.tapConductorRow()
        } else {
            let summary = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' agents'")).firstMatch
            if summary.waitForExistence(timeout: 20) { summary.tap() }
        }
        return app
    }

    /// supercut's real cards at each step: red, one of two open, then #281 resolved and #284 with two minor points open.
    func testRealCards() throws {
        let dir = try XCTUnwrap(ProcessInfo.processInfo.environment["CONDUCTOR_STATES_DIR"], "set TEST_RUNNER_CONDUCTOR_STATES_DIR")
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let steps: [(String, [String])] = [("before", ["problems found"]), ("half", ["1 of 2 still open"]),
                                           ("after", ["problems resolved", "2 minor points open", "checked by #283", "checked by #278"])]
        for (step, words) in steps {
            for dark in [false, true] {
                for portrait in pad ? [false, true] : [true] {
                    let app = open(dark: dark, unchecked: false, states: "\(dir)/states-\(step).json", portrait: portrait)
                    for w in words { XCTAssertTrue(hasInList(app, w), "\(step): \(w)") }
                    sleep(1)
                    shot("real-\(step)-\(pad ? (portrait ? "portrait-" : "landscape-") : "")\(dark ? "dark" : "light")")
                    app.terminate()
                }
            }
        }
    }

    /// The list is lazy: a card below the edge (an open question above it is tall) is there once it is scrolled to.
    private func hasInList(_ app: XCUIApplication, _ words: String) -> Bool {
        for _ in 0..<4 {
            if app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 4) { return true }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45)))
        }
        return false
    }

    private func has(_ app: XCUIApplication, _ words: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch.waitForExistence(timeout: 10)
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        let kind = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(kind)-\(name).png"))
    }

    func testCheckedReviews() {
        for dark in [false, true] {
            let app = open(dark: dark, unchecked: false)
            XCTAssertTrue(has(app, "problems resolved"))
            XCTAssertTrue(has(app, "2 of 2 fixed in 75f2779f"))
            XCTAssertTrue(has(app, "1 of 3 still open"))
            sleep(1)
            shot("after-\(dark ? "dark" : "light")")
        }
    }

    func testBeforeAnyCheck() {
        for dark in [false, true] {
            let app = open(dark: dark, unchecked: true)
            XCTAssertTrue(has(app, "problems found"))
            XCTAssertFalse(app.staticTexts["Reviewed · problems resolved"].exists)
            sleep(1)
            shot("before-\(dark ? "dark" : "light")")
        }
    }
}
