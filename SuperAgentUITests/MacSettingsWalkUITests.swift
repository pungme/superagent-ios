import XCTest

/// Package E against a real Mac build: every row changed from the phone, and the Mac asked what it has. Opt-in, on
/// an app already paired with a test Mac whose window answers scripts over HTTP:
/// `TEST_RUNNER_MAC_CONTROL=http://127.0.0.1:8798`, `TEST_RUNNER_SHOTS_DIR` keeps pictures, `TEST_RUNNER_SHOTS_TAG` names them.
@MainActor
final class MacSettingsWalkUITests: XCTestCase {
    private let app = XCUIApplication()
    private let env = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        try XCTSkipIf(env["MAC_CONTROL"] == nil, "needs a paired test Mac")
        continueAfterFailure = false
    }

    /// Runs in the Mac app's window (`cove` is its preload API); the answer as text.
    @discardableResult
    private func mac(_ js: String) -> String {
        var r = URLRequest(url: URL(string: env["MAC_CONTROL"]!)!)
        r.httpMethod = "POST"
        r.httpBody = Data(js.utf8)
        nonisolated(unsafe) var out = ""
        let done = expectation(description: "mac")
        URLSession.shared.dataTask(with: r) { d, _, _ in out = d.map { String(decoding: $0, as: UTF8.self) } ?? ""; done.fulfill() }.resume()
        wait(for: [done], timeout: 20)
        return out
    }
    private func macSays(_ js: String, _ want: String, _ why: String) {
        var got = ""
        for _ in 0..<12 { got = mac(js); if got == want { return }; usleep(500_000) }
        XCTAssertEqual(got, want, why)
    }
    private func shot(_ name: String) {
        guard let dir = env["SHOTS_DIR"] else { return }
        usleep(700_000)
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(env["SHOTS_TAG"] ?? "x")-\(name).png"))
    }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }
    @discardableResult
    private func see(_ e: XCUIElement, _ why: String = "", _ t: TimeInterval = 12) -> XCUIElement {
        XCTAssertTrue(e.waitForExistence(timeout: t), why.isEmpty ? "\(e)" : why)
        return e
    }
    /// The bar holds a hidden copy of each button too: the one a finger can reach.
    private func tab(_ name: String) {
        // A test ends the app without a goodbye, which the next launch reports as a crash.
        let notNow = app.alerts.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 4) { notNow.tap() }
        // On the iPad Today is the page beside the sidebar: there is no button for it.
        if name == "Today", wide, app.staticTexts["Today"].firstMatch.waitForExistence(timeout: 8) { return }
        let all = app.buttons.matching(NSPredicate(format: "label == %@", name))
        for _ in 0..<50 {
            if let b = all.allElementsBoundByIndex.first(where: { $0.exists && $0.isHittable && $0.frame.width > 1 }) { b.tap(); return }
            usleep(500_000)
        }
        shot("no-\(name)")
        XCTFail("no \(name) button")
    }
    private var wide: Bool { app.windows.firstMatch.frame.width > 700 }
    /// Scrolls gently until the row lies inside what shows. On the iPad Settings is a sheet in the middle of the
    /// screen: a full swipe jumps past rows, and a row under its edge still counts as one a finger can reach.
    @discardableResult
    private func reveal(_ e: XCUIElement) -> XCUIElement {
        guard wide else { return app.reveal(e) }
        let all = app.windows.firstMatch.frame
        var top: CGFloat = 40
        for bar in app.navigationBars.allElementsBoundByIndex {
            let f: CGRect = bar.frame
            if f.width < all.width * 0.75, abs(f.midX - all.midX) < 60, f.minY < all.height / 2 { top = max(top, f.minY) }
        }
        // A full page (the calendar) has its bar at the top; a sheet sits in the middle, as far from the bottom.
        let shown: ClosedRange<CGFloat> = (top + 60)...max(top + 61, all.height - top - 20)
        for i in 0..<30 {
            if e.waitForExistence(timeout: i == 0 ? 6 : 0.4), shown.contains(e.frame.minY), shown.contains(e.frame.maxY), e.isHittable { return e }
            let up = !e.exists || e.frame.maxY > shown.upperBound
            let c = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            c.withOffset(CGVector(dx: 0, dy: up ? 110 : -110)).press(forDuration: 0.05, thenDragTo: c.withOffset(CGVector(dx: 0, dy: up ? -110 : 110)), withVelocity: .default, thenHoldForDuration: 0.1)
        }
        return e
    }
    private func back() {
        let b = app.buttons.matching(NSPredicate(format: "identifier == 'BackButton' OR label == 'Back'")).firstMatch
        (b.exists ? b : app.navigationBars.buttons.firstMatch).tap()
        sleep(1)
    }
    private func openSettings() {
        app.launch()
        tab("Settings")
        see(app.navigationBars["Settings"])
    }
    private func door(_ id: String) { reveal(any(id)).tap() }
    private func flip(_ e: XCUIElement) {
        reveal(e)
        let knob = e.switches.firstMatch
        (knob.exists ? knob : e).coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
    }

    /// Pairs this simulator with the test Mac, unless it is already.
    func test0Pair() throws {
        app.launch()
        let notNow = app.alerts.buttons["Not Now"]
        if notNow.waitForExistence(timeout: 4) { notNow.tap() }
        if app.staticTexts["supercut"].firstMatch.waitForExistence(timeout: 8) { return }
        let link = mac("const p=await cove.companionPairStart(); return 'superagent://pair#'+btoa(unescape(encodeURIComponent(JSON.stringify(p.payload)))).replace(/\\+/g,'-').replace(/\\//g,'_').replace(/=+$/,'')")
        app.open(try XCTUnwrap(URL(string: link.trimmingCharacters(in: ["\""]))))
        for _ in 0..<10 {
            sleep(2)
            mac("return await cove.companionPairDecide(true)")
            if app.staticTexts["supercut"].firstMatch.exists { return }
        }
        shot("pair-failed")
        XCTFail("not paired")
    }

    func test1NotificationsReachTheMac() {
        mac("cove.setNotifyPrefs?.({done:true,needsYou:true})")
        openSettings()
        let done = reveal(any("notify-done"))
        shot("settings")
        flip(done)
        macSays("return (await cove.notifyPrefs()).done", "false", "off on the phone is off on the Mac")
        shot("notifications-off")
        flip(done)
        macSays("return (await cove.notifyPrefs()).done", "true", "and on again")
    }

    func test2PowerAndLimits() {
        openSettings()
        door("settings-power")
        let lid = see(any("lid-awake"))
        shot("power")
        if !any("battery-floor").exists { flip(lid) }
        see(any("battery-floor"), "on: the battery level is offered").tap()
        see(app.buttons["Under 10%"].firstMatch).tap()
        macSays("return await cove.batteryFloor()", "10", "the battery level reached the Mac")
        macSays("return await cove.lidAwake()", "true", "and the lid switch")
        shot("power-on")
        flip(lid)
        see(app.alerts.buttons["Turn off"], "asks before the Mac may sleep")
        shot("lid-ask")
        app.alerts.buttons["Turn off"].tap()
        XCTAssertTrue(any("battery-floor").waitForNonExistence(timeout: 8))
        macSays("return await cove.lidAwake()", "false", "off on the Mac")
        let before = mac("return (await cove.governorSettings()).holdBack")
        flip(any("hold-back"))
        macSays("return (await cove.governorSettings()).holdBack", before == "true" ? "false" : "true", "hold back")
        flip(any("hold-back"))
        macSays("return (await cove.governorSettings()).holdBack", before, "hold back, back")
    }

    func test3StatisticsConnectionsSkills() {
        openSettings()
        door("settings-statistics")
        see(app.navigationBars["Statistics"])
        sleep(5)
        shot("statistics")
        app.swipeUp()
        shot("statistics-2")
        app.swipeUp()
        shot("statistics-3")
        back()
        door("settings-connections")
        see(app.navigationBars["Connections"])
        sleep(4)
        shot("connections")
        back()
        door("settings-skills")
        see(any("skills-project"))
        sleep(2)
        shot("skills")
        any("skill-add").tap()
        let link = see(any("skill-link"))
        guard let from = env["SKILL_LINK"], !from.isEmpty else { return }
        link.tap()
        link.typeText(from)
        app.buttons["Read link"].firstMatch.tap()
        see(app.buttons.matching(NSPredicate(format: "label == 'Add'")).firstMatch, "shown before it is written", 40)
        shot("skill-add")
        app.buttons.matching(NSPredicate(format: "label == 'Add'")).firstMatch.tap()
        XCTAssertTrue(any("skill-link").waitForNonExistence(timeout: 20))
        sleep(2)
        shot("skill-added")
        // Its row, away again: to the Mac's Trash.
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", env["SKILL_NAME"] ?? "")).firstMatch
        see(row).swipeLeft()
        see(app.buttons["Remove"].firstMatch).tap()
        sleep(1)
        shot("skill-remove-ask")
        app.buttons.matching(identifier: "Remove").allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 12), "gone from the list")
    }

    func test4CalendarAddChangeRemove() {
        let title = "Walk \(Int(Date().timeIntervalSince1970))"
        let count = "return (await cove.calendarList('2000-01-01','2100-01-01')).filter(e=>e.title.startsWith('\(title)')).map(e=>e.title).join()"
        app.launch()
        tab("Today")
        sleep(2)
        shot("today")
        see(any("today-calendar")).tap()
        see(app.navigationBars["Calendar"])
        sleep(2)
        shot("calendar")
        any("calendar-add").tap()
        let t = see(any("event-title"))
        t.tap()
        t.typeText(title)
        shot("event-new")
        any("event-save").tap()
        macSays(count, "\"\(title)\"", "added on the Mac")
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'calendar-event' AND label CONTAINS %@", title)).firstMatch
        reveal(row).tap()
        let t2 = see(any("event-title"))
        t2.tap()
        t2.typeText(" moved")
        any("event-save").tap()
        macSays(count, "\"\(title) moved\"", "changed on the Mac")
        XCTAssertTrue(any("event-title").waitForNonExistence(timeout: 8))
        reveal(row).tap()
        reveal(any("event-delete")).tap()
        see(app.alerts.buttons["Delete"], "asks first")
        shot("event-delete-ask")
        app.alerts.buttons["Delete"].tap()
        macSays(count, "\"\"", "removed on the Mac")
    }

    /// A day with events, one in a colour an agent wrote as a word: drawn as on the Mac, and savable.
    func test4bADayWithEvents() {
        let d = mac("const n=new Date();return n.getFullYear()+'-'+String(n.getMonth()+1).padStart(2,'0')+'-'+String(n.getDate()).padStart(2,'0')").trimmingCharacters(in: ["\""])
        mac("""
        for (const e of [['Stand-up','09:30','09:45','#22c55e'],['Lunch with Sam','12:30','13:30','tomato'],['Dentist','15:00','15:30','blue'],['Call the printer','17:00','17:20','#f0f']])
          await cove.calendarAdd({ title: e[0], start: '\(d)T'+e[1], end: '\(d)T'+e[2], allDay: false, notes: '', color: e[3] });
        await cove.calendarAdd({ title: 'Release week', start: '\(d)', end: '\(d)', allDay: true, notes: '', color: null })
        """)
        app.launch()
        tab("Today")
        see(any("today-calendar")).tap()
        see(app.navigationBars["Calendar"])
        let dentist = app.buttons.matching(NSPredicate(format: "identifier == 'calendar-event' AND label CONTAINS 'Dentist'")).firstMatch
        see(dentist)
        shot("calendar-events")
        reveal(dentist).tap()
        let t = see(any("event-title"))
        t.tap()
        t.typeText(" (moved)")
        any("event-save").tap()
        macSays("const e=(await cove.calendarList('2000-01-01','2100-01-01')).find(e=>e.title.startsWith('Dentist')); return e.title+'|'+e.color", "\"Dentist (moved)|blue\"", "saved, its colour kept")
        XCTAssertTrue(any("event-title").waitForNonExistence(timeout: 8))
        mac("for (const e of await cove.calendarList('2000-01-01','2100-01-01')) if (['Stand-up','Lunch with Sam','Dentist (moved)','Call the printer','Release week'].includes(e.title)) await cove.calendarRemove(e.id)")
    }

    func test5RoutineAddChangeRemove() {
        let words = "Walk \(Int(Date().timeIntervalSince1970))"
        let q = "return (await cove.routinesList()).filter(r=>r.prompt.startsWith('\(words)')).map(r=>r.prompt+'|'+r.intervalMs/3600000).join()"
        openSettings()
        door("settings-routines")
        see(any("routine-add"))
        sleep(2)
        shot("routines")
        any("routine-add").tap()
        see(any("routine-project")).tap()
        see(app.buttons["supercut"].firstMatch).tap()
        let p = see(any("routine-prompt"))
        p.tap()
        p.typeText(words)
        shot("routine-new")
        any("routine-save").tap()
        macSays(q, "\"\(words)|24\"", "added on the Mac")
        let row = app.buttons[words].firstMatch
        reveal(row).tap()
        see(any("routine-edit")).tap()
        see(any("routine-every")).tap()
        see(app.buttons["6 hours"].firstMatch).tap()
        any("routine-save").tap()
        macSays(q, "\"\(words)|6\"", "changed on the Mac")
        reveal(any("routine-delete")).tap()
        see(app.alerts.buttons["Delete"], "asks first")
        shot("routine-delete-ask")
        app.alerts.buttons["Delete"].tap()
        macSays(q, "\"\"", "removed on the Mac")
    }

    func test6PastRunsAndAccounts() {
        openSettings()
        door("settings-routines")
        sleep(2)
        let old = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Read-only check'")).firstMatch
        reveal(old).tap()
        reveal(any("routine-run"))
        XCTAssertTrue(any("routine-run").exists, "its past runs are there")
        shot("routine")
        any("routine-run").tap()
        see(app.navigationBars["Run"])
        shot("routine-run")
        app.launch()
        openSettings()
        door("settings-account-order")
        see(app.navigationBars["Account order"])
        sleep(1)
        shot("accounts")
        app.buttons["Manual order"].firstMatch.tap()
        macSays("return (await cove.accountsList()).order", "\"manual\"", "manual on the Mac")
        app.buttons["Smart"].firstMatch.tap()
        macSays("return (await cove.accountsList()).order", "\"smart\"", "smart again")
    }

    /// Last: the Mac's stand-in writes down that it would have installed.
    func test7UpdateAsksFirst() {
        openSettings()
        let go = reveal(any("update-install"))
        XCTAssertTrue(go.exists, "a waiting update is offered")
        // Greyed until the link is up.
        XCTAssertTrue(go.wait(for: \.isEnabled, toEqual: true, timeout: 20), "can be pressed")
        go.tap()
        let alert = app.alerts.firstMatch
        see(alert)
        XCTAssertTrue(alert.staticTexts.allElementsBoundByIndex.contains { $0.label.contains("quits and opens again") }, "says what restarts")
        shot("update-ask")
        alert.buttons["Cancel"].tap()
        sleep(1)
        XCTAssertTrue(go.exists)
        go.tap()
        see(app.alerts.buttons["Restart and update"]).tap()
        see(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Restarting into'")).firstMatch)
        shot("update-restarting")
    }

    /// A stand-in Mac from before this package: nothing of it shows, and what was there still is.
    func test8AnOlderMacShowsNoneOfIt() {
        app.launchArguments = ["-sidebarHarness"]
        openSettings()
        let skills = reveal(any("settings-skills"))
        XCTAssertTrue(skills.exists)
        shot("older-settings")
        for id in ["notify-done", "settings-power", "settings-statistics", "settings-routines", "settings-connections", "update-install", "settings-account-order"] {
            XCTAssertFalse(any(id).exists, id)
        }
        app.launch()
        tab("Today")
        sleep(2)
        XCTAssertFalse(any("today-calendar").exists)
        shot("older-today")
    }
}
