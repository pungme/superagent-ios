import XCTest

/// Edit & Resend with a draft typed on the on-screen keyboard. The keyboard lifts the chat, so the last message can sit
/// behind the title bar: a press "on" it there lands on the title (HistoryUITests' edit test, 2026-12-29). Here it is
/// scrolled back into view first, as a person does, with the keyboard still up.
@MainActor
final class EditWithKeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    private func label(_ part: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    /// On screen, not only there: with a hardware keyboard attached it exists below the screen's edge.
    private var keyboardUp: Bool {
        let k = app.keyboards.firstMatch
        return k.exists && k.frame.minY < app.frame.maxY - 150
    }

    private func shot(_ name: String) {
        let s = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = ProcessInfo.processInfo.environment["HISTORY_SHOTS"] {
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }

    /// Drags the chat down until the message is clear of the title bar, then holds it.
    private func edit(_ name: String) {
        let mine = label("Round 395"), bar = app.navigationBars.firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        let w = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<4 where mine.frame.minY < bar.frame.maxY + 8 {
            let from = bar.frame.maxY + 40
            w.withOffset(CGVector(dx: app.frame.midX, dy: from))
                .press(forDuration: 0.05, thenDragTo: w.withOffset(CGVector(dx: app.frame.midX, dy: from + 110)), withVelocity: 400, thenHoldForDuration: 0.2)
            sleep(1)
        }
        XCTAssertGreaterThanOrEqual(mine.frame.minY, bar.frame.maxY, "the message is in view")
        XCTAssertTrue(keyboardUp, "the keyboard stayed up")
        mine.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Edit & Resend"].waitForExistence(timeout: 5))
        sleep(1)
        shot(name)
        app.buttons["Edit & Resend"].tap()
        XCTAssertTrue(app.staticTexts["edit-warning"].waitForExistence(timeout: 5))
    }

    func testEditWithTheKeyboardUpGivesTheDraftBack() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-hang.chats", "{}", "-diagnostics.askedAt", "99999999999",
                               "-openChat", "c1", "-macHistory", "1", "-longTranscript"]
            + (ProcessInfo.processInfo.environment["HISTORY_DARK"] == "1" ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launch()
        let box = app.composerField
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        sleep(2)
        box.tap()
        _ = app.keyboards.firstMatch.waitForExistence(timeout: 5)
        sleep(1)
        guard keyboardUp else { throw XCTSkip("A hardware keyboard is connected: no keyboard on screen") }
        box.typeText("half a thought")
        sleep(1)
        print("EDITKEYS message \(label("Round 395").frame) bar \(app.navigationBars.firstMatch.frame) keyboard \(app.keyboards.firstMatch.frame)")
        shot("edit-keyboard-before")
        edit("edit-keyboard-menu")
        XCTAssertTrue(app.staticTexts["edit-warning"].label.contains("everything after it"))
        XCTAssertTrue((box.value as? String ?? "").contains("Round 395"))
        shot("edit-keyboard")
        app.buttons["edit-cancel"].tap()
        XCTAssertTrue(box.waitForValue("half a thought"))
        XCTAssertTrue(label("Round 395").exists, "nothing was removed")
        edit("edit-keyboard-menu-again")
        box.typeText(" Only the header.")
        app.buttons["Send"].tap()
        XCTAssertTrue(label("Only the header.").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["edit-warning"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(box.waitForValue("half a thought"))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Round 395:'")).count, 1)
        shot("edit-keyboard-sent")
    }
}

private extension XCUIElement {
    func waitForValue(_ v: String) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", v), object: self)], timeout: 5) == .completed
    }
}
