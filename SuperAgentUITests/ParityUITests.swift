import XCTest

/// Desktop parity, on the phone: the agent card's mic and photos, Today's mic, and a chat's hold
/// menu filing it under another workspace and starring it.
final class ParityUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func has(_ app: XCUIApplication, _ text: String) -> Bool {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.exists
    }

    private func wait(_ app: XCUIApplication, _ text: String, present: Bool = true, seconds: Int = 8) -> Bool {
        for _ in 0..<(seconds * 4) {
            if has(app, text) == present { return true }
            usleep(250_000)
        }
        return false
    }

    func testAgentCardHasMicAndPhotos() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES", "-inspectAgent", "first"]
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
        row.tapConductorRow()
        let summary = app.descendants(matching: .any)["conductor-summary"].firstMatch
        if summary.waitForExistence(timeout: 8) { summary.tap() }
        let field = app.textFields["Write to this agent"].firstMatch
        let fieldView = field.exists ? field : app.textViews["Write to this agent"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["field-mic"].firstMatch.waitForExistence(timeout: 20), "the card's composer has a mic")
        XCTAssertTrue(app.descendants(matching: .any)["card-attach"].firstMatch.exists, "and a photo button")
        _ = fieldView
        shot(app, "agent-card")
    }

    func testTodayAskHasMic() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-tab", "activity"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["today-ask"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.descendants(matching: .any)["field-mic"].firstMatch.exists, "Today's Ask has a mic")
        shot(app, "today")
    }

    /// The hold menu: the runner waits for the list to settle after a press, which takes minutes on a
    /// list with a live row, so this one picks a workspace with none.
    func testHoldMenuMovesAndStars() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withSpaces", "-tab", "projects", "-sidebar.mode", "projects"]
        app.launch()
        let switcher = app.buttons["space-switcher"]
        XCTAssertTrue(switcher.waitForExistence(timeout: 15))
        switcher.tap()
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'space-avatar-')", "WePush")).firstMatch.tap()
        XCTAssertTrue(wait(app, "Book the venue"))
        XCTAssertTrue(wait(app, "Reply to the landlord"))

        // Star a chat: it joins Favorites.
        let landlord = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Reply to the landlord'")).firstMatch
        landlord.press(forDuration: 1.0)
        let star = app.buttons["Add to Favorites"]
        XCTAssertTrue(star.waitForExistence(timeout: 30), "the hold menu offers the star")
        shot(app, "hold-menu")
        star.tap()
        XCTAssertTrue(app.staticTexts["FAVORITES"].waitForExistence(timeout: 5) || has(app, "Favorites"))

        // File it under Hobby: it leaves WePush and shows up there.
        let book = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Book the venue'")).firstMatch
        book.press(forDuration: 1.0)
        let move = app.buttons["Move to Workspace"]
        XCTAssertTrue(move.waitForExistence(timeout: 30), "the hold menu offers Move to Workspace")
        move.tap()
        let hobby = app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'space-avatar-')", "Hobby")).firstMatch
        XCTAssertTrue(hobby.waitForExistence(timeout: 10))
        hobby.tap()
        XCTAssertTrue(wait(app, "Book the venue", present: false), "it left WePush")
        switcher.tap()
        app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'space-avatar-')", "Hobby")).firstMatch.tap()
        XCTAssertTrue(wait(app, "Book the venue"), "it is in Hobby now")
        shot(app, "moved-to-hobby")
    }
}

/// Desktop parity, round two: the Conductor's Auto-allow switch and a project's icon from the phone.
final class ParityTwoUITests: XCTestCase {
    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testAutoAllowSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "projects",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
        row.tapConductorRow()
        // The Conductor opens on its chat; Routing and Auto-allow are on its agents page.
        let all = app.descendants(matching: .any).matching(identifier: "mini-agents-all").firstMatch
        // An iPad opens the Conductor split: its chat and, beside it, its agents page. A phone shows the chat first.
        // An unfolded iPhone Duo is a phone with the split too: no strip to open the agents from.
        if UIDevice.current.userInterfaceIdiom != .pad, !app.buttons["conductor-settings-menu"].firstMatch.waitForExistence(timeout: 5) {
            if all.waitForExistence(timeout: 10) { all.tap() } else { app.descendants(matching: .any)["conductor-summary"].firstMatch.tap() }
        }
        // 2026-12-22: Routing and Auto-allow live in the agents panel's ⋯, not as rows over the list.
        let menu = app.buttons["conductor-settings-menu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 15), "the agents panel has the ⋯ for Routing and Auto-allow")
        XCTAssertFalse(app.descendants(matching: .any)["conductor-auto-allow-on"].exists, "Auto-allow starts off")
        menu.tap()
        // A menu item's label carries its subtitle too ("Auto-allow, Agents ask before…").
        func item(_ title: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
        }
        let sw = item("Auto-allow")
        XCTAssertTrue(sw.waitForExistence(timeout: 8), "the ⋯ offers Auto-allow")
        XCTAssertTrue(item("Auto").exists && item("Confirm").exists, "and the routing modes")
        XCTAssertFalse(item("Keep on after restart").exists, "Keep on shows only while it is on")
        sw.tap()
        XCTAssertTrue(app.descendants(matching: .any)["conductor-auto-allow-on"].firstMatch.waitForExistence(timeout: 8),
                      "turned on, the panel says so beside its ⋯")
        menu.tap()
        XCTAssertTrue(item("Keep on after restart").waitForExistence(timeout: 8), "turned on, it offers Keep on after restart")
        shot(app, "auto-allow-on")
    }

    /// The card's ⋯ actions: Mark as → Later… with a note, and Keep going until done; the card says both.
    func testAgentMarkLaterAndKeepGoing() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorNineDone", "-tab", "projects",
                               "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
        row.tapConductorRow()
        let all = app.descendants(matching: .any).matching(identifier: "mini-agents-all").firstMatch
        // An iPad opens the Conductor split: its chat and, beside it, its agents page. A phone shows the chat first.
        if UIDevice.current.userInterfaceIdiom != .pad {
            if all.waitForExistence(timeout: 10) { all.tap() } else { app.descendants(matching: .any)["conductor-summary"].firstMatch.tap() }
        }
        // Nine finished agents sit folded under Stopped.
        let stopped = app.buttons["conductor-stopped-toggle"].firstMatch
        if stopped.waitForExistence(timeout: 10) { stopped.tap() }
        // The chat page's strip under this one has the same title: press the card on screen.
        func visibleCard() -> XCUIElement? {
            let all = app.staticTexts.matching(NSPredicate(format: "label == 'Release notes'")).allElementsBoundByIndex
            return all.first { $0.isHittable }
        }
        var found: XCUIElement?
        for _ in 0..<40 { if let c = visibleCard() { found = c; break }; usleep(250_000) }
        guard let card = found else { XCTFail("the Release notes card is on screen"); return }
        card.press(forDuration: 1.0)
        let markAs = app.buttons["Mark as"].firstMatch
        XCTAssertTrue(markAs.waitForExistence(timeout: 60), "the hold menu offers Mark as")
        shot(app, "agent-menu")
        markAs.tap()
        let later = app.buttons["Later…"].firstMatch
        XCTAssertTrue(later.waitForExistence(timeout: 10))
        later.tap()
        let note = app.textFields["A note (optional)"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap(); note.typeText("after the release")
        // Every letter stays in the note: the chat's message box behind it gets none (iPad, 2026-12-16).
        XCTAssertEqual(note.value as? String, "after the release")
        shot(app, "note-typing")
        app.alerts.buttons["Mark"].firstMatch.tap()
        let box = app.composerField
        if box.exists { XCTAssertFalse(((box.value as? String) ?? "").contains("release"), "nothing leaked into the message box") }
        let said = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Later: after the release'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 15), "the card shows the note")
        card.press(forDuration: 1.0)
        let keep = app.buttons["Keep going until done"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 60))
        keep.tap()
        let chip = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'keeps going'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 15), "the card says it keeps going")
        shot(app, "agent-later-keep")
        // Typing a message to the Conductor afterwards: exactly what was typed, nothing else.
        if box.exists {
            box.tap(); box.typeText("Ship it after the review")
            XCTAssertEqual(box.value as? String, "Ship it after the review")
            shot(app, "typing-message")
        }
    }

    func testChangeProjectIcon() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-tab", "projects", "-sidebar.mode", "projects", "-iconSheet", "w-site"]
        app.launch()
        let letters = app.buttons["Letters"].firstMatch
        XCTAssertTrue(letters.waitForExistence(timeout: 15), "the icon sheet opens")
        letters.tap()
        let field = app.textFields["icon-letters"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.clearAndType("SA")
        app.buttons["green"].firstMatch.tap()
        shot(app, "icon-sheet")
        app.buttons["icon-save"].firstMatch.tap()
        XCTAssertTrue(app.buttons["icon-save"].firstMatch.waitForNonExistence(timeout: 8), "Save closes the sheet")
        shot(app, "icon-saved")
    }
}

private extension XCUIElement {
    func clearAndType(_ text: String) {
        if let v = value as? String, !v.isEmpty {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: v.count))
        }
        typeText(text)
    }
}

/// ⌘K / Search knows the Conductors: Needs you and Conductors before you type, Ask while you type.
final class PaletteConductorUITests: XCTestCase {
    func testSearchShowsNeedsYouConductorsAndAsk() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-tab", "search"]
        // An iPad has no Search tab: ⌘K's card over the window is the same palette.
        if UIDevice.current.userInterfaceIdiom == .pad { app.launchArguments.append("-palette") }
        app.launch()
        let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Needs you'")).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 15), "Needs you comes first")
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "search-empty"; a.lifetime = .keepAlways; add(a)
        let conductors = app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Conductors'")).firstMatch
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        // The iPad's card is small and sits high: scroll inside it, not the window's middle.
        func scroll(up: Bool) {
            if pad {
                let top = app.textFields["palette-field"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let a = top.withOffset(CGVector(dx: 0, dy: up ? 380 : 80)), b = top.withOffset(CGVector(dx: 0, dy: up ? 80 : 380))
                a.press(forDuration: 0.05, thenDragTo: b)
            } else if up { app.swipeUp() } else { app.swipeDown() }
        }
        for _ in 0..<6 where !(conductors.exists && conductors.isHittable) { scroll(up: true) }
        XCTAssertTrue(conductors.exists, "the Conductors section, below Recent")
        let c = XCTAttachment(screenshot: app.screenshot()); c.name = "search-conductors"; c.lifetime = .keepAlways; add(c)
        let field = pad ? app.textFields["palette-field"].firstMatch : app.searchFields.firstMatch
        if pad { field.typeText("how is it going") } else { scroll(up: false); scroll(up: false); field.tap(); field.typeText("how is it going") }
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ask the landing-page Conductor'")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 10), "an Ask row")
        let b = XCTAttachment(screenshot: app.screenshot()); b.name = "search-ask"; b.lifetime = .keepAlways; add(b)
    }
}

/// "Sometimes the ios app lose scrolling inertia specially in conductor" (2026-12-16): a fling in the agents
/// list keeps gliding while the list reloads (every 0.3 s here, so a reload surely lands mid-glide).
final class ConductorInertiaUITests: XCTestCase {
    func testFlingKeepsGlidingThroughReloads() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-withConductor", "-conductorMac", "-conductorMany", "-conductorPollFast", "-conductorChurn",
                               "-tab", "projects", "-sidebar.mode", "projects", "-sidebar.conductorOpen", "YES"]
        app.launch()
        let row = app.descendants(matching: .any).matching(identifier: "conductor-row").firstMatch
        XCTAssertTrue(app.reveal(row).waitForExistence(timeout: 10))
        row.tapConductorRow()
        let all = app.descendants(matching: .any).matching(identifier: "mini-agents-all").firstMatch
        // An iPad opens the Conductor split: its chat and, beside it, its agents page. A phone shows the chat first.
        if UIDevice.current.userInterfaceIdiom != .pad {
            if all.waitForExistence(timeout: 10) { all.tap() } else { app.descendants(matching: .any)["conductor-summary"].firstMatch.tap() }
        }
        let routing = app.staticTexts["Routing"].firstMatch
        XCTAssertTrue(routing.waitForExistence(timeout: 10))
        let list = app.collectionViews.firstMatch
        for _ in 0..<4 {
            // A short fast flick from the lower middle: the finger lifts early and the list glides on.
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            start.press(forDuration: 0.01, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            usleep(2_500_000)
            list.swipeDown(velocity: .fast); usleep(2_500_000)
        }
        // The app measures its own glides (ms): a reload that killed the momentum cut them short.
        let label = app.descendants(matching: .any)["inertia-debug"].firstMatch.label
        let glides = label.replacingOccurrences(of: "glides: ", with: "").split(separator: ",").compactMap { Int($0) }
        print("GLIDES", glides)
        XCTAssertGreaterThanOrEqual(glides.count, 6, "the flicks glided: \(label)")
        let long = glides.filter { $0 >= 500 }.count
        XCTAssertGreaterThanOrEqual(long, glides.count - 1, "each glide runs its course, not cut at a reload: \(glides)")
    }
}

/// A brief the Conductor routed to an agent is its own quiet bubble, the person's own message stays dark.
final class FromConductorUITests: XCTestCase {
    func testConductorBriefIsItsOwnBubble() {
        let app = XCUIApplication()
        app.launchArguments = ["-sidebarHarness", "-openChat", "c1", "-tab", "projects", "-conductorBrief", "-noKeyboard"]
        app.launch()
        let bubble = app.descendants(matching: .any).matching(identifier: "from-conductor-bubble").firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 15), "the Conductor's brief has its own bubble")
        XCTAssertTrue(bubble.label.hasPrefix("From the Conductor"), bubble.label)
        XCTAssertTrue(app.staticTexts["Keep the logo on one line too."].exists, "the person's own message is still there")
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "from-conductor-bubble").count, 1,
                       "only the Conductor's message is marked")
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = "from-conductor"; a.lifetime = .keepAlways; add(a)
    }
}
