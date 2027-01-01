import XCTest

/// Messages scroll past the Conductor's "2 need your decision" line, never through it (2027-01-01: the two texts lay on top
/// of each other). Made-up agents only. Pictures: `TEST_RUNNER_SHOTS_DIR=<folder>`, `TEST_RUNNER_SHOTS_NAME` before each name.
@MainActor
final class ConductorLineClearUITests: XCTestCase {
    private let app = XCUIApplication()
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var line: XCUIElement { app.buttons.matching(identifier: "conductor-needs-line").firstMatch }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func open(_ extra: [String], landscape: Bool = false) {
        if UIDevice.current.userInterfaceIdiom == .pad { XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait }
        app.launchArguments = ["-sidebarHarness", "-diagnostics.askedAt", "99999999999", "-withConductor", "-conductorMac", "-conductorMany",
                               "-tab", "projects", "-sidebar.mode", "projects", "-openChat", "cm", "-noKeyboard"] + extra
        app.launch()
        XCTAssertTrue(app.composerField.waitForExistence(timeout: 20))
        XCTAssertTrue(line.waitForExistence(timeout: 12), "the line is there")
        sleep(2)
    }

    /// The line as the screen shows it, and the whole screen kept as a picture.
    private func picture(_ name: String) throws -> [UInt8] {
        let shot = app.screenshot()
        if let dir = env["SHOTS_DIR"] {
            try shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_NAME"] ?? "")\(name).png"))
        }
        let whole = try XCTUnwrap(shot.image.cgImage), k = CGFloat(whole.width) / app.frame.width
        let f = line.frame.insetBy(dx: 6, dy: 4)
        let part = try XCTUnwrap(whole.cropping(to: CGRect(x: f.minX * k, y: f.minY * k, width: f.width * k, height: f.height * k)))
        var grey = [UInt8](repeating: 0, count: part.width * part.height)
        let drawn = CGContext(data: &grey, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: part.width,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        try XCTUnwrap(drawn).draw(part, in: CGRect(x: 0, y: 0, width: part.width, height: part.height))
        XCTAssertGreaterThan(Int(grey.max() ?? 0) - Int(grey.min() ?? 0), 40, "a real picture, with the words in it")
        return grey
    }

    /// The line's own pixels are the same wherever the messages are.
    private func scrollPast(_ place: String) throws {
        let chat = app.coordinate(withNormalizedOffset: .zero)
        let x = line.frame.midX, from = app.frame.height * 0.42
        let atEnd = try picture("\(place)-1-end")
        for (i, by) in [60.0, 35, 90, 140].enumerated() {
            chat.withOffset(CGVector(dx: x, dy: from)).press(forDuration: 0.05, thenDragTo: chat.withOffset(CGVector(dx: x, dy: from + by)),
                                                             withVelocity: .slow, thenHoldForDuration: 0.2)
            sleep(1)
            let now = try picture("\(place)-2-scrolled-\(i + 1)")
            XCTAssertEqual(now.count, atEnd.count, "\(place): the line stays where it is")
            let off = zip(now, atEnd).filter { abs(Int($0) - Int($1)) > 12 }.count
            XCTAssertLessThan(Double(off) / Double(max(atEnd.count, 1)), 0.005, "\(place), step \(i + 1): a message shows through the line")
        }
    }

    /// A Mac that does not send the whole list: the line on top of the chat.
    func testTheLineOnTop() throws {
        open([])
        XCTAssertLessThan(line.frame.midY, app.frame.midY)
        try scrollPast("top")
        // At the very start nothing hides behind it.
        let first = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Request 0' OR label BEGINSWITH 'Reply 0'")).firstMatch
        for _ in 0..<14 where !(first.exists && first.frame.minY > line.frame.maxY) { app.drawn.swipeDown(velocity: .fast) }
        sleep(2)
        _ = try picture("top-3-start")
        XCTAssertTrue(first.exists, "the first message")
        XCTAssertGreaterThanOrEqual(first.frame.minY, line.frame.maxY, "the first message starts under the line")
    }

    /// The card above the message box, on an iPad with the agents beside the chat.
    func testTheCardAboveTheBox() throws {
        open(["-macConductor", "18", "-decisions", "-decisionFeed"], landscape: true)
        XCTAssertGreaterThan(line.frame.midY, app.frame.midY)
        try scrollPast("card")
    }
}
