import XCTest

/// A cancelled sidebar interaction must return its card to the list, without leaving
/// a floating preview or a hole. Run against copied Conductor sessions when supplied.
@MainActor
final class SidebarGestureUITests: XCTestCase {
    func testCancelledInteractionsKeepCardsAligned() throws {
        continueAfterFailure = false
        let env = ProcessInfo.processInfo.environment
        let app = XCUIApplication()
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCUIDevice.shared.orientation = env["SIDEBAR_PORTRAIT"] == "1" ? .portrait : .landscapeRight
        }
        XCUIDevice.shared.appearance = env["SIDEBAR_DARK"] == "1" ? .dark : .light
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-withSpaces", "-realShape", "-sidebarGesture",
                               "-tab", "projects", "-sidebar.conductorOpen", "YES"]
        app.launchEnvironment["CONDUCTOR_STATES"] = env["CONDUCTOR_STATES"]
        app.launch()
        let rows = app.descendants(matching: .any).matching(identifier: "conductor-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        // Landscape can open with the sidebar folded away; the card has to be on screen for the checks to mean anything.
        if !rows.firstMatch.isHittable {
            let toggle = app.buttons["Toggle Sidebar"].firstMatch
            if toggle.waitForExistence(timeout: 3) { toggle.tap() }
        }
        let onScreen = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: rows.firstMatch)
        wait(for: [onScreen], timeout: 5)
        let card = rows.matching(NSPredicate(format: "label == %@", "supercut Conductor")).firstMatch
        XCTAssertTrue(app.reveal(card).waitForExistence(timeout: 5))
        let initial = card.frame
        XCTAssertGreaterThan(initial.width, 100)
        let above = rows.matching(NSPredicate(format: "label == %@", "film-projects Conductor")).firstMatch
        let below = rows.matching(NSPredicate(format: "label == %@", "shotcaller Conductor")).firstMatch
        let gapAbove = initial.minY - above.frame.maxY
        let gapBelow = below.frame.minY - initial.maxY
        func check(_ name: String) {
            let aligned = NSPredicate { _, _ in
                abs(card.frame.minX - initial.minX) < 2 && abs(card.frame.width - initial.width) < 2
                    && abs(card.frame.minY - above.frame.maxY - gapAbove) < 2
                    && abs(below.frame.minY - card.frame.maxY - gapBelow) < 2
            }
            expectation(for: aligned, evaluatedWith: card)
            waitForExpectations(timeout: 5)
            let shot = app.screenshot()
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
            if let dir = env["SHOTS_DIR"] {
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            }
        }
        check("sidebar-before")
        card.swipeLeft()
        // Keep coordinates from before swiping: UIKit temporarily removes the row accessibility frame.
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let swipeBack = origin.withOffset(CGVector(dx: initial.minX + 30, dy: initial.midY))
        swipeBack.press(forDuration: 0.05, thenDragTo: swipeBack.withOffset(CGVector(dx: 180, dy: 0)))
        check("sidebar-cancelled-swipe")
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.2))
        let outside = start.withOffset(CGVector(dx: -180, dy: -75))
        start.press(forDuration: 1.1, thenDragTo: outside, withVelocity: .slow, thenHoldForDuration: 0)
        // Dismiss a context menu if the hold opened one; this is outside its card.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.15)).tap()
        check("sidebar-cancelled-hold")
        let list = app.collectionViews.firstMatch
        list.swipeUp(); list.swipeDown()
        _ = app.reveal(card)
        check("sidebar-after-scroll")
        // Let at least one five-second overview refresh arrive after cancellation.
        sleep(6)
        check("sidebar-after-refresh")
    }

    func testProbeDisplacedCard() throws {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        let dir = env["SHOTS_DIR"] ?? "/tmp/probe-shots"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let app = XCUIApplication()
        XCUIDevice.shared.appearance = .dark
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-withSpaces", "-realShape", "-sidebarGesture",
                               "-tab", "projects", "-sidebar.conductorOpen", "YES"]
        app.launchEnvironment["CONDUCTOR_STATES"] = env["CONDUCTOR_STATES"]
        app.launch()
        let rows = app.descendants(matching: .any).matching(identifier: "conductor-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        let card = rows.matching(NSPredicate(format: "label == %@", "supercut Conductor")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        let initial = card.frame
        let origin = app.coordinate(withNormalizedOffset: .zero)
        let center = origin.withOffset(CGVector(dx: initial.midX, dy: initial.midY))
        let away = origin.withOffset(CGVector(dx: initial.maxX + 250, dy: initial.midY))
        let upLeft = origin.withOffset(CGVector(dx: max(4, initial.minX - 60), dy: max(4, initial.minY - 60)))

        func snap(_ name: String) {
            let shot = XCUIScreen.main.screenshot()
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }

        // D: Hover supercut -> toggle sidebar hidden & shown while hovered
        center.hover()
        usleep(250_000)
        let toggle = app.buttons["Toggle Sidebar"].firstMatch
        if toggle.exists {
            toggle.tap()
            usleep(400_000)
            snap("D1-sidebar-hidden")
            toggle.tap()
            usleep(400_000)
            snap("D2-sidebar-shown")
        }

        // E: Hover supercut -> partial touch swipe left (not full open) -> drag up-left -> release
        center.hover()
        usleep(250_000)
        let rightSide = origin.withOffset(CGVector(dx: initial.maxX - 30, dy: initial.midY))
        let midDrag = origin.withOffset(CGVector(dx: initial.minX + 40, dy: initial.minY - 40))
        rightSide.press(forDuration: 0.05, thenDragTo: midDrag, withVelocity: .slow, thenHoldForDuration: 0)
        usleep(350_000)
        snap("E1-hover-diag-touch-drag")
        away.hover()
        usleep(250_000)
        snap("E2-after-away")

        // F: Hover supercut -> open moreMenu (...) -> click away / scroll
        center.hover()
        usleep(300_000)
        let morePt = origin.withOffset(CGVector(dx: initial.maxX - 18, dy: initial.minY + 18))
        morePt.hover()
        usleep(200_000)
        morePt.click()
        usleep(350_000)
        snap("F1-more-menu-open")
        away.click()
        usleep(350_000)
        snap("F2-more-menu-dismissed")

        // G: Hover supercut -> hover nested StackCard (.hoverEffect(.lift)) -> swipe left -> away
        center.hover()
        usleep(200_000)
        let agentPt = origin.withOffset(CGVector(dx: initial.minX + 95, dy: initial.maxY - 20))
        agentPt.hover()
        usleep(250_000)
        snap("G1-nested-agent-hover")
        agentPt.scroll(byDeltaX: 180, deltaY: 0)
        usleep(350_000)
        snap("G2-nested-hover-scrollX")
        away.hover()
        usleep(250_000)
        snap("G3-nested-hover-away")
        // Close swipe if open
        origin.withOffset(CGVector(dx: initial.minX + 30, dy: initial.midY))
            .press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: initial.minX + 200, dy: initial.midY)))
        usleep(300_000)

        // H: Mid-lift touch press (0.35s, 0.50s) + drag up-left (cancelling contextMenu lift!)
        for (tag, dur) in [("H1-lift-035", 0.35), ("H2-lift-050", 0.50)] {
            center.press(forDuration: dur, thenDragTo: upLeft, withVelocity: .slow, thenHoldForDuration: 0)
            usleep(350_000)
            snap(tag)
            away.tap()
            usleep(250_000)
        }

        // I: Hover supercut -> tap superagent (select another row) while hovered -> wait 6s for pollConductors while hovered on supercut!
        let sa = rows.matching(NSPredicate(format: "label == %@", "superagent Conductor")).firstMatch
        if sa.exists { sa.tap() }
        usleep(400_000)
        center.hover()
        usleep(250_000)
        snap("I1-selected-other-hover-supercut")
        sleep(6)
        snap("I2-after-6s-poll-while-hovered")
        away.hover()
        usleep(300_000)
        snap("I3-after-away")
    }
}
