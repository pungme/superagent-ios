import XCTest

/// The Mac's prompt library in the message box, tapped as a person does, against the harness Mac
/// (PromptHarnessMac). `PLIB_SHOTS=<folder>` keeps a picture of each screen (`TEST_RUNNER_PLIB_SHOTS`).
@MainActor
final class PromptLibraryUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-splitTileIds", ""] + extra
        XCUIDevice.shared.appearance = ProcessInfo.processInfo.environment["PLIB_DARK"] == "1" ? .dark : .light
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        // The draft of the run before is kept.
        clear()
    }

    private func clear() {
        let f = app.composerField
        guard let v = f.value as? String, !v.isEmpty, !v.hasPrefix("Message") else { return }
        // Where the press lands decides which menu comes: again if it was the wrong one.
        for _ in 0..<3 {
            f.press(forDuration: 1.1)
            let all = app.menuItems["Select All"]
            guard all.waitForExistence(timeout: 2) else { app.typeKey("a", modifierFlags: .command); continue }
            all.tap()
            f.typeText(XCUIKeyboardKey.delete.rawValue)
            if let now = f.value as? String, now.isEmpty || now.hasPrefix("Message") { return }
        }
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["PLIB_SHOTS"] else { return }
        usleep(700_000)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // A folded or unfolded iPhone Duo: XCTest pictures the screen that is off, so the Mac takes it
        // (`PLIB_HOST`: something there answers each `<name>.want`).
        if ProcessInfo.processInfo.environment["PLIB_HOST"] == "1" {
            let want = "\(dir)/\(name).want"
            FileManager.default.createFile(atPath: want, contents: nil)
            for _ in 0..<50 where FileManager.default.fileExists(atPath: want) { usleep(100_000) }
            return
        }
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    private var box: String { app.composerField.value as? String ?? "" }

    /// The button in the box, or, in a narrow box, the + menu.
    private func openLibrary(menu: Bool = false) {
        let books = app.buttons["composer-prompt-library"]
        if !menu, books.exists { books.tap() } else {
            app.buttons["Attach"].firstMatch.tap()
            let item = app.buttons["Prompt Library"]
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            shot("02-plus-menu")
            item.tap()
        }
        XCTAssertTrue(app.buttons["prompts-close"].waitForExistence(timeout: 5))
    }

    func testBooksGiveWayToTheBookmarkInTheSamePlace() throws {
        launch(["-withPrompts"])
        let books = app.buttons["composer-prompt-library"], mark = app.buttons["composer-save-for-later"]
        try XCTSkipUnless(books.waitForExistence(timeout: 3), "a narrow box: the + menu only")
        XCTAssertEqual(books.label, "Prompt library")
        XCTAssertGreaterThanOrEqual(books.frame.width, 43.5)
        XCTAssertGreaterThanOrEqual(books.frame.height, 43.5)
        XCTAssertFalse(mark.exists)
        let at = books.frame, height = app.composerField.frame.height
        shot("01-box-empty")
        app.composerField.tap()
        app.composerField.typeText("Check it")
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        XCTAssertFalse(books.exists)
        XCTAssertEqual(mark.frame.midX, books.exists ? 0 : at.midX, accuracy: 1)
        XCTAssertEqual(app.composerField.frame.height, height, accuracy: 1)
        shot("03-box-typed")
        clear()
        XCTAssertTrue(books.waitForExistence(timeout: 5))
    }

    func testFindReadInsertAndFillTheBlanks() {
        launch(["-withPrompts"])
        app.composerField.tap()
        app.composerField.typeText("For the shop")
        openLibrary(menu: true)
        shot("04-library")
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("careful passes")
        let row = app.buttons["prompt-row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "prompt-row").count, 1)
        shot("05-search")
        row.tap()
        XCTAssertTrue(app.buttons["prompt-insert"].waitForExistence(timeout: 5))
        shot("06-one-prompt")
        app.buttons["prompt-insert"].tap()
        let next = app.buttons["next-blank"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(box.hasPrefix("For the shop\n\nDo this job in passes"), box)
        XCTAssertEqual(next.label, "Next blank, 3 left")
        sleep(2)
        shot("07-inserted")
        // The first blank is selected: typing takes its place.
        app.composerField.typeText("a price page")
        XCTAssertTrue(box.contains("The job: a price page\n"), box)
        XCTAssertEqual(next.label, "Next blank, 2 left")
        next.tap()
        sleep(1)
        app.composerField.typeText("Ann")
        XCTAssertTrue(box.contains("Send it to Ann by [date]."), box)
        shot("08-next-blank")
        next.tap()
        sleep(1)
        app.composerField.typeText("Friday")
        XCTAssertTrue(box.contains("Send it to Ann by Friday."), box)
        XCTAssertTrue(next.waitForNonExistence(timeout: 5), "no blank left, no bar")
        clear()
    }

    /// ⌘P, words, Return: a prompt is in the box without a tap. Tab goes on, Shift+Tab goes back.
    func testKeyboardAllTheWay() throws {
        launch(["-withPrompts"])
        app.composerField.tap()
        sleep(1)
        // ⌘S, there from before, sets the words aside: when not even that arrives, this simulator has no keyboard.
        app.composerField.typeText("Later")
        app.typeKey("s", modifierFlags: .command)
        sleep(1)
        if box == "Later" { clear(); throw XCTSkip("No hardware keyboard on this simulator") }
        app.typeKey("p", modifierFlags: .command)
        XCTAssertTrue(app.buttons["prompts-close"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["prompts-new"].isHittable, "searching does not hide New Prompt")
        let search = app.searchFields.firstMatch
        if app.keyboards.firstMatch.exists {
            // No hardware keyboard on this simulator: the field waits for a tap, and Return only searches.
            search.tap()
            search.typeText("careful passes")
            app.buttons["prompt-row-insert"].firstMatch.tap()
        } else { search.typeText("careful passes\n") }
        let next = app.buttons["next-blank"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        sleep(2)
        app.composerField.typeText("one")
        XCTAssertTrue(box.contains("The job: one\n"), box)
        app.typeKey(.tab, modifierFlags: [])
        sleep(1)
        app.typeKey(.tab, modifierFlags: .shift)
        sleep(1)
        app.composerField.typeText("two")
        XCTAssertTrue(box.contains("by two"), box)
        XCTAssertEqual(next.label, "Next blank, 1 left")
        clear()
    }

    func testOneTapInsertAndALongPromptWhole() {
        launch(["-withPrompts"])
        openLibrary()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("House rules")
        app.buttons["Insert House rules for every project"].tap()
        XCTAssertTrue(app.buttons["next-blank"].waitForExistence(timeout: 10))
        XCTAssertTrue(box.hasSuffix("check it afterwards in [environment]."), "all of it, not the first 4,000 characters")
        XCTAssertEqual(app.buttons["next-blank"].label, "Next blank, 140 left")
        shot("09-long-inserted")
        clear()
    }

    /// 190,000 characters, near the most a prompt may have: it goes in, and the box still takes words.
    func testAHugePromptDoesNotHoldTheApp() {
        launch(["-withPrompts", "huge"])
        openLibrary()
        app.buttons["Insert A whole handbook"].tap()
        let from = Date()
        XCTAssertTrue(app.buttons["next-blank"].waitForExistence(timeout: 30))
        let inserted = Date().timeIntervalSince(from)
        sleep(2)
        let typed = Date()
        app.composerField.typeText("one")
        let typing = Date().timeIntervalSince(typed)
        XCTAssertTrue(box.hasPrefix("Read one first."), String(box.prefix(40)))
        print("PLIB huge: inserted \(inserted) s, three letters \(typing) s")
        XCTAssertLessThan(inserted, 6)
        XCTAssertLessThan(typing, 6)
        clear()
    }

    func testNewEditDeleteUndo() {
        launch(["-withPrompts", "one"])
        openLibrary()
        app.buttons["prompts-new"].tap()
        let text = app.textViews["prompt-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["prompt-save"].isEnabled)
        text.tap()
        text.typeText("Answer [customer] kindly")
        shot("10-new")
        app.buttons["prompt-cancel"].tap()
        let keep = app.buttons["Discard"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "words are never dropped without asking")
        shot("10b-discard")
        // Beside the question: back to the form, the words still in it.
        if app.buttons["Keep Editing"].exists { app.buttons["Keep Editing"].tap() }
        else { app.navigationBars["New Prompt"].coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5)).tap() }
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, "Answer [customer] kindly")
        app.buttons["prompt-save"].tap()
        let row = app.buttons.matching(identifier: "prompt-row").firstMatch
        let made = NSPredicate { _, _ in row.exists && row.label.hasPrefix("Answer [customer] kindly") }
        wait(for: [XCTNSPredicateExpectation(predicate: made, object: nil)], timeout: 8)
        row.swipeLeft()
        shot("11-swipe")
        app.buttons["Delete"].firstMatch.tap()
        let undo = app.buttons["prompts-undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "prompt-row").count, 1)
        shot("12-deleted")
        undo.tap()
        wait(for: [XCTNSPredicateExpectation(predicate: made, object: nil)], timeout: 5)
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
    }

    func testEmptyLibraryOffersAWayOn() {
        launch(["-withPrompts", "empty"])
        openLibrary()
        let add = app.buttons["Add the Examples"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        shot("13-empty")
        add.tap()
        XCTAssertTrue(app.buttons["prompt-row"].firstMatch.waitForExistence(timeout: 5))
    }

    func testMacAwayTheCopyStillInsertsAndAFormKeepsItsWords() {
        launch(["-withPrompts", "-macAsleep"])
        openLibrary()
        XCTAssertTrue(app.buttons["prompt-row"].firstMatch.waitForExistence(timeout: 5))
        shot("14-offline")
        app.buttons["prompts-new"].tap()
        let text = app.textViews["prompt-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("Kept words")
        app.buttons["prompt-save"].tap()
        shot("15-offline-not-saved")
        XCTAssertTrue(app.staticTexts["prompt-problem"].waitForExistence(timeout: 5))
        XCTAssertEqual(text.value as? String, "Kept words")
        shot("15-offline-not-saved")
        app.buttons["prompt-cancel"].tap()
        app.buttons["Discard"].tap()
        // iOS drops a tap that lands while a sheet is still sliding away.
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        sleep(1)
        app.buttons["Insert Plan it before you build it"].tap()
        XCTAssertTrue(app.buttons["prompts-close"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(box.hasPrefix("Do not change anything yet."), box)
        clear()
    }

    func testMacAwayAndNothingKept() {
        launch(["-withPrompts", "-macAsleep", "-promptsNeverRead"])
        openLibrary()
        XCTAssertTrue(app.staticTexts["Your Mac is not connected. Its prompts show here once it is."].waitForExistence(timeout: 5))
        shot("16-offline-nothing-kept")
    }

    func testASentMessageBecomesAPrompt() {
        launch(["-withPrompts", "one"])
        let sent = app.staticTexts["Better. Now check it on a phone."]
        XCTAssertTrue(sent.waitForExistence(timeout: 10))
        sent.press(forDuration: 1)
        let save = app.buttons["Save as Prompt"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        shot("17-message-menu")
        save.tap()
        XCTAssertTrue(app.buttons["prompt-save"].waitForExistence(timeout: 5))
        shot("18-save-as-prompt")
        app.buttons["prompt-save"].tap()
        XCTAssertTrue(app.buttons["prompt-save"].waitForNonExistence(timeout: 5))
    }

    /// A Mac from before the library: the box is what it was, the + menu too, and no question goes out.
    func testAnOlderMacShowsNothingOfIt() {
        launch([])
        XCTAssertFalse(app.buttons["composer-prompt-library"].exists)
        app.buttons["Attach"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Draw"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Prompt Library"].exists)
    }

    /// With a keyboard attached it opens searching; iOS hides the bar's buttons then, unless told not to.
    func testAKeyboardAttachedHidesNeitherCloseNorNewPrompt() {
        launch(["-withPrompts", "-hardwareKeyboard"])
        openLibrary()
        sleep(1)
        XCTAssertTrue(app.buttons["prompts-close"].isHittable)
        XCTAssertTrue(app.buttons["prompts-new"].isHittable)
        shot("23-keyboard-attached")
        app.buttons["prompts-close"].tap()
        XCTAssertTrue(app.buttons["prompts-close"].waitForNonExistence(timeout: 5))
    }

    /// The Mac comes back on a version without the library while it is open: it stays readable, says why
    /// nothing can be saved, and is gone once closed.
    func testMacGoesBackToOneWithoutTheLibraryWhileItIsOpen() {
        launch(["-withPrompts", "-macGoesOlder", "25"])
        openLibrary()
        app.buttons["prompts-new"].tap()
        let text = app.textViews["prompt-text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.tap()
        text.typeText("Kept words")
        sleep(22)
        app.buttons["prompt-save"].tap()
        let problem = app.staticTexts["prompt-problem"]
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.label.contains("too old for the prompt library"), problem.label)
        XCTAssertEqual(text.value as? String, "Kept words")
        shot("21-older-mac-not-saved")
        app.buttons["prompt-cancel"].tap()
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5))
        app.buttons["Discard"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
        sleep(1)
        XCTAssertTrue(app.buttons["prompt-row"].firstMatch.exists, "the list is still there")
        shot("22-older-mac-list")
        app.buttons["prompts-close"].tap()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["composer-prompt-library"].exists)
    }

    func testLargestTextKeepsTheWordsRoomAndTheMenuHasIt() {
        launch(["-withPrompts", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertFalse(app.buttons["composer-prompt-library"].exists)
        shot("19-largest-text-box")
        openLibrary(menu: true)
        XCTAssertTrue(app.buttons["prompt-row"].firstMatch.waitForExistence(timeout: 5))
        shot("20-largest-text-library")
        // A long prompt in the box: what sends it stays on the screen.
        app.buttons["prompt-row-insert"].firstMatch.tap()
        XCTAssertTrue(app.buttons["next-blank"].waitForExistence(timeout: 5))
        sleep(2)
        shot("24-largest-text-inserted")
        XCTAssertTrue(app.buttons["Send"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["next-blank"].isHittable)
        clear()
    }
}
