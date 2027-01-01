import UIKit
import XCTest

/// ⌘V with a picture that is slow to arrive (`-slowPaste`: a made-up one, as from another device's
/// clipboard): the app keeps answering, and a send asked for meanwhile goes with the picture, once.
///
/// The delay is long on purpose: a UI test takes four to five seconds from ⌘V to the send, and with
/// a three second picture the send came after it and the wait was never tried.
final class PasteSlowPictureUITests: XCTestCase {
    private static let delay: TimeInterval = 15
    private var app: XCUIApplication!
    private var field: XCUIElement { app.descendants(matching: .any)["composer-field"].firstMatch }
    private var loading: XCUIElement { app.descendants(matching: .any)["Loading photo"].firstMatch }
    private var box: String { field.value as? String ?? "" }

    func testSendDuringASlowPasteSendsWordsAndPictureTogether() throws {
        open()
        let pasted = paste(words: "look at ", then: "this")
        app.buttons["Send"].firstMatch.tap()
        expectOneSend(of: "look at this", pasted: pasted)
    }

    /// The same with a keyboard's Return. Words alone first: a simulator where not even those go
    /// out with Return cannot say anything about the paste.
    func testReturnDuringASlowPasteSendsWordsAndPictureTogether() throws {
        open()
        app.typeText("words alone")
        app.typeKey(.return, modifierFlags: [])
        guard said("words alone").firstMatch.waitForExistence(timeout: 5) else {
            keep("return-alone-not-sent")
            throw XCTSkip("Return does not send on this simulator, also without a picture (box: \(box))")
        }
        let pasted = paste(words: "look at ", then: "this")
        app.typeKey(.return, modifierFlags: [])
        expectOneSend(of: "look at this", pasted: pasted)
    }

    private func open() {
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60), format: format).image { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
        }
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-slowPaste", "\(Self.delay)"]
        app.launch()
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
    }

    /// Types, pastes, and types on while the picture is on its way. When ⌘V was pressed.
    private func paste(words: String, then more: String) -> Date {
        app.typeText(words)
        let pasted = Date()
        app.typeKey("v", modifierFlags: .command)
        XCTAssertTrue(loading.waitForExistence(timeout: 5), "the picture's place shows at once")
        keep("paste-loading")
        app.typeText(more)
        XCTAssertEqual(box, words + more, "typing goes on while the picture is on its way")
        XCTAssertTrue(loading.exists, "the picture is still on its way when the send is asked for")
        return pasted
    }

    private func expectOneSend(of words: String, pasted: Date) {
        // Asked for before the picture came: nothing goes yet, and nothing is lost.
        let held = loading.exists && box == words && !app.images["Sent photo"].exists
        XCTAssertLessThan(Date().timeIntervalSince(pasted), Self.delay, "too slow a run: the send was not tried during the paste")
        XCTAssertTrue(held, "the send waits for the picture, the words still in the box")
        keep("paste-waiting")
        XCTAssertTrue(app.images["Sent photo"].waitForExistence(timeout: Self.delay + 10), "the picture went with the words")
        sleep(1)
        XCTAssertEqual(app.images.matching(NSPredicate(format: "label == %@", "Sent photo")).count, 1, "one picture sent")
        XCTAssertEqual(said(words).count, 1, "one message sent")
        XCTAssertFalse(loading.exists)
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
