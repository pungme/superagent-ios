import XCTest

/// Attach a photo from the library and see it in the composer, then in the
/// sent message. The simulator's library must hold a photo (the runner adds one
/// with `simctl addmedia` before this runs); without one the test skips.
final class AttachPhotoTests: XCTestCase {
    func testPickedPhotoShowsInComposerAndInSentMessage() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects"]
        app.launch()

        let attach = app.buttons["Attach"]
        XCTAssertTrue(attach.waitForExistence(timeout: 15))
        attach.tap()
        app.buttons["Photos & Videos"].tap()

        // The picker is out of process: its photos are images in its own sheet.
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo'")).firstMatch
        guard photo.waitForExistence(timeout: 15) else { throw XCTSkip("no photo in the simulator's library") }
        photo.tap()
        let addButton = app.buttons["Add"]
        if addButton.waitForExistence(timeout: 3) { addButton.tap() }

        let chip = app.buttons["Remove photo"]
        XCTAssertTrue(chip.waitForExistence(timeout: 20), "the picked photo sits in the composer")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "attach-composer"; shot.lifetime = .keepAlways; add(shot)

        app.buttons["Send"].tap()
        let sent = app.images["Sent photo"]
        XCTAssertTrue(sent.waitForExistence(timeout: 20), "the photo shows in the sent message")
        let after = XCTAttachment(screenshot: app.screenshot())
        after.name = "attach-sent"; after.lifetime = .keepAlways; add(after)
    }
}
