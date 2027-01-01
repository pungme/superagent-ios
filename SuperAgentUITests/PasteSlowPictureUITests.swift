import UIKit
import XCTest

/// ⌘V with a picture that is slow to arrive (`-slowPaste`: a made-up one, three seconds late, as from
/// another device's clipboard): the app keeps answering, and a Return pressed meanwhile sends the
/// words together with the picture, once.
final class PasteSlowPictureUITests: XCTestCase {
    func testReturnDuringASlowPasteSendsWordsAndPictureTogether() throws {
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        UIPasteboard.general.image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 60), format: format).image { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 60, height: 60))
        }
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-slowPaste"]
        app.launch()
        let field = app.descendants(matching: .any)["composer-field"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        app.typeText("look at ")
        app.typeKey("v", modifierFlags: .command)
        let loading = app.descendants(matching: .any)["Loading photo"].firstMatch
        XCTAssertTrue(loading.waitForExistence(timeout: 2), "the picture's place shows at once")
        keep(app, "paste-loading")
        app.typeText("this")
        XCTAssertEqual(field.value as? String, "look at this", "typing goes on while the picture is on its way")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.images["Sent photo"].waitForExistence(timeout: 15), "the picture went with the words")
        XCTAssertFalse(loading.exists)
        XCTAssertFalse(app.buttons["Remove photo"].exists, "nothing is left behind in the box")
        keep(app, "paste-sent")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }
}
