import XCTest

/// The agents search made fuzzy (2026-12-03, "Make it fuzzy"), on the Mac's real agents (`CONDUCTOR_STATES` = the
/// desktop's conductor-ref-real REF_DUMP with REF_PROJECT=superagent): a typo, two partial words and a query without
/// separators each find the right agent first, light and dark. Pictures to `SHOTS_DIR`, named by `SEARCH_TAG`.
@MainActor
final class AgentSearchUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    func testFuzzySearchOnRealAgents() throws {
        let real = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        let tag = env["SEARCH_TAG"] ?? "phone"
        for dark in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launchEnvironment["CONDUCTOR_STATES"] = real
            app.launch()
            // The Conductor chat's header ("landing-page · 54 agents") opens the agents list.
            let header = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' agents'")).firstMatch
            if header.waitForExistence(timeout: 20) { header.tap() }
            let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "the agents are listed")
            var field = app.searchFields.firstMatch
            if !field.waitForExistence(timeout: 3) {
                app.swipeDown()
                field = app.searchFields.firstMatch
            }
            XCTAssertTrue(field.waitForExistence(timeout: 5), "the agents search is there")
            for (q, want) in [("statstics", "Statistics"), ("stat ic", "Statistics"), ("cmdk", "Cmd-K"), ("beta94", "beta.94")] {
                field.tap()
                if let old = field.value as? String, !old.isEmpty, old != field.placeholderValue {
                    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
                }
                field.typeText(q)
                XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5), "\(q) finds an agent")
                let title = rows.firstMatch.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", want)).firstMatch
                XCTAssertTrue(title.waitForExistence(timeout: 5), "\(q): the first agent's title has \(want)")
                shot(app, "ios-\(tag)-\(dark ? "dark" : "light")-\(q.replacingOccurrences(of: " ", with: ""))")
            }
            app.terminate()
        }
    }
}
