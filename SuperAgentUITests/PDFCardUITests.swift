import XCTest

/// A PDF in a reply is a card (first page, pages, size); tapping one opens the
/// viewer and Back returns to the chat. A file named .pdf that is not one, and
/// a missing file, show as cards that do not open. Runs on the `-pdfHarness`
/// transcript: a 3-page PDF, a 200-page 22 MB one, a fake and a missing one.
/// Both orientations; set the appearance with `simctl ui` and name it in
/// `PDF_MODE`. Pictures to `SHOTS_DIR` when set (landscape ones come sideways).
@MainActor
final class PDFCardUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    private func shot(_ name: String) {
        let picture = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: picture)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = env["SHOTS_DIR"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
    }

    func testPDFCardsOpenAndComeBack() throws {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        // The phone app is portrait only (project.yml); the iPad turns.
        let turns: [(String, UIDeviceOrientation)] = device == "ipad"
            ? [("portrait", .portrait), ("landscape", .landscapeLeft)] : [("portrait", .portrait)]
        for (oname, orientation) in turns {
            do {
                let mode = env["PDF_MODE"] ?? "light"
                XCUIDevice.shared.orientation = orientation
                let app = XCUIApplication()
                app.launchArguments = ["-scrollHarness", "-pdfHarness"]
                app.launch()
                XCUIDevice.shared.orientation = orientation
                let cards = app.descendants(matching: .any).matching(identifier: "pdf-card")
                XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 20), "the PDF cards are drawn")
                let report = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '3 pages'")).firstMatch
                XCTAssertTrue(report.waitForExistence(timeout: 20), "the report card says 3 pages")
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '200 pages'")).firstMatch.waitForExistence(timeout: 30))
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Not a readable PDF'")).firstMatch.exists)
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'File not found'")).firstMatch.exists)
                let bigCard = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '200 pages'")).firstMatch
                if app.keyboards.count > 0 { app.swipeDown() }
                for _ in 0..<6 where !bigCard.isHittable { app.swipeUp() }
                Thread.sleep(forTimeInterval: 1)
                let f = app.windows.firstMatch.frame
                print("PDFCARD frame \(oname): \(f)")
                if orientation.isLandscape { XCTAssertGreaterThan(f.width, f.height, "the app turned to landscape") }
                let name = "ios-\(device)-\(oname)-\(mode)"
                shot(name + "-cards")
                // The big one: open, see a page, come back.
                let big = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '200 pages'")).firstMatch
                // A small screen: the keyboard may be up and the card above the fold.
                if app.keyboards.count > 0 { app.swipeDown() }
                for _ in 0..<6 where !big.isHittable { app.swipeUp() }
                big.tap()
                XCTAssertTrue(app.navigationBars["big.pdf"].waitForExistence(timeout: 60), "the viewer opens on big.pdf")
                Thread.sleep(forTimeInterval: 2)
                shot(name + "-viewer")
                let back = app.navigationBars["big.pdf"].buttons.firstMatch
                if back.exists { back.tap() } else {
                    // The folded Duo keeps Back in its own rail, not the bar.
                    app.buttons.matching(NSPredicate(format: "label == 'Back' OR identifier == 'BackButton'")).firstMatch.tap()
                }
                XCTAssertTrue(report.waitForExistence(timeout: 10), "Back returns to the chat")
                // A card that cannot open does nothing.
                if app.keyboards.count > 0 { app.swipeDown() }
                app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'File not found'")).firstMatch.tap()
                Thread.sleep(forTimeInterval: 1)
                XCTAssertFalse(app.navigationBars["missing.pdf"].exists, "a missing file does not open")
                app.terminate()
            }
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
