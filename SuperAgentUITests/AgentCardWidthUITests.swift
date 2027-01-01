import XCTest

/// An agent card never lies wider than the screen (2026-12-02, "why is it wide and off screen"): a status pill with
/// a long reason ("Ready to check · Not checked yet: I haven't seen i…") was fixed-size, so the card grew past the
/// phone's edge and the title broke mid-word. Every card on screen must lie inside the screen, its pill too, with
/// the reason under the title when it is long. `CONDUCTOR_STATES` = the Mac's real agents (the desktop's
/// conductor-ref-real REF_DUMP); `WIDTH_TAG` names the pictures in `SHOTS_DIR`.
@MainActor
final class AgentCardWidthUITests: XCTestCase {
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

    func testCardsStayInsideTheScreen() throws {
        let real = try XCTUnwrap(env["CONDUCTOR_STATES"], "set TEST_RUNNER_CONDUCTOR_STATES")
        let tag = env["WIDTH_TAG"] ?? "phone"
        for dark in [false, true] {
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-openChat", "cm", "-tab", "projects"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launchEnvironment["CONDUCTOR_STATES"] = real
            app.launch()
            // The project's header ("landing-page · 54 agents") opens the list (the summary card steps aside beside it).
            let summary = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' agents'")).firstMatch
            if summary.waitForExistence(timeout: 20) { summary.tap() }
            let rows = app.descendants(matching: .any).matching(identifier: "agent-row")
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "the agents are listed")
            let screen = app.frame
            var worst: [String] = []
            var page = 0
            var seen = Set<String>()
            while page < 12 {
                for i in 0..<rows.count {
                    let r = rows.element(boundBy: i)
                    guard r.exists else { continue }
                    let f = r.frame
                    let name = r.label
                    if f.height < 2 || f.maxY < 0 || f.minY > screen.height { continue }
                    if seen.insert(name).inserted, f.minX < -0.5 || f.maxX > screen.width + 0.5 {
                        worst.append("\(name.prefix(40)): x \(Int(f.minX))…\(Int(f.maxX)) of \(Int(screen.width))")
                    }
                    for p in r.descendants(matching: .any).matching(identifier: "agent-status-pill").allElementsBoundByIndex {
                        let pf = p.frame
                        if pf.minX < -0.5 || pf.maxX > screen.width + 0.5 {
                            worst.append("pill \(p.label.prefix(40)): x \(Int(pf.minX))…\(Int(pf.maxX))")
                        }
                    }
                }
                let ready = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Ready to check'"))
                if ready.count > 0 {
                    let f = ready.firstMatch.frame
                    print("READYPILL page \(page) x \(Int(f.minX))…\(Int(f.maxX)) of \(Int(screen.width)): \(ready.firstMatch.label)")
                    shot(app, "ios-\(tag)-\(dark ? "dark" : "light")-ready\(page)")
                    if f.minX < -0.5 || f.maxX > screen.width + 0.5 { worst.append("ready pill x \(Int(f.minX))…\(Int(f.maxX))") }
                }
                app.swipeUp()
                page += 1
            }
            XCTAssertEqual(worst, [], "every card and pill lies inside the \(Int(screen.width)) pt screen")
            app.terminate()
        }
    }
}
