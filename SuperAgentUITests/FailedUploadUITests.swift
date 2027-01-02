import XCTest

/// A file that does not reach the Mac (`-uploadFails`, with a made-up file in the box): the message comes back whole.
final class FailedUploadUITests: XCTestCase {
    private var app: XCUIApplication!
    private var field: XCUIElement { app.descendants(matching: .any)["composer-field"].firstMatch }
    private var box: String { field.value as? String ?? "" }

    func testTheWordsComeBackWithTheFile() {
        open(after: 2)
        app.typeText("look at this")
        app.buttons["Send"].firstMatch.tap()
        expect("look at this")
    }

    func testTryingAgainGivesOneFileBack() {
        open(after: 2)
        app.typeText("look at this")
        for _ in 1...3 {
            app.buttons["Send"].firstMatch.tap()
            XCTAssertTrue(file.waitForNonExistence(timeout: 2), "on its way")
            expect("look at this")
            XCTAssertEqual(app.staticTexts.matching(identifier: "notes.txt").count, 1)
            app.alerts["Couldn't send"].buttons.firstMatch.tap()
            XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        }
    }

    func testWhatWasTypedSinceStays() {
        open(after: 12)
        app.typeText("look at this")
        app.buttons["Send"].firstMatch.tap()
        field.tap()
        app.typeText("and then")
        XCTAssertEqual(box, "and then", "too slow a run: the upload failed before the words were typed")
        expect("look at this\n\nand then")
        // The notice takes the cursor while it is up; after it, typing goes on behind the words typed since.
        app.alerts["Couldn't send"].buttons.firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        app.typeText(" that")
        XCTAssertEqual(box, "look at this\n\nand then that")
    }

    func testTheMessageWaitsWhenTheChatWasClosed() {
        open(after: 10)
        app.typeText("look at this")
        app.buttons["Send"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5), "too slow a run, or the chat is still there")
        sleep(11)
        app.reveal(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Tighten the hero copy'")).firstMatch).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        expect("look at this")
        XCTAssertTrue(app.alerts["Couldn't send"].exists, "and why")
    }

    /// A file that does arrive, while an earlier message is being changed: both stay what they are.
    func testAnUploadThatArrivesDoesNotReplaceAnEdit() {
        open(["-uploadTakes", "30", "-macHistory", "1", "-longTranscript"])
        app.typeText("look at this")
        app.buttons["Send"].firstMatch.tap()
        let old = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Round 395'")).firstMatch
        XCTAssertTrue(old.waitForExistence(timeout: 5))
        // Clear of the title bar first: a press under it does not reach the message.
        let bar = app.navigationBars.firstMatch, w = app.windows.firstMatch.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<4 where old.frame.minY < bar.frame.maxY + 8 {
            let from = bar.frame.maxY + 40
            w.withOffset(CGVector(dx: app.frame.midX, dy: from))
                .press(forDuration: 0.05, thenDragTo: w.withOffset(CGVector(dx: app.frame.midX, dy: from + 110)), withVelocity: 400, thenHoldForDuration: 0.2)
        }
        old.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Edit & Resend"].waitForExistence(timeout: 5))
        sleep(1)
        app.buttons["Edit & Resend"].tap()
        XCTAssertTrue(app.staticTexts["edit-warning"].waitForExistence(timeout: 5))
        let went = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'look at this'")).firstMatch
        XCTAssertFalse(went.exists, "too slow a run: the file was there before the edit began")
        XCTAssertTrue(went.waitForExistence(timeout: 35))
        sleep(1)
        XCTAssertTrue(app.staticTexts["edit-warning"].exists, "still changing the earlier message")
        XCTAssertTrue(box.contains("Round 395"), "box: \(box)")
        XCTAssertTrue(old.exists, "the earlier message was not replaced")
    }

    private func open(after seconds: Int) { open(["-uploadFails", "\(seconds)"]) }

    private func open(_ more: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-draft:c1", "", "-withFile"] + more
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        XCTAssertTrue(file.waitForExistence(timeout: 5))
        field.tap()
    }

    private var file: XCUIElement { app.staticTexts["notes.txt"].firstMatch }

    private func expect(_ words: String) {
        let back = XCTNSPredicateExpectation(predicate: NSPredicate { [unowned self] _, _ in self.box == words }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [back], timeout: 25), .completed, "box: \(box)")
        XCTAssertTrue(file.exists, "the file is back too")
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'look at this'")).count, 0, "nothing was sent")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "upload-failed"; shot.lifetime = .keepAlways
        add(shot)
    }
}
