import XCTest

/// ⌘K with real hardware keys (scripts/check-palette.py): the conversation picked has the cursor, no letter is lost,
/// and Esc gives it back. Made-up chats, no Mac.
@MainActor
final class PaletteCursorUITests: XCTestCase {
    private var app: XCUIApplication!
    private let esc = 41, ret = 40
    private func letters(_ s: String) -> [Int] { s.unicodeScalars.map { Int($0.value) - 97 + 4 } }

    override func setUp() async throws { continueAfterFailure = false }

    /// With nothing left in any message box by another test.
    private func launch(_ style: String = "Light", _ more: [String] = []) async throws {
        app = XCUIApplication()
        if ProcessInfo.processInfo.environment["PALETTE_HID_URL"] != nil {
            app.terminate()
            try await ask(["empty": true])
        }
        app.launchArguments = ["-sidebarHarness", "-paletteScope", "-AppleInterfaceStyle", style,
                               "-restore.chatId", "", "-restore.tab", "projects"] + more
        app.launch()
    }
    private func keys(_ usages: [Int], command: Bool = false) async throws {
        try await ask(["keys": usages.map { ["usage": $0, "mods": command ? [227] : []] as [String: Any] }])
    }
    private func ask(_ what: [String: Any]) async throws {
        guard let address = ProcessInfo.processInfo.environment["PALETTE_HID_URL"], let url = URL(string: address) else {
            throw XCTSkip("Run scripts/check-palette.py to supply actual Xcode 27 hardware keys")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: what)
        let (data, _) = try await URLSession.shared.data(for: request)
        let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(answer?["ok"] as? Bool, true, "scripts/check-palette.py did not do it")
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private var palette: XCUIElement { app.textFields["palette-field"] }
    private func openPalette(_ query: String) async throws {
        // XCTest's typing plugs in a keyboard of its own; as it goes, iOS sends keys to the on-screen one for a moment.
        try await Task.sleep(for: .seconds(1))
        try await keys(letters("k"), command: true)
        XCTAssertTrue(palette.waitForExistence(timeout: 8))
        palette.typeText(query)
        XCTAssertTrue(app.buttons.matching(identifier: "palette-row").matching(NSPredicate(format: "value == 'Selected' AND label BEGINSWITH %@", query)).firstMatch.waitForExistence(timeout: 5))
    }
    /// The message box with the cursor in it; an iPad can have a second one beside it.
    private func box(_ words: String? = nil) -> XCUIElement {
        let boxes = app.descendants(matching: .any).matching(identifier: "composer-field").matching(NSPredicate(format: "hasKeyboardFocus == true"))
        return (words.map { boxes.matching(NSPredicate(format: "value == %@", $0)) } ?? boxes).firstMatch
    }
    /// The box of `words`, with the cursor, and nothing of it sent.
    private func assertBox(_ words: String, _ why: String, line: UInt = #line) {
        XCTAssertTrue(box(words).waitForExistence(timeout: 6), why + " — box: \(box().exists ? String(describing: box().value) : "none with the cursor")", line: line)
    }
    private func clear(_ n: Int) { box().typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: n)) }

    /// Return and the words in one burst: first opening, the same Conductor again, another workspace, back to one seen.
    func testTypingRightAfterReturnLandsInTheBox() async throws {
        try await launch()
        for (i, project) in ["Work Project 1", "Work Project 1", "Hobby Project 1", "Personal Project 1", "Work Project 1"].enumerated() {
            try await openPalette(project)
            try await keys([ret] + letters("hello"))
            XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
            assertBox("hello", "pick \(i): \(project)")
            try await keys(letters("there"))
            assertBox("hellothere", "the cursor stays, pick \(i)")
            clear(10)
        }
    }

    func testOrdinaryChatAndAgentTakeTheCursor() async throws {
        try await launch()
        for title in ["Hobby Project 1 Notes", "Personal Project 1 Agent", "Hobby Project 1 Notes", "Personal Project 1 Agent"] {
            try await openPalette(title)
            try await keys([ret] + letters("note"))
            assertBox("note", title)
            clear(4)
        }
    }

    func testAPickByTapTakesTheCursor() async throws {
        try await launch()
        for _ in 0..<2 {
            try await openPalette("Work Project 1")
            app.buttons.matching(identifier: "palette-row").firstMatch.tap()
            XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
            try await keys(letters("tap"))
            assertBox("tap", "after a tap")
            clear(3)
        }
    }

    func testEscGivesTheCursorBack() async throws {
        try await launch()
        try await openPalette("Work Project 1")
        try await keys([ret] + letters("ab"))
        assertBox("ab", "opened")
        // The hand-over is long over.
        try await Task.sleep(for: .seconds(2))
        try await openPalette("Hobby Project 1")
        try await keys([esc] + letters("cd"))
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
        assertBox("abcd", "Esc: back in the box it came from")
        clear(4)
    }

    /// Return twice: the second is not the message box's, and the draft that waits there is not sent.
    func testReturnNeverSendsTheDraftThatWaits() async throws {
        try await launch()
        try await openPalette("Work Project 1")
        try await keys([ret] + letters("draft"))
        assertBox("draft", "opened")
        try await openPalette("Hobby Project 1")
        try await keys([ret])
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
        try await openPalette("Work Project 1")
        try await keys([ret])
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
        assertBox("draft", "the draft still waits, unsent")
        clear(5)
    }

    /// Return twice and more words: the second Return sends nothing, and the words go after the draft, not into it.
    func testWordsGoAfterTheDraftThatWaits() async throws {
        try await launch()
        try await openPalette("Work Project 1")
        try await keys([ret] + letters("draft"))
        assertBox("draft", "opened")
        try await openPalette("Hobby Project 1")
        try await keys([ret])
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
        try await openPalette("Work Project 1")
        try await keys([ret, ret] + letters("more"))
        assertBox("draftmore", "typed at once")
        try await openPalette("Hobby Project 1")
        try await keys([ret])
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
        try await openPalette("Work Project 1")
        try await keys([ret])
        XCTAssertTrue(palette.waitForNonExistence(timeout: 5))
        try await Task.sleep(for: .seconds(2))
        try await keys(letters("late"))
        assertBox("draftmorelate", "typed once the box has the cursor")
        clear(13)
    }

    /// Opened and picked by touch: the on-screen keyboard stays down, as before.
    func testTouchLeavesTheKeyboardDown() async throws {
        try await launch("Light", ["-palette"])
        XCTAssertTrue(palette.waitForExistence(timeout: 8))
        palette.typeText("Work Project 1")
        try XCTSkipIf(!app.keyboards.firstMatch.waitForExistence(timeout: 5), "This simulator shows no on-screen keyboard")
        app.buttons.matching(identifier: "palette-row").firstMatch.tap()
        XCTAssertTrue(app.buttons["chat-more"].firstMatch.waitForExistence(timeout: 8))
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "nobody asked for the keyboard")
    }

    func testPictures() async throws {
        for style in ["Light", "Dark"] {
            try await launch(style)
            try await openPalette("Work Project 1")
            shot("\(style)-search")
            try await keys([ret])
            XCTAssertTrue(box().waitForExistence(timeout: 8))
            try await Task.sleep(for: .seconds(1.5))
            shot("\(style)-after-pick")
            try await keys(letters("hello"))
            assertBox("hello", style)
            shot("\(style)-typed")
            clear(5)
            app.terminate()
        }
    }
}
