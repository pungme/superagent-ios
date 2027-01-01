import XCTest

/// The search list's spacing while it moves: the selected row stays whole, a heading comes with its first row, a new
/// query starts at the top. Real hardware keys (scripts/check-palette.py), made-up chats, light and dark pictures.
@MainActor
final class PaletteSpacingUITests: XCTestCase {
    private var app: XCUIApplication!
    private let down = 81, up = 82

    override func setUp() async throws { continueAfterFailure = false }

    private func launch(_ style: String, _ more: [String] = []) async throws {
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-paletteScope", "-palette", "-AppleInterfaceStyle", style,
                               "-restore.chatId", "", "-restore.tab", "projects"] + more
        app.launch()
        XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 10))
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        // The Conductors come a moment after the rest.
        XCTAssertTrue(heading("Recent").waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
    }
    private func press(_ usage: Int) async throws {
        guard let address = ProcessInfo.processInfo.environment["PALETTE_HID_URL"], let url = URL(string: address) else {
            throw XCTSkip("Run scripts/check-palette.py to supply actual Xcode 27 hardware keys")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["usage": usage, "mods": [Int]()] as [String: Any])
        let (data, _) = try await URLSession.shared.data(for: request)
        let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(answer?["ok"] as? Bool, true, "Hardware keys must reach the simulator")
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private var list: XCUIElement { app.scrollViews.containing(.button, identifier: "palette-row").firstMatch }
    private var selected: XCUIElement {
        app.buttons.matching(identifier: "palette-row").matching(NSPredicate(format: "value == 'Selected'")).firstMatch
    }
    private func heading(_ name: String) -> XCUIElement {
        list.staticTexts.matching(NSPredicate(format: "label ==[c] %@", name)).firstMatch
    }
    /// All of it inside the list, once the scroll has settled.
    private func assertWhole(_ element: XCUIElement, clear: CGFloat = 0, _ why: String, line: UInt = #line) async throws {
        var seen = CGRect.zero
        for _ in 0..<20 {
            if element.exists {
                seen = element.frame
                let room = list.frame
                if seen.height > 0, seen.minY >= room.minY - 0.5, seen.maxY <= room.maxY - clear + 0.5 { return }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("\(why): \(seen) in \(list.frame)", line: line)
    }

    func testArrowsKeepTheRowAndItsHeadingWhole() async throws {
        for style in ["Light", "Dark"] {
            try await launch(style)
            try await assertWhole(heading("Recent"), "opens with its first heading")
            shot("\(style)-list-open")
            for step in 1...12 {
                let before = selected.label
                try await press(down)
                let moved = NSPredicate(format: "label != %@", before)
                await fulfillment(of: [expectation(for: moved, evaluatedWith: selected)], timeout: 4)
                try await assertWhole(selected, "down \(step)")
            }
            shot("\(style)-list-down")
            for _ in 1...12 { try await press(up) }
            try await assertWhole(heading("Recent"), "back at the first row, its heading too")
            try await press(up)
            await fulfillment(of: [expectation(for: NSPredicate(format: "label BEGINSWITH 'Settings'"), evaluatedWith: selected)], timeout: 4)
            try await assertWhole(selected, clear: 7, "the last row, clear of the edge")
            shot("\(style)-list-last")
            // Up to the first of the actions, from below.
            for _ in 0..<6 where !selected.label.hasPrefix("New chat, in") { try await press(up); try await Task.sleep(for: .milliseconds(300)) }
            XCTAssertTrue(selected.label.hasPrefix("New chat, in"), selected.label)
            try await assertWhole(heading("Actions"), "a section's first row shows its heading")
            shot("\(style)-list-actions")
            app.terminate()
        }
    }

    func testScrollingByTouchThenTypingStartsAtTheTop() async throws {
        for style in ["Light", "Dark"] {
            try await launch(style)
            let field = app.textFields["palette-field"]
            field.tap(); field.typeText("Project")
            try await assertWhole(heading("Conductors"), "results start with a heading")
            list.swipeUp()
            try await Task.sleep(for: .milliseconds(800))
            let title = heading("Conductors")
            XCTAssertFalse(title.exists && title.frame.minY >= list.frame.minY, "the swipe scrolled the list")
            shot("\(style)-list-scrolled")
            field.tap(); field.typeText(" 1")
            try await assertWhole(heading("Conductors"), "a new query is a new list, from its top")
            shot("\(style)-list-new-query")
            app.terminate()
        }
    }

    /// Larger Text at AX3, for the eye: icons, words and the search glyph in line.
    func testLargerTextPictures() async throws {
        for style in ["Light", "Dark"] {
            try await launch(style, ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
            shot("\(style)-list-larger-text")
            app.terminate()
        }
    }
}
