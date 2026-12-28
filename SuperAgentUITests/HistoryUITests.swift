import XCTest

/// Phone work package B on screen, against the stand-in Mac (`-macHistory 1`, HistoryHarness). `HISTORY_SHOTS`: a folder the pictures go to.
@MainActor
final class HistoryUITests: XCTestCase {
    private var app: XCUIApplication!

    private func open(_ args: [String]) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-diagnostics.askedAt", "99999999999", "-openChat", "c1"] + args
            + (ProcessInfo.processInfo.environment["HISTORY_DARK"] == "1" ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        sleep(2)
    }
    private func shot(_ name: String) {
        let s = app.screenshot()
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = ProcessInfo.processInfo.environment["HISTORY_SHOTS"] {
            try? s.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
    private func label(_ part: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    func testReadsBackToTheVeryFirstMessage() {
        open(["-longTranscript", "-macHistory", "1", "-historyEvents", "900"])
        let list = app.scrollViews.firstMatch
        let start = app.staticTexts["chat-start"]
        for _ in 0..<120 where !start.exists { list.swipeDown(velocity: .fast) }
        XCTAssertTrue(start.exists, "the beginning was reached by scrolling alone")
        XCTAssertTrue(label("Message 1:").exists)
        shot("start")
        // And back down with the arrow, to the newest.
        app.buttons["scroll-to-latest"].tap()
        XCTAssertTrue(app.buttons["scroll-to-latest"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["show-later"].exists)
        shot("back-at-the-end")
    }

    func testAPinTakesYouToItsMessage() {
        open(["-longTranscript", "-macHistory", "1", "-historyEvents", "4000", "-historyPins"])
        let strip = app.buttons["pin-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        shot("pins")
        let words = strip.label.replacingOccurrences(of: "Pinned message: ", with: "")
        let first = String(words.prefix(24))
        strip.tap()
        XCTAssertTrue(label(first).waitForExistence(timeout: 30), "went to \(first)")
        XCTAssertTrue(label(first).isHittable)
        XCTAssertTrue(app.buttons["scroll-to-latest"].exists)
        shot("pin-found")
        app.buttons["pin-strip-unpin"].tap()
        XCTAssertTrue(app.staticTexts["Pinned 2 of 2"].waitForExistence(timeout: 5) || app.staticTexts["Pinned 1 of 2"].exists)
    }

    func testPinFromAMessage() {
        open(["-macHistory", "1", "-longTranscript"])
        let mine = label("Round 397")
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        mine.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Pin to Top of Chat"].waitForExistence(timeout: 5))
        shot("message-menu")
        app.buttons["Pin to Top of Chat"].tap()
        XCTAssertTrue(app.buttons["pin-strip"].waitForExistence(timeout: 5))
    }

    private func edit() {
        let mine = label("Round 397")
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        mine.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Edit & Resend"].waitForExistence(timeout: 5))
        app.buttons["Edit & Resend"].tap()
        XCTAssertTrue(app.staticTexts["edit-warning"].waitForExistence(timeout: 5))
    }

    func testEditSaysWhatItRemovesAndGivesTheDraftBack() {
        open(["-macHistory", "1", "-longTranscript"])
        let box = app.composerField
        box.tap(); box.typeText("half a thought")
        edit()
        XCTAssertTrue(app.staticTexts["edit-warning"].label.contains("everything after it"))
        XCTAssertTrue((box.value as? String ?? "").contains("Round 397"))
        shot("edit")
        app.buttons["edit-cancel"].tap()
        XCTAssertTrue(box.waitForValue("half a thought"))
        XCTAssertTrue(label("Round 397").exists, "nothing was removed")
        edit()
        box.typeText(" Only the header.")
        app.buttons["Send"].tap()
        XCTAssertTrue(label("Only the header.").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["edit-warning"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(box.waitForValue("half a thought"))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Round 397:'")).count, 1)
        shot("edit-sent")
    }

    func testTheLinkGoingUnderAnEditCutsOnce() {
        open(["-macHistory", "1", "-longTranscript", "-historyDrop"])
        edit()
        app.composerField.typeText(" Only the header.")
        app.buttons["Send"].tap()
        XCTAssertTrue(label("Only the header.").waitForExistence(timeout: 10))
        XCTAssertTrue(label("Round 391").exists, "the turn before is still there")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Round 397:'")).count, 1)
    }

    func testAnAtFindsFiles() {
        open(["-macHistory", "1", "-longTranscript"])
        let box = app.composerField
        box.tap(); box.typeText("look at @hero")
        XCTAssertTrue(app.buttons["src/components/Hero.tsx"].waitForExistence(timeout: 5))
        shot("mention")
        app.buttons["src/components/Hero.tsx"].tap()
        XCTAssertTrue(box.waitForValue("look at @src/components/Hero.tsx "))
        XCTAssertFalse(app.buttons["src/components/Hero.tsx"].exists)
        box.typeText("again")
        XCTAssertTrue(box.waitForValue("look at @src/components/Hero.tsx again"))
    }

    func testUntilDone() {
        open(["-macHistory", "1", "-longTranscript", "-composer.settingsOpen", "YES"])
        let pill = app.buttons["until-done-pill"]
        if pill.waitForExistence(timeout: 4) {
            for _ in 0..<4 where !pill.isHittable { app.scrollViews.containing(.button, identifier: "until-done-pill").firstMatch.swipeLeft() }
            pill.tap()
        } else {
            app.buttons["composer-settings"].tap()
            app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Until done'")).firstMatch.tap()
        }
        let on = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'On'")).firstMatch
        XCTAssertTrue(on.waitForExistence(timeout: 5))
        sleep(1)
        shot("until-done")
        on.tap()
        if pill.exists { XCTAssertTrue(NSPredicate(format: "label CONTAINS 'On'").evaluate(with: pill) || pill.waitForLabel("On")) }
        shot("until-done-on")
    }

    /// A Mac from before the package: the chat as it was, and none of the new things.
    func testAnOlderMacShowsNoneOfIt() {
        open(["-macHistory", "0", "-longTranscript", "-composer.settingsOpen", "YES"])
        XCTAssertFalse(app.buttons["until-done-pill"].exists)
        XCTAssertFalse(app.buttons["pin-strip"].exists)
        label("Round 397").press(forDuration: 1)
        XCTAssertTrue(app.buttons["Reply"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Pin to Top of Chat"].exists)
        XCTAssertFalse(app.buttons["Edit & Resend"].exists)
        app.buttons["Copy"].tap()
        let list = app.scrollViews.firstMatch
        for _ in 0..<60 where app.buttons["show-earlier"].exists || !label("Round 1:").exists { list.swipeDown(velocity: .fast) }
        XCTAssertTrue(label("Round 1:").exists, "everything held can still be read")
        shot("older-mac")
    }
}

private extension XCUIElement {
    func waitForValue(_ v: String) -> Bool { wait(for: \.value, matching: v) }
    func waitForLabel(_ part: String) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", part), object: self)], timeout: 5) == .completed
    }
    func wait(for path: KeyPath<XCUIElement, Any?>, matching v: String) -> Bool {
        for _ in 0..<25 { if self[keyPath: path] as? String == v { return true }; usleep(200_000) }
        XCTFail("value is \(String(describing: self[keyPath: path]))"); return false
    }
}
