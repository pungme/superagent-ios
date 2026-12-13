import XCTest

/// A permission request reads the same wherever it shows, and the same as on the Mac
/// (2026-12-01, "why is the CTA different???"): **Allow** first, then **Deny**, never "Approve".
/// The places: the Conductor chat's card, the agents list, an opened agent, and a chat's own
/// approval card. `SHOTS_DIR` keeps the screenshots, light and dark.
@MainActor
final class PermissionWordsUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    /// Allow and Deny inside `scope`, Allow first (left of Deny on one row, or above it).
    private func checkOrder(_ scope: XCUIElement, _ app: XCUIApplication, _ place: String) {
        let allow = scope.buttons.matching(NSPredicate(format: "label == 'Allow'")).firstMatch
        let deny = scope.buttons.matching(NSPredicate(format: "label == 'Deny'")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 8), "\(place): an Allow button")
        XCTAssertTrue(deny.exists, "\(place): a Deny button")
        let a = allow.frame, d = deny.frame
        XCTAssertTrue(a.minX < d.minX || a.maxY <= d.minY, "\(place): Allow comes before Deny (\(a) vs \(d))")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Approve'")).firstMatch.exists,
                       "\(place): no Approve anywhere")
    }

    func testAllowThenDenyEverywhere() {
        // The app follows the device's appearance: set it from the Mac (`simctl ui <udid> appearance
        // dark`) and pass PERM_MODE=dark, or run both passes in whatever the device shows.
        let mode = ProcessInfo.processInfo.environment["PERM_MODE"]
        let passes: [Bool] = mode == "dark" ? [true] : mode == "light" ? [false] : [false, true]
        for dark in passes {
            let tag = dark ? "dark" : "light"
            let app = XCUIApplication()
            app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            app.launch()

            // 1. The Conductor's chat: the card of an agent that asks.
            let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
            XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10), "the Conductor row is listed")
            row.tapConductorRow()
            // On an iPhone the chat carries the request as its own card (conductor-escalation); on an
            // iPad the agents column sits beside the chat and the request is on the agent's card there
            // (ConductorSummary is left out then: it would say the same thing twice).
            let card = app.descendants(matching: .any).matching(identifier: "conductor-needs-line").firstMatch
            let besideAllow = app.descendants(matching: .any).matching(identifier: "agent-approve").firstMatch
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline && !card.exists && !besideAllow.exists { usleep(300_000) }
            XCTAssertTrue(card.exists || besideAllow.exists, "the Conductor shows the agent's request")
            sleep(2)
            if card.exists {
                XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "conductor-escalation").firstMatch.exists,
                               "the Conductor's chat carries no agent's Allow/Deny card on top")
                shot(app, "perm-conductor-chat-\(tag)")
                // 2. The agents list: the card's own Allow / Deny.
                let summary = app.descendants(matching: .any)["conductor-summary"].firstMatch
                XCTAssertTrue(summary.waitForExistence(timeout: 8))
                summary.tap()
            } else {
                shot(app, "perm-conductor-beside-\(tag)")
            }
            let listAllow = app.descendants(matching: .any).matching(identifier: "agent-approve").firstMatch
            XCTAssertTrue(listAllow.waitForExistence(timeout: 10), "an agent in the list asks")
            XCTAssertEqual(listAllow.label, "Allow")
            let listDeny = app.descendants(matching: .any).matching(identifier: "agent-deny").firstMatch
            XCTAssertLessThan(listAllow.frame.minX, listDeny.frame.minX, "agents list: Allow first")
            sleep(1)
            shot(app, "perm-agents-\(tag)")

            // 3. That agent opened.
            let asking = app.descendants(matching: .any).matching(identifier: "agent-row")
                .containing(NSPredicate(format: "label CONTAINS 'invoice rounding'")).firstMatch
            let target = asking.exists ? asking : app.descendants(matching: .any).matching(identifier: "agent-row").firstMatch
            app.reveal(target).tap()
            let openAllow = app.descendants(matching: .any).matching(identifier: "agent-open-approve").firstMatch
            if openAllow.waitForExistence(timeout: 6) {
                XCTAssertEqual(openAllow.label, "Allow")
                let openDeny = app.descendants(matching: .any).matching(identifier: "agent-open-deny").firstMatch
                XCTAssertLessThan(openAllow.frame.minX, openDeny.frame.minX, "opened agent: Allow first")
                sleep(1)
                shot(app, "perm-agent-open-\(tag)")
            } else {
                shot(app, "perm-agent-open-missing-\(tag)")
                XCTFail("the opened agent shows its request")
            }
            app.terminate()

            // 4. A chat's own approval card.
            let chat = XCUIApplication()
            chat.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-toolApproval"]
                + (dark ? ["-AppleInterfaceStyle", "Dark"] : [])
            chat.launch()
            let allow = chat.buttons["Allow"]
            for _ in 0..<5 where !allow.waitForExistence(timeout: 3) { chat.swipeUp() }
            checkOrder(chat, chat, "chat card")
            shot(chat, "perm-chat-\(tag)")
            chat.terminate()
        }
    }
}
