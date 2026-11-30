import XCTest

/// Reply, from a message's hold menu, with the keyboard coming up.
///
/// Reply focuses the composer for you, so the keyboard arrives without a tap on
/// the field. When the conversation made no room for it, it came up over the
/// composer and the quote, and you typed a reply you could not see. That
/// happened whenever iOS reported a hardware keyboard that was not really
/// there (see KeyboardRoom); the plain cases are pinned here too.
final class ReplyKeyboardTests: XCTestCase {
    func testTappingConversationDismissesSoftwareKeyboardWithHardwareAttached() throws {
        let app = open(["-hardwareKeyboard"])
        let field = composer(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5) else {
            throw XCTSkip("no on-screen keyboard on this simulator")
        }
        field.typeText("Keep this draft")
        let message = app.staticTexts["Better. Now check it on a phone."]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "value == %@", "Keep this draft")).firstMatch.exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "ipad-keyboard-dismissed"
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func open(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects"] + extra
        app.launch()
        return app
    }

    private func composer(_ app: XCUIApplication) -> XCUIElement {
        app.composerField
    }

    private func reply(to message: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(message.waitForExistence(timeout: 10))
        message.press(forDuration: 1.0)
        let reply = app.buttons["Reply"]
        XCTAssertTrue(reply.waitForExistence(timeout: 5), "the hold menu offers Reply")
        reply.tap()

        let cancel = app.buttons["Cancel reply"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "the quote sits above the composer")
        let keyboard = app.keyboards.firstMatch
        // A simulator with "Connect Hardware Keyboard" on never shows one, and
        // then there is nothing to be covered by.
        guard keyboard.waitForExistence(timeout: 5) else {
            throw XCTSkip("no on-screen keyboard on this simulator")
        }
        // Let the keyboard and the menu both finish moving.
        sleep(2)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "reply-keyboard"
        shot.lifetime = .keepAlways
        add(shot)

        let top = keyboard.frame.minY
        let field = composer(app)
        XCTAssertLessThanOrEqual(field.frame.maxY, top + 1, "the composer sits above the keyboard, not under it")
        XCTAssertLessThanOrEqual(cancel.frame.maxY, top + 1, "and so does the quote")
        XCTAssertTrue(field.isHittable, "you can see what you type")
    }

    func testReplyingToTheAgentKeepsTheComposerAboveTheKeyboard() throws {
        let app = open()
        try reply(to: app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Narrow, the headline holds'")).firstMatch,
                  in: app)
    }

    func testReplyingToYourOwnMessageKeepsTheComposerAboveTheKeyboard() throws {
        let app = open()
        try reply(to: app.staticTexts["Better. Now check it on a phone."], in: app)
    }

    /// A real conversation is far taller than the screen, and its messages
    /// are far taller than the harness's two-liners.
    func testReplyingInALongConversationKeepsTheComposerAboveTheKeyboard() throws {
        // TODO: re-enable. Same as ContextMenuTests' hold-after-scroll: XCUITest's press on a
        // message in the long transcript never completes on the iOS 27 simulator (the app is
        // never idle, the runner is torn down). The short-chat reply tests below pass.
        throw XCTSkip("XCUITest's press in the long transcript never completes on the iOS 27 simulator")
        let app = open(["-longTranscript"])
        // The long transcript says it more than once; the list keeps rows above the
        // screen too, so take the one actually on screen, not the first in the list.
        let matches = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Have a look in the pane'"))
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 10))
        let onScreen = matches.allElementsBoundByIndex.last { $0.isHittable } ?? matches.firstMatch
        try reply(to: onScreen, in: app)
    }

    /// GameController reports a hardware keyboard that is not really there (a
    /// phone Xcode has lent one to does), and the on-screen keyboard comes up
    /// all the same. The conversation used to take the report at its word and
    /// make no room at all.
    func testAKeyboardThatIsOnlyClaimedStillLeavesTheComposerInView() throws {
        let app = open(["-hardwareKeyboard"])
        try reply(to: app.staticTexts["Better. Now check it on a phone."], in: app)
    }

    func testTypingWithAClaimedKeyboardLeavesTheComposerInView() throws {
        let app = open(["-hardwareKeyboard"])
        let field = composer(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        let keyboard = app.keyboards.firstMatch
        guard keyboard.waitForExistence(timeout: 5) else {
            throw XCTSkip("no on-screen keyboard on this simulator")
        }
        sleep(1)
        XCTAssertLessThanOrEqual(field.frame.maxY, keyboard.frame.minY + 1, "the composer sits above the keyboard")
        XCTAssertTrue(field.isHittable)
    }

    /// Swiping a message to the right answers it, as in Messages: the quote
    /// comes up above the composer. Holding it for the menu was the only way,
    /// and nothing said so.
    func testSwipingAMessageToTheRightRepliesToIt() throws {
        // Without the keyboard: the swipe is the question, not where the keyboard pushed the rows.
        let app = open(["-noKeyboard"])
        let agent = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Narrow, the headline holds'")).firstMatch
        XCTAssertTrue(agent.waitForExistence(timeout: 10))
        agent.swipeRight()
        XCTAssertTrue(app.buttons["Cancel reply"].waitForExistence(timeout: 5), "the quote sits above the composer")
        XCTAssertTrue(app.staticTexts["Replying to the agent"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "swipe-reply-agent"
        shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Cancel reply"].tap()
        XCTAssertFalse(app.buttons["Cancel reply"].waitForExistence(timeout: 2))

        let mine = app.staticTexts["Better. Now check it on a phone."]
        XCTAssertTrue(mine.waitForExistence(timeout: 5))
        // A finger's drag, not XCUI's flick: on iOS 27 a fast synthesized swipe on a
        // right-aligned bubble can be read as the system's back gesture. (By hand,
        // a drag on your own message replies; checked on the simulator.)
        let from = mine.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        let to = from.withOffset(CGVector(dx: 140, dy: 0))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertTrue(app.staticTexts["Replying to you"].waitForExistence(timeout: 5))
    }

    /// Scrolling the conversation is still scrolling, not a reply.
    func testScrollingIsNotAReply() throws {
        let app = open(["-longTranscript"])
        let list = app.scrollViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        list.swipeDown()
        list.swipeUp()
        XCTAssertFalse(app.buttons["Cancel reply"].waitForExistence(timeout: 2))
    }
}
