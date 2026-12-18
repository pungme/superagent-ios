import XCTest

/// Three spaces; the first two are an anonymized subset of data_copy (2026-12-18).
/// No live Mac or database. Same test runs on iPhone and iPad, light and dark.
@MainActor
final class CommandPaletteScopeUITests: XCTestCase {
    private var app: XCUIApplication!
    private func launch(_ style: String) {
        app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-paletteScope", "-palette", "-AppleInterfaceStyle", style,
                               "-restore.chatId", "", "-restore.tab", "projects"]
        app.launch()
        XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 10))
    }
    /// The host test script forwards hardware keys through Xcode 27's dtuhidd.
    /// No app-side test action: these pass through the real keyboard handlers.
    private func key(_ usage: Int, mods: [Int] = []) async throws {
        guard let address = ProcessInfo.processInfo.environment["PALETTE_HID_URL"], let url = URL(string: address) else {
            throw XCTSkip("Run scripts/check-palette.py to supply actual Xcode 27 hardware keys")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["usage": usage, "mods": mods])
        let (data, _) = try await URLSession.shared.data(for: request)
        let answer = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        XCTAssertEqual(answer?["ok"] as? Bool, true, "Hardware key must reach the simulator")
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func search(_ query: String) {
        let field = app.textFields["palette-field"]
        field.tap(); field.typeText(query)
    }
    private func choose(_ title: String) {
        let row = app.descendants(matching: .any).matching(identifier: "palette-row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title + ",")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let closed = NSPredicate(format: "exists == false")
        expectation(for: closed, evaluatedWith: app.textFields["palette-field"])
        waitForExpectations(timeout: 5)
    }
    private func assertMain(_ project: String) {
        let title = app.descendants(matching: .any).matching(identifier: "conductor-summary")
            .matching(NSPredicate(format: "label BEGINSWITH %@", project + " Conductor,")).firstMatch
        // The phone combines its project name into the accessible Conductor button.
        // The iPad's split keeps the project name and Conductor chat title separate.
        if UIDevice.current.userInterfaceIdiom == .phone {
            let found = title.waitForExistence(timeout: 8)
            XCTAssertTrue(found)
        } else {
            XCTAssertTrue(app.staticTexts[project].firstMatch.waitForExistence(timeout: 8))
        }
    }
    func testCrossWorkspaceTouchLightAndDark() async throws {
        continueAfterFailure = false
        for style in ["Light", "Dark"] {
            for project in ["Work Project 1", "Personal Project 1", "Hobby Project 1"] {
                launch(style); search(project)
                shot("\(style)-results-\(project)")
                choose(project)
                XCTAssertTrue(app.buttons["chat-more"].firstMatch.waitForExistence(timeout: 8))
                assertMain(project)
                shot("\(style)-main-\(project)")
                app.terminate()
            }
        }
    }
    func testAgentAndOrdinaryChatKeyboardLightAndDark() async throws {
        continueAfterFailure = false
        for style in ["Light", "Dark"] {
            for title in ["Work Project 1 Agent", "Personal Project 1 Agent", "Hobby Project 1 Notes"] {
                launch(style); search(title)
                shot("\(style)-keyboard-results")
                let rows = app.buttons.matching(identifier: "palette-row")
                let first = rows.matching(NSPredicate(format: "value == %@", "Selected")).firstMatch.label
                try await key(81)
                let next = rows.matching(NSPredicate(format: "value == %@ AND label != %@", "Selected", first)).firstMatch
                XCTAssertTrue(next.waitForExistence(timeout: 3), "Down selects the next result")
                try await key(82)
                let restored = rows.matching(NSPredicate(format: "value == %@ AND label == %@", "Selected", first)).firstMatch
                XCTAssertTrue(restored.waitForExistence(timeout: 3), "Up returns to the exact first result")
                try await key(40)
                XCTAssertTrue(app.buttons["chat-more"].firstMatch.waitForExistence(timeout: 8))
                XCTAssertTrue(app.staticTexts[title].firstMatch.exists)
                shot("\(style)-keyboard-destination")
                app.terminate()
            }
        }
    }
    func testMainKeyboardLightAndDark() async throws {
        continueAfterFailure = false
        for style in ["Light", "Dark"] {
            for project in ["Work Project 1", "Personal Project 1", "Hobby Project 1"] {
                launch(style); search(project)
                try await key(40)
                XCTAssertTrue(app.buttons["chat-more"].firstMatch.waitForExistence(timeout: 8))
                assertMain(project)
                shot("\(style)-keyboard-main-\(project)")
                app.terminate()
            }
        }
    }
    func testNoMatchCreatesUnsentDraftTouchAndReturn() async throws {
        continueAfterFailure = false
        for style in ["Light", "Dark"] {
            launch(style)
            search("Hobby Project 1"); choose("Hobby Project 1")
            XCTAssertTrue(app.buttons["chat-more"].firstMatch.waitForExistence(timeout: 8))
            try await key(14, mods: [227])
            XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 5))
            let query = "Plan a violet submarine"
            search(query); shot("\(style)-new-chat-result")
            if style == "Light" { choose("New chat") }
            else { try await key(40) }
            XCTAssertTrue(app.composerField.waitForExistence(timeout: 8))
            XCTAssertEqual(app.composerField.value as? String, query)
            XCTAssertTrue(app.staticTexts["Hobby Project 1"].firstMatch.exists)
            shot("\(style)-unsent-draft")
            app.terminate()
        }
    }
    func testTouchFromAgentToAnotherWorkspaceAndBackWithinProject() async throws {
        continueAfterFailure = false
        for style in ["Light", "Dark"] {
            launch(style)
            search("Personal Project 1 Agent"); choose("Personal Project 1 Agent")
            XCTAssertTrue(app.staticTexts["Personal Project 1 Agent"].firstMatch.waitForExistence(timeout: 8))
            try await key(14, mods: [227])
            XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 5))
            search("Hobby Project 1 Notes"); choose("Hobby Project 1 Notes")
            XCTAssertTrue(app.staticTexts["Hobby Project 1 Notes"].firstMatch.waitForExistence(timeout: 8))
            shot("\(style)-agent-to-other-workspace-chat")
            try await key(14, mods: [227])
            XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 5))
            search("Hobby Project 1"); choose("Hobby Project 1")
            assertMain("Hobby Project 1")
            try await key(14, mods: [227])
            XCTAssertTrue(app.textFields["palette-field"].waitForExistence(timeout: 5))
            search("Hobby Project 1 Notes")
            try await key(40)
            XCTAssertTrue(app.staticTexts["Hobby Project 1 Notes"].firstMatch.waitForExistence(timeout: 8))
            shot("\(style)-same-workspace-chat")
            app.terminate()
        }
    }

}
