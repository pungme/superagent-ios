import XCTest

/// Phone work package B on screen, against the stand-in Mac (`-macHistory 1`, HistoryHarness). `HISTORY_SHOTS`: a folder the pictures go to.
@MainActor
final class HistoryUITests: XCTestCase {
    private var app: XCUIApplication!

    private func open(_ args: [String]) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-noKeyboard", "-hang.chats", "{}", "-diagnostics.askedAt", "99999999999"]
            + (args.contains("-withSplit") ? [] : ["-openChat", "c1"]) + args
            + (ProcessInfo.processInfo.environment["HISTORY_DARK"] == "1" ? ["-AppleInterfaceStyle", "Dark"] : [])
        app.launch()
        if args.contains("-withSplit") {
            XCTAssertTrue(app.buttons["split-row-s1"].waitForExistence(timeout: 20))
            app.buttons["split-row-s1"].tap()
        }
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        sleep(2)
    }
    private func shot(_ name: String) {
        // The whole screen, redrawn upright: a landscape iPad's own picture comes out sideways and cut.
        let i = XCUIScreen.main.screenshot().image, up = UIGraphicsImageRendererFormat()
        up.scale = i.scale
        let s = UIGraphicsImageRenderer(size: i.size, format: up).image { _ in i.draw(at: .zero) }
        let a = XCTAttachment(image: s); a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = ProcessInfo.processInfo.environment["HISTORY_SHOTS"] {
            try? s.pngData()?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
    /// One flick up through the chat. A whole flick of a finger, not XCUITest's swipe, which waits seconds between two.
    private func fling(_ frame: CGRect? = nil) {
        let f = frame ?? app.frame, w = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        w.withOffset(CGVector(dx: f.midX, dy: f.minY + f.height * 0.3))
            .press(forDuration: 0.01, thenDragTo: w.withOffset(CGVector(dx: f.midX, dy: f.minY + f.height * 0.72)), withVelocity: 4500, thenHoldForDuration: 0)
        usleep(150_000)
    }
    private func label(_ part: String) -> XCUIElement { app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    func testReadsBackToTheVeryFirstMessage() {
        open(["-longTranscript", "-macHistory", "1", "-historyEvents", "900"])
        let list = app.scrollViews.firstMatch
        let start = app.staticTexts["chat-start"]
        for _ in 0..<40 where !start.exists { (0..<3).forEach { _ in fling() } }
        for _ in 0..<8 where !start.isHittable { fling() }
        XCTAssertTrue(start.exists, "the beginning was reached by scrolling alone")
        XCTAssertTrue(label("Message 1:").exists)
        shot("start")
        // And back down with the arrow, to the newest.
        app.buttons["scroll-to-latest"].tap()
        XCTAssertTrue(app.buttons["scroll-to-latest"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["show-later"].exists)
        shot("back-at-the-end")
    }

    /// Up to where the Mac's page did not come.
    private func scrollToTheTrouble() -> XCUIElement {
        let list = app.scrollViews.firstMatch
        let trouble = app.buttons.containing(NSPredicate(format: "label CONTAINS 'did not load'")).firstMatch
        for _ in 0..<60 where !trouble.exists { fling() }
        XCTAssertTrue(trouble.exists)
        // Below the title bar, not only laid out: under it XCUITest calls the button hittable and taps the bar.
        for _ in 0..<10 where trouble.frame.minY < 88 { list.swipeDown() }
        XCTAssertGreaterThanOrEqual(trouble.frame.minY, 88)
        sleep(1)
        return trouble
    }
    /// A reply in the middle of the screen, and where it is. (A message sent into a running turn moves to where it was
    /// picked up once the page before it is here.)
    private func onScreen() -> (XCUIElement, CGFloat) {
        let h = app.frame.height
        let all = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Answer '")).allElementsBoundByIndex
        let row = all.first { $0.frame.minY > h * 0.2 && $0.frame.minY < h * 0.8 }
        XCTAssertNotNil(row)
        let e = label(String((row ?? all[0]).label.prefix(14)))
        return (e, e.frame.minY)
    }

    func testAPageThatDidNotComeIsAskedAgainWithoutAJump() {
        open(["-macHistory", "1", "-historyPage", "60", "-historyEvents", "2000", "-historyFail", "2"])
        let trouble = scrollToTheTrouble()
        shot("page-failed")
        let (row, y) = onScreen()
        // Until the Mac answers again. Nothing asks by itself meanwhile: the link never went.
        sleep(25)
        XCTAssertTrue(trouble.exists)
        let tall = trouble.frame.height
        trouble.tap()
        XCTAssertTrue(trouble.waitForNonExistence(timeout: 8))
        sleep(2)
        shot("page-came")
        // Up by no more than the button itself got lower (its words go from two lines to one on a phone): at the very
        // top the list cannot follow that. Never down.
        let button = app.buttons["show-earlier"]
        XCTAssertTrue(button.exists)
        let lost = max(0, tall - button.frame.height), moved = row.frame.minY - y
        print("TROUBLE button lost \(lost), row moved \(moved)")
        XCTAssertLessThanOrEqual(moved, 2, "what was on screen stays there")
        XCTAssertGreaterThanOrEqual(moved, -lost - 2, "what was on screen stays there")
        for _ in 0..<4 { fling() }
        XCTAssertFalse(trouble.exists, "and it goes on from there")
    }

    func testTheLinkComingBackBringsThePageWithoutAJump() {
        open(["-macHistory", "1", "-historyPage", "60", "-historyEvents", "2000", "-historyOutage", "2"])
        let trouble = scrollToTheTrouble()
        let (row, y) = onScreen()
        XCTAssertTrue(trouble.waitForNonExistence(timeout: 75), "nobody has to ask again")
        sleep(2)
        XCTAssertEqual(row.frame.minY, y, accuracy: 2, "what was on screen stays there")
    }

    /// "Show earlier" by a tap, with the button itself in view: under an iPad's title bar XCUITest scrolls it out before
    /// it taps, which moves the page by hand.
    func testATapForEarlierMessagesKeepsThePlace() {
        open(["-longTranscript", "-earlierByTap"])
        let button = app.buttons["show-earlier"], list = app.scrollViews.firstMatch
        for _ in 0..<20 where !(button.exists && button.frame.minY > 88) { list.swipeDown() }
        sleep(3)
        XCTAssertGreaterThan(button.frame.minY, 88)
        let h = app.frame.height
        let rows = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Round '")).allElementsBoundByIndex
        guard let words = rows.first(where: { $0.frame.minY > button.frame.maxY && $0.frame.minY < h * 0.7 })?.label else { return XCTFail("no row") }
        let row = app.staticTexts[words].firstMatch, y = row.frame.minY, before = button.label
        button.tap()
        sleep(3)
        XCTAssertNotEqual(button.exists ? button.label : "", before, "older ones came")
        XCTAssertEqual(row.frame.minY, y, accuracy: 2, "what was on screen stays there")
    }

    func testAChatClearedOnTheMacWhileReadFarUp() {
        open(["-macHistory", "1", "-historyPage", "60", "-historyEvents", "2000", "-historyClear", "2"])
        let fresh = label("A fresh start")
        for _ in 0..<40 where !fresh.exists { fling() }
        XCTAssertTrue(fresh.waitForExistence(timeout: 8))
        sleep(1)
        shot("cleared")
        XCTAssertTrue(fresh.isHittable)
        XCTAssertFalse(app.buttons["show-earlier"].exists)
        XCTAssertFalse(app.buttons["show-later"].exists)
        XCTAssertFalse(app.buttons["scroll-to-latest"].exists)
    }

    func testAMessageSentWhileFarUpLandsAtTheEnd() {
        open(["-longTranscript", "-macHistory", "1", "-historyEvents", "2000"])
        for _ in 0..<14 { fling() }
        XCTAssertTrue(app.buttons["scroll-to-latest"].exists)
        let box = app.composerField
        box.tap(); box.typeText("Sent from far up")
        app.buttons["Send"].tap()
        let mine = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sent from far up'")).firstMatch
        _ = mine.waitForExistence(timeout: 8)
        sleep(2)
        shot("sent-from-far-up")
        let box2 = app.composerField.frame
        XCTAssertTrue(mine.exists && mine.frame.minY > app.frame.height * 0.3 && mine.frame.maxY < box2.minY, "in view, at the end: \(mine.exists ? "\(mine.frame)" : "none"), box \(box2)")
        XCTAssertFalse(app.buttons["show-later"].exists)
    }

    /// The same chat twice on an iPad: one reads far back, the other reads and goes back to the end. Only a
    /// split of the Mac's can hold it twice: the iPad itself goes to the window that has it.
    func testTheSameChatInTwoTiles() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        open(["-longTranscript", "-macHistory", "1", "-historyEvents", "2000", "-withSplit", "-splitTwice"])
        // The two conversations, not the sidebar or a row of pills.
        let two = app.scrollViews.allElementsBoundByIndex.filter { $0.frame.height > 400 && $0.staticTexts.count > 3 }
            .sorted { $0.frame.minX < $1.frame.minX }
        shot("two-tiles-open")
        XCTAssertEqual(two.count, 2)
        let left = two[0], right = two[1]
        for _ in 0..<14 { fling(left.frame) }
        let words = left.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Message ' OR label BEGINSWITH 'Answer '")).allElementsBoundByIndex
            .first { $0.frame.minY > left.frame.minY + 100 && $0.frame.minY < left.frame.maxY - 200 }
        let row = left.staticTexts[try XCTUnwrap(words).label].firstMatch, y = row.frame.minY
        for _ in 0..<5 { fling(right.frame) }
        shot("two-tiles")
        app.buttons.matching(identifier: "scroll-to-latest").element(boundBy: 1).tap()
        sleep(3)
        XCTAssertTrue(row.exists, "still read there")
        XCTAssertEqual(row.frame.minY, y, accuracy: 2)
    }

    func testAPinTakesYouToItsMessage() {
        open(["-longTranscript", "-macHistory", "1", "-historyEvents", "4000", "-historyPins"])
        let strip = app.buttons["pin-strip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        shot("pins")
        XCTAssertFalse(strip.label.contains("**"), "plain words: \(strip.label)")
        let words = strip.label.replacingOccurrences(of: "Pinned message: ", with: "")
        let first = String(words.prefix(24))
        strip.tap()
        // In the chat itself: the strip says the same words.
        let there = app.scrollViews.firstMatch.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", first)).firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 30), "went to \(first)")
        sleep(1)
        XCTAssertTrue(there.isHittable)
        XCTAssertTrue(app.buttons["scroll-to-latest"].exists)
        shot("pin-found")
        app.buttons["pin-strip-unpin"].tap()
        XCTAssertTrue(app.staticTexts["Pinned 2 of 2"].waitForExistence(timeout: 5) || app.staticTexts["Pinned 1 of 2"].exists)
    }

    func testPinFromAMessage() {
        open(["-macHistory", "1", "-longTranscript"])
        let mine = label("Round 395")
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        mine.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Pin to Top of Chat"].waitForExistence(timeout: 5))
        shot("message-menu")
        sleep(1)
        app.buttons["Pin to Top of Chat"].tap()
        XCTAssertTrue(app.buttons["pin-strip"].waitForExistence(timeout: 5))
    }

    private func edit() {
        let mine = label("Round 395")
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        mine.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Edit & Resend"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["Edit & Resend"].tap()
        XCTAssertTrue(app.staticTexts["edit-warning"].waitForExistence(timeout: 5))
    }

    func testEditSaysWhatItRemovesAndGivesTheDraftBack() {
        open(["-macHistory", "1", "-longTranscript"])
        let box = app.composerField
        box.tap(); box.typeText("half a thought")
        edit()
        XCTAssertTrue(app.staticTexts["edit-warning"].label.contains("everything after it"))
        XCTAssertTrue((box.value as? String ?? "").contains("Round 395"))
        shot("edit")
        app.buttons["edit-cancel"].tap()
        XCTAssertTrue(box.waitForValue("half a thought"))
        XCTAssertTrue(label("Round 395").exists, "nothing was removed")
        edit()
        box.typeText(" Only the header.")
        app.buttons["Send"].tap()
        XCTAssertTrue(label("Only the header.").waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["edit-warning"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(box.waitForValue("half a thought"))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Round 395:'")).count, 1)
        shot("edit-sent")
    }

    func testEditWaitsForTheAgent() {
        open(["-macHistory", "1", "-longTranscript", "-historyWorking"])
        label("Round 395").press(forDuration: 1)
        // The menu still springs open: a tap in that moment picks nothing.
        XCTAssertTrue(app.buttons["Edit & Resend"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["Edit & Resend"].tap()
        XCTAssertTrue(app.alerts.staticTexts.containing(NSPredicate(format: "label CONTAINS 'The agent is working'")).firstMatch.waitForExistence(timeout: 5))
        shot("edit-refused")
        app.alerts.buttons["OK"].tap()
        XCTAssertFalse(app.staticTexts["edit-warning"].exists)
        XCTAssertTrue(label("Round 395").exists)
    }

    func testTheLinkGoingUnderAnEditCutsOnce() {
        open(["-macHistory", "1", "-longTranscript", "-historyDrop"])
        edit()
        app.composerField.typeText(" Only the header.")
        app.buttons["Send"].tap()
        XCTAssertTrue(label("Only the header.").waitForExistence(timeout: 10))
        XCTAssertTrue(label("Round 394").exists, "the turn before is still there")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Round 395:'")).count, 1)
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
        label("Round 395").press(forDuration: 1)
        XCTAssertTrue(app.buttons["Reply"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Pin to Top of Chat"].exists)
        XCTAssertFalse(app.buttons["Edit & Resend"].exists)
        // Out of the menu.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        sleep(1)
        let list = app.scrollViews.firstMatch
        // Asking whether something is there takes seconds in a long chat: not after every flick.
        for _ in 0..<22 where app.buttons["show-earlier"].exists || !label("Make the headline shorter").exists { (0..<5).forEach { _ in fling() } }
        shot("older-mac")
        XCTAssertTrue(label("Make the headline shorter").exists, "everything held can still be read")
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
