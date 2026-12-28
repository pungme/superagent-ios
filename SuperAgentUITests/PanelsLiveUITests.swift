import XCTest

/// Package D against a real Mac build this simulator is paired with (opt in: TEST_RUNNER_PANELS_LIVE=<the Mac's project folder>,
/// PANELS_CHAT, PANELS_SHOTS=<folder>, PANELS_NAME=iphone|ipad). It changes that project, so only ever a throwaway one.
@MainActor
final class PanelsLiveUITests: XCTestCase {
    private let app = XCUIApplication()
    private let env = ProcessInfo.processInfo.environment
    private var root = ""

    override func setUp() async throws {
        guard let r = env["PANELS_LIVE"] else { throw XCTSkip("needs a paired test Mac") }
        root = r
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .light
        app.launchArguments = ["-openRealChat", env["PANELS_CHAT"] ?? "", "-noKeyboard"]
        app.launch()
        XCTAssertTrue(app.buttons["chat-more"].firstMatch.waitForExistence(timeout: 20))
        sleep(3)
        if app.alerts.buttons["Not Now"].exists { app.alerts.buttons["Not Now"].tap() }
    }

    private func shot(_ name: String) {
        guard let out = env["PANELS_SHOTS"] else { return }
        for (mode, a) in [("dark", XCUIDevice.Appearance.dark), ("light", .light)] {
            XCUIDevice.shared.appearance = a
            sleep(1)
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(out)/\(env["PANELS_NAME"] ?? "x")-\(name)-\(mode).png"))
        }
    }

    private func menu(_ item: String) {
        app.buttons["chat-more"].firstMatch.tap()
        let b = app.buttons[item].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 5), item)
        b.tap()
    }

    func testEditAFile() throws {
        let file = URL(fileURLWithPath: root + "/footer.css")
        try "footer { color: grey }\n".write(to: file, atomically: true, encoding: .utf8)
        menu("Files")
        let row = app.staticTexts["footer.css"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        let edit = app.buttons["file-edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 10)); edit.tap()
        let text = app.textViews["file-editor"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap(); text.typeText("/* \"dark\" -- too */\n")
        shot("file-edit")
        app.buttons["file-save"].firstMatch.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 10))
        let now = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(now.contains("/* \"dark\" -- too */"), "as typed, no smart quotes or dashes: \(now)")
        XCTAssertTrue(now.contains("footer { color: grey }"))

        edit.tap()
        XCTAssertTrue(text.waitForExistence(timeout: 10))
        text.tap(); text.typeText("mine")
        let theirs = now + "/* the agent, just now */\n"
        try theirs.write(to: file, atomically: true, encoding: .utf8)
        app.buttons["file-save"].firstMatch.tap()
        XCTAssertTrue(app.alerts["The file changed on the Mac"].waitForExistence(timeout: 10))
        shot("file-changed")
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), theirs, "the newer version is not touched")
        app.alerts.buttons["Keep editing"].tap()
        XCTAssertTrue((text.value as? String)?.contains("mine") == true)
        app.buttons["Cancel"].firstMatch.tap()
        app.alerts.buttons["Discard"].tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5))
    }

    func testContacts() {
        menu("Contacts")
        XCTAssertTrue(app.buttons["contact-row"].firstMatch.waitForExistence(timeout: 10))
        shot("contacts")
        app.buttons.matching(NSPredicate(format: "identifier == 'contact-row' AND label CONTAINS 'Ada Berg'")).firstMatch.tap()
        XCTAssertTrue(app.textFields["contact-name"].firstMatch.waitForExistence(timeout: 5))
        shot("contact")
        app.buttons["Close"].firstMatch.tap()
        app.buttons["contact-add"].firstMatch.tap()
        let name = app.textFields["contact-name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("Zoe \(env["PANELS_NAME"] ?? "")")
        app.buttons["contact-save"].firstMatch.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
    }

    func testBoard() {
        menu("Todo")
        let card = app.staticTexts["Darken the footer on every page"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10)); card.tap()
        let tag = app.textFields["card-tag"].firstMatch
        XCTAssertTrue(app.buttons["card-hand"].firstMatch.waitForExistence(timeout: 10))
        _ = app.buttons["card-picture"].firstMatch.waitForExistence(timeout: 10)
        shot("card")
        for _ in 0..<4 where !tag.isHittable { app.swipeUp(velocity: .slow) }
        let t = "Design \(env["PANELS_NAME"] ?? "")"
        tag.tap(); tag.typeText(t + "\n")
        XCTAssertTrue(app.staticTexts[t].firstMatch.waitForExistence(timeout: 10))
        let del = app.buttons["card-delete"].firstMatch
        for _ in 0..<4 where !del.isHittable { app.swipeUp(velocity: .slow) }
        del.tap()
        XCTAssertTrue(app.alerts["Delete “Darken the footer on every page”?"].waitForExistence(timeout: 5))
        shot("card-delete")
        app.alerts.buttons["Cancel"].tap()
        app.buttons["Close"].firstMatch.tap()

        // The other card goes to an agent, whose conversation opens; then one is deleted.
        let other = app.staticTexts["Hand me over"].firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5)); other.tap()
        let hand = app.buttons["card-hand"].firstMatch
        XCTAssertTrue(hand.waitForExistence(timeout: 5)); hand.tap()
        XCTAssertTrue(hand.waitForNonExistence(timeout: 30))
        sleep(4)
        shot("card-handed")
    }

    func testAddAndRemoveAPicture() {
        menu("Todo")
        let card = app.buttons["Write the pricing page"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10)); card.tap()
        let add = app.buttons["Add pictures"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for _ in 0..<4 where !add.isHittable { app.swipeUp(velocity: .slow) }
        add.tap()
        let photo = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15)); photo.tap()
        app.buttons["Add"].firstMatch.tap()
        let picture = app.buttons["card-picture"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 40), "added, and read back from the Mac")
        shot("card-picture")
        picture.tap()
        let bin = app.buttons["Remove picture"].firstMatch
        XCTAssertTrue(bin.waitForExistence(timeout: 5)); shot("card-picture-open"); bin.tap()
        XCTAssertTrue(app.alerts["Remove this picture?"].waitForExistence(timeout: 5), "asks first")
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(picture.waitForNonExistence(timeout: 10))
    }

    func testDeleteACard() {
        menu("Todo")
        let card = app.staticTexts["Delete me"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10)); card.tap()
        let del = app.buttons["card-delete"].firstMatch
        XCTAssertTrue(app.buttons["card-hand"].firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<4 where !del.isHittable { app.swipeUp(velocity: .slow) }
        del.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10))
    }

    /// The agent's page in the person's own browser: seen small and in full screen, and only looked at.
    func testLookAtThePage() throws {
        let small = app.buttons["mirror-pip"].firstMatch
        let sim = app.buttons["Close the simulator"].firstMatch
        if sim.waitForExistence(timeout: 3) { sim.tap() }
        // Put away before: back from its bar.
        let back = app.buttons.matching(NSPredicate(format: "label CONTAINS 'superagent.computer'")).firstMatch
        if !small.waitForExistence(timeout: 3), back.exists { back.tap() }
        XCTAssertTrue(small.waitForExistence(timeout: 30))
        sleep(3); shot("brave-small")
        small.tap()
        XCTAssertTrue(app.staticTexts["page-address"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["page-address"].firstMatch.label.hasPrefix("https://"))
        XCTAssertFalse(app.textFields["Open a page on the Mac…"].exists, "no address can be opened from here")
        sleep(3); shot("brave")
    }

    /// PANELS_SIM names the device to start. PANELS_OWN=1: it is the very one this runs on, which then shows itself. Home puts
    /// this app away, and on an iPad a swipe in the picture scrolls its own sidebar first.
    /// From another device: a swipe and Home, with a picture after each to look at.
    func testStartSwipeAndHome() throws {
        let want = env["PANELS_SIM"] ?? ""
        if app.buttons["Close the simulator"].firstMatch.waitForExistence(timeout: 3) || want.isEmpty { throw XCTSkip("it has one already") }
        menu("Start a simulator…")
        XCTAssertTrue(app.buttons["sim-device"].firstMatch.waitForExistence(timeout: 20))
        shot("sim-pick")
        app.buttons.matching(NSPredicate(format: "identifier == 'sim-device' AND label BEGINSWITH %@", want)).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Start a simulator"].waitForNonExistence(timeout: 90), "closes once it is there")
        XCTAssertTrue(app.buttons["mirror-pip"].firstMatch.waitForExistence(timeout: 20))
        sleep(4)
        let sims = app.buttons.matching(identifier: "mirror-pip").allElementsBoundByIndex
        sims.last!.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let home = app.buttons["sim-home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 20))
        shot("sim")
        let own = env["PANELS_OWN"] == "1"
        if own {
            // The device shows itself: a finger down the picture's left side scrolls its own sidebar.
            let row = app.staticTexts["mff-landingpage"].firstMatch
            let before = row.exists ? row.frame.minY : nil
            if UIDevice.current.userInterfaceIdiom == .pad, let before {
                let pic = app.otherElements["sim-picture"].firstMatch.exists ? app.otherElements["sim-picture"].firstMatch : app.images["sim-picture"].firstMatch
                XCTAssertTrue(pic.waitForExistence(timeout: 5))
                let f = pic.frame, w = app.windows.firstMatch.frame
                let k = min(f.width / w.width, f.height / w.height)
                let o = CGPoint(x: f.midX - w.width * k / 2, y: f.midY - w.height * k / 2)
                func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
                    app.windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: o.x + x * k, dy: o.y + y * k))
                }
                at(160, w.height * 0.7).press(forDuration: 0.02, thenDragTo: at(160, w.height * 0.4), withVelocity: 600, thenHoldForDuration: 0)
                sleep(3); shot("sim-swiped")
                XCTAssertTrue(!row.exists || row.frame.minY < before - 40, "the swipe in the picture scrolled the device's own list")
            }
            home.tap()
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15), "Home was pressed on this very device")
            return
        }
        // The middle of the picture, from right to left: the home screen's next page.
        home.tap(); sleep(3); shot("sim-home")
        let w = app.windows.firstMatch
        w.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45)).press(forDuration: 0.02, thenDragTo: w.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)), withVelocity: 900, thenHoldForDuration: 0)
        sleep(3); shot("sim-swiped")
    }
}
