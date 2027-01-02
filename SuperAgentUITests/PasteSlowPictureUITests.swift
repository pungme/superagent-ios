import UIKit
import XCTest

/// ⌘V with a picture that is slow to arrive (`-slowPaste`: a made-up one, as from another device's
/// clipboard): the app keeps answering, and nothing is sent until the picture is here or has failed.
///
/// The delay is long on purpose: a UI test takes four to five seconds from ⌘V to the send, and with
/// a three second picture the send came after it and the wait was never tried.
final class PasteSlowPictureUITests: XCTestCase {
    private static let delay: TimeInterval = 15
    private var app: XCUIApplication!
    private var field: XCUIElement { app.descendants(matching: .any)["composer-field"].firstMatch }
    private var loading: XCUIElement { app.descendants(matching: .any)["Loading photo"].firstMatch }
    private var send: XCUIElement { app.buttons["Send"].firstMatch }
    private var box: String { field.value as? String ?? "" }

    func testSendIsUnavailableUntilThePictureIsHere() throws {
        open()
        paste(words: "look at ", then: "this")
        XCTAssertFalse(send.isEnabled, "nothing goes without the picture it was written for")
        keep("paste-loading")
        expectArrival()
        XCTAssertEqual(box, "look at this", "the words are as they were")
        XCTAssertTrue(send.isEnabled)
        XCTAssertFalse(app.images["Sent photo"].exists, "nothing goes by itself")
        send.tap()
        expectOneSend(of: "look at this")
    }

    func testAFailedPasteLeavesTheWordsAndSendWorks() throws {
        open(fails: true)
        paste(words: "look at ", then: "this")
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(loading.waitForNonExistence(timeout: Self.delay + 10))
        XCTAssertFalse(app.buttons["Remove photo"].exists)
        XCTAssertEqual(box, "look at this")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(said("look at this").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.images["Sent photo"].exists)
        keep("paste-failed-sent")
    }

    /// The same with a keyboard's Return. Words alone first: a simulator where not even those go
    /// out with Return cannot say anything about the paste.
    func testReturnSendsNothingUntilThePictureIsHere() throws {
        open()
        app.typeText("words alone")
        app.typeKey(.return, modifierFlags: [])
        guard said("words alone").firstMatch.waitForExistence(timeout: 5) else {
            keep("return-alone-not-sent")
            throw XCTSkip("Return does not send on this simulator, also without a picture (box: \(box))")
        }
        paste(words: "look at ", then: "this")
        app.typeKey(.return, modifierFlags: [])
        sleep(1)
        XCTAssertTrue(loading.exists, "too slow a run: Return was not tried during the paste")
        XCTAssertEqual(box, "look at this", "Return during the paste keeps the words")
        XCTAssertEqual(said("look at this").count, 0)
        expectArrival()
        XCTAssertEqual(said("look at this").count, 0, "nothing goes by itself")
        app.typeKey(.return, modifierFlags: [])
        expectOneSend(of: "look at this")
    }

    private func open(fails: Bool = false) {
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60), format: format).image { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
        }
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-slowPaste", "\(Self.delay)",
                               "-slowPasteFails", fails ? "YES" : "NO"]
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
    }

    /// Types, pastes, and types on while the picture is on its way.
    private func paste(words: String, then more: String) {
        app.typeText(words)
        app.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(loading.waitForExistence(timeout: 5), "the picture's place shows at once")
        app.typeText(more)
        XCTAssertEqual(box, words + more, "typing goes on while the picture is on its way")
        XCTAssertTrue(loading.exists, "the picture is still on its way")
    }

    private func expectArrival() {
        XCTAssertTrue(app.buttons["Remove photo"].waitForExistence(timeout: Self.delay + 10), "the picture is in the box")
        XCTAssertFalse(loading.exists)
    }

    private func expectOneSend(of words: String) {
        XCTAssertTrue(app.images["Sent photo"].waitForExistence(timeout: 5), "the picture went with the words")
        sleep(1)
        XCTAssertEqual(app.images.matching(NSPredicate(format: "label == %@", "Sent photo")).count, 1, "one picture sent")
        XCTAssertEqual(said(words).count, 1, "one message sent")
        XCTAssertFalse(app.buttons["Remove photo"].exists, "no picture is left behind in the box")
        XCTAssertFalse(box.contains(words), "no words are left behind in the box")
        keep("paste-sent")
    }

    /// The words as a message in the conversation (the box is a text field, not a text).
    private func said(_ words: String) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label == %@", words))
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
