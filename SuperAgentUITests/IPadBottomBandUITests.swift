import XCTest

/// iPad Conductor, no solid band under the composer (the black band the person saw in 1.0.5 and again in 1.0.7): the
/// bottom edge of the window is drawn by the app, in every layout — landscape split with an agent open on the right,
/// portrait, light and dark, composer focused or not. A band of the window's own black shows as pixels that are
/// (almost) pure black in the bottom rows of the screen. `SHOTS_DIR` keeps screenshots, `HOLD` pauses for a look.
@MainActor
final class IPadBottomBandUITests: XCTestCase {
    /// Luminance 0…255 of the pixel at (x, y) of the image, in pixels.
    private func luma(_ cg: CGImage, x: Int, y: Int) -> Int {
        var px = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let one = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return 255 }
        ctx.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(px[0]) * 299 + Int(px[1]) * 587 + Int(px[2]) * 114) / 1000
    }

    /// Fails when the bottom rows of the screen hold a run of near-black wider than a pill: the window's black,
    /// not the app's own surface (the darkest surface of the app is well above 8).
    private func assertNoBand(_ app: XCUIApplication, _ tag: String, file: StaticString = #filePath, line: UInt = #line) {
        let shot = app.screenshot()
        let image = shot.image
        guard let cg = image.cgImage else { return XCTFail("no screenshot", file: file, line: line) }
        if let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("band-\(tag).png"))
        }
        let w = cg.width, h = cg.height
        // A landscape iPad's XCUIScreenshot is a rotated, cropped capture: the host's simctl shot is checked instead.
        guard h > w else { return }
        // The bottom rows, away from the home indicator's own pill in the middle and the corners.
        for rowFromBottom in [4, 12, 24, 40, 60] {
            let y = h - rowFromBottom
            var dark = 0, samples = 0
            for i in 1..<40 {
                let x = w * i / 40
                if abs(x - w / 2) < w / 12 { continue } // the home indicator
                samples += 1
                if luma(cg, x: x, y: y) < 8 { dark += 1 }
            }
            XCTAssertLessThan(dark, 6, "\(tag): \(dark) of \(samples) samples \(rowFromBottom)px above the bottom edge are the window's black",
                              file: file, line: line)
        }
    }

    /// `BAND_MARK`: a file the host watches; writing a tag there asks it for a `simctl io` screenshot of the whole
    /// screen (the test's own screenshot of a landscape iPad is cropped), then a pause lets it be taken.
    private func mark(_ tag: String) {
        guard let path = ProcessInfo.processInfo.environment["BAND_MARK"] else { return }
        try? tag.write(toFile: path, atomically: true, encoding: .utf8)
        sleep(4)
    }

    private func open(landscape: Bool, dark: Bool) throws -> XCUIApplication {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("iPad only") }
        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
        XCUIDevice.shared.appearance = dark ? .dark : .light
        let app = ProcessInfo.processInfo.environment["BAND_APP"].map { XCUIApplication(bundleIdentifier: $0) } ?? XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorMany", "-tab", "projects",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 15))
        row.tapConductorRow()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "conductor-agents").firstMatch.waitForExistence(timeout: 15))
        sleep(2)
        return app
    }

    private func walk(landscape: Bool, dark: Bool) throws {
        let app = try open(landscape: landscape, dark: dark)
        let tag = "\(landscape ? "land" : "port")-\(dark ? "dark" : "light")"
        mark("\(tag)-1-conductor")
        assertNoBand(app, "\(tag)-conductor")
        // The composer focused: the keyboard (or, with a hardware keyboard, only its strip) is up.
        app.composerField.tap()
        sleep(2)
        mark("\(tag)-2-typing")
        assertNoBand(app, "\(tag)-typing")
        // An agent opened (the right pane on a wide screen), and back, and another.
        let agents = ["Darken the footer", "Investigate the slow search"]
        for (i, title) in agents.enumerated() {
            let card = app.staticTexts[title].firstMatch
            guard card.waitForExistence(timeout: 5), card.isHittable else { continue }
            card.tap()
            sleep(2)
            mark("\(tag)-3-agent\(i)")
            assertNoBand(app, "\(tag)-agent\(i)")
            let back = app.buttons["All agents"]
            if back.waitForExistence(timeout: 5) { back.tap() }
            sleep(1)
            mark("\(tag)-4-back\(i)")
            assertNoBand(app, "\(tag)-back\(i)")
        }
        app.terminate()
    }

    func testLandscapeLight() throws { try walk(landscape: true, dark: false) }
    func testLandscapeDark() throws { try walk(landscape: true, dark: true) }
    func testPortraitLight() throws { try walk(landscape: false, dark: false) }
    func testPortraitDark() throws { try walk(landscape: false, dark: true) }
}
