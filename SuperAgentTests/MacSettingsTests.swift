import Foundation
import Testing
@testable import SuperAgent

/// Package E, this Mac and your day: what the phone makes of the Mac's answers and what it sends back.
@MainActor
struct MacSettingsTests {
    private func read<T: Decodable>(_ json: String, _ type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }
    private func event(_ start: String, _ end: String?, allDay: Bool = false) throws -> WireCalendarEvent {
        let e = end.map { "\"\($0)\"" } ?? "null"
        return try read("""
        {"id":"e1","title":"Call","start":"\(start)","end":\(e),"allDay":\(allDay),"notes":"","color":"#22c55e","startMinutes":0,"endMinutes":0,"updatedAt":5}
        """)
    }

    @Test func limitsReadNoneAutoAndANumber() throws {
        let l: WireLimits = try read(#"{"holdBack":true,"maxAgents":"none","slots":"auto","maxAgentChoices":[2,4],"slotChoices":[1,2],"autoSlots":3}"#)
        #expect(l.maxAgents == .none)
        #expect(l.slots == .auto)
        #expect(try read("6", WireLimit.self) == .count(6))
        #expect(WireLimit.count(6).json == .number(6))
        #expect(WireLimit.none.json == .string("none"))
    }

    @Test func theUpdateWarningCountsTheAgentsItStops() {
        #expect(WireUpdate(current: "1", ready: "2.2.0", working: 0).warning(mac: "Studio", device: "this iPhone").contains("No agent is working"))
        let two = WireUpdate(current: "1", ready: "2.2.0", working: 2).warning(mac: "Studio", device: "this iPhone")
        #expect(two.contains("2 agents are working") && two.contains("2.2.0") && two.contains("Studio"))
    }

    @Test func theUpdateWarningNamesARunningRoutineAndIncognitoChats() {
        let w = WireUpdate(current: "1", ready: "2.2.0", working: 0, routines: 1, incognito: 2).warning(mac: "Studio", device: "this iPhone")
        #expect(w.contains("1 routine is running") && w.contains("2 incognito chats are deleted"))
        let quiet = WireUpdate(current: "1", ready: "2.2.0", working: 0, routines: 0, incognito: 0).warning(mac: "Studio", device: "this iPhone")
        #expect(!quiet.contains("routine") && !quiet.contains("incognito"))
    }

    @Test func whereTheUpdateStandsIsReadAndAMacFromBeforeSaysNothingOfIt() throws {
        let old: WireUpdate = try read(#"{"current":"2.1.38","ready":null,"working":0}"#)
        #expect(old.state == nil && !old.busy)
        let down: WireUpdate = try read(#"{"current":"2.1.38","ready":null,"state":"downloading","next":"2.1.39","percent":42,"working":0}"#)
        #expect(down.busy && down.next == "2.1.39" && down.percent == 42)
        let failed: WireUpdate = try read(#"{"current":"2.1.38","ready":null,"state":"failed","problem":"No.","working":0}"#)
        #expect(!failed.busy && failed.problem == "No.")
    }

    @Test func checkingForAnUpdateWalksToTheWaitingOne() async throws {
        let c = Connection.sidebarHarness()
        c.info?.packages = WireMachine.Packages()
        c.info?.packages?.macSettings = 2
        c.macSettingsState.update = Connection.harnessUpdate("upToDate")
        try await c.checkForUpdate()
        #expect(c.macSettingsState.update?.state == "checking")
        await c.loadUpdate()
        #expect(c.macSettingsState.update?.state == "downloading")
        await c.loadUpdate()
        #expect(c.macSettingsState.update?.ready != nil)
    }

    @Test func aMacBackOnTheOldVersionSaysTheUpdateDidNotInstall() async {
        let c = Connection.sidebarHarness()
        c.info?.packages = WireMachine.Packages()
        c.info?.packages?.macSettings = 2
        let s = c.macSettingsState
        s.update = Connection.harnessUpdate("ready")
        let old = s.update!.current
        // Just asked: the Mac still answers with what it has while it saves.
        s.restarting = ("2.1.38-beta.10", old, .now, false)
        await c.loadUpdate()
        #expect(s.restarting != nil && s.notInstalled == nil)
        // A link that drops while the Mac is still closing is no answer yet.
        s.restarting = ("2.1.38-beta.10", old, .now - 30, true)
        await c.loadUpdate()
        #expect(s.restarting != nil && s.notInstalled == nil)
        // It went away and came back as it was.
        s.restarting = ("2.1.38-beta.10", old, .now - 60, true)
        await c.loadUpdate()
        #expect(s.restarting == nil && s.notInstalled == old)
        // Never seen to go: the time a restart takes is up.
        s.notInstalled = nil
        s.restarting = ("2.1.38-beta.10", old, .now - 200, false)
        await c.loadUpdate()
        #expect(s.restarting == nil && s.notInstalled == old)
        // Another version than before is an update, even a newer one than asked for.
        s.restarting = ("2.1.38-beta.10", "2.1.37", .now, true)
        await c.loadUpdate()
        #expect(s.restarting == nil)
    }

    @Test func colourOfAnEventReadsAsCSSDoes() {
        #expect(EventColour.rgb("#22c55e") == 0x22c55e && EventColour.rgb("#f00") == 0xff0000 && EventColour.rgb("#ff000080") == 0xff0000)
        #expect(EventColour.rgb("red") == 0xff0000 && EventColour.rgb(" Tomato ") == 0xff6347 && EventColour.rgb("yellowgreen") == 0x9acd32)
        #expect(EventColour.rgb("rgb(0, 128, 255)") == 0x0080ff)
        #expect(EventColour.rgb("nonsense") == nil && EventColour.rgb("#12") == nil && EventColour.rgb(nil) == nil)
    }

    @Test func longWordsAreCutAsTheMacCountsWithoutBreakingAnEmoji() throws {
        #expect(("a" + String(repeating: "🎉", count: 150)).cut(200) == "a" + String(repeating: "🎉", count: 99))
        #expect("short".cut(200) == "short")
        var d = EventDraft(try event("2026-12-29T09:00", nil))
        d.title = String(repeating: "👨‍👩‍👧", count: 101)
        guard case let .string(t)? = d.params["title"] else { Issue.record("no title"); return }
        #expect(t.utf16.count <= 200 && t.allSatisfy { $0 == "👨‍👩‍👧" })
    }

    @Test func aMonthIsSixWholeWeeksHoldingEveryDay() throws {
        let month = try #require(MacDay.date("2027-02-01"))
        let grid = MacDay.grid(month).map(MacDay.day)
        #expect(grid.count == 42)
        #expect(Set(grid).count == 42)
        #expect(grid.contains("2027-02-01") && grid.contains("2027-02-28"))
        #expect(MacDay.calendar.component(.weekday, from: try #require(MacDay.date(grid[0]))) == MacDay.calendar.firstWeekday)
    }

    @Test func anEventOverMidnightIsOnBothDays() throws {
        let e = try event("2026-12-29T22:00", "2026-12-30T01:30")
        #expect(!e.isOn("2026-12-28") && e.isOn("2026-12-29") && e.isOn("2026-12-30") && !e.isOn("2026-12-31"))
        #expect(e.hours(on: "2026-12-29") == "from 22:00")
        #expect(e.hours(on: "2026-12-30") == "until 01:30")
        #expect(try event("2026-12-29T09:00", "2026-12-29T09:30").hours(on: "2026-12-29") == "09:00 – 09:30")
        #expect(try event("2026-12-29", "2026-12-31", allDay: true).isOn("2026-12-31"))
    }

    @Test func anEventComesBackAsItWasRead() throws {
        let p = EventDraft(try event("2026-12-29T09:00", "2026-12-29T10:15")).params
        #expect(p["id"] == .string("e1") && p["key"] == nil)
        #expect(p["start"] == .string("2026-12-29T09:00") && p["end"] == .string("2026-12-29T10:15"))
        #expect(p["base"] == .number(5) && p["color"] == .string("#22c55e"))
        let all = EventDraft(try event("2026-12-29", "2026-12-30", allDay: true)).params
        #expect(all["start"] == .string("2026-12-29") && all["end"] == .string("2026-12-30"))
    }

    @Test func aNewEventStartsAtTheNextHourAndKeepsItsLengthWhenMoved() throws {
        let now = try #require(MacDay.date("2026-12-29T14:20"))
        var d = EventDraft(on: now, now: now)
        #expect(!d.canSave)
        d.title = "  Dentist "
        #expect(d.canSave)
        #expect(d.params["start"] == .string("2026-12-29T15:00") && d.params["end"] == .string("2026-12-29T16:00"))
        #expect(d.params["title"] == .string("Dentist") && d.params["key"] == .string(d.id) && d.params["id"] == nil)
        // Late in the evening it stays on the day it was asked for, and never starts in the past.
        for (late, from, to) in [("22:51", "23:00", "23:59"), ("23:20", "23:25", "23:59"), ("23:57", "23:57", "23:59")] {
            let t = try #require(MacDay.date("2026-12-29T\(late)"))
            let p = EventDraft(on: t, now: t).params
            #expect(p["start"] == .string("2026-12-29T\(from)") && p["end"] == .string("2026-12-29T\(to)"))
        }
        d.move(start: try #require(MacDay.date("2027-01-02T08:30")))
        #expect(d.params["end"] == .string("2027-01-02T09:30"))
        d.end = try #require(MacDay.date("2027-01-02T08:00"))
        #expect(d.endsBeforeItStarts && !d.canSave)
        d.allDay = true
        #expect(!d.endsBeforeItStarts)
        #expect(EventDraft(on: try #require(MacDay.date("2027-01-05")), now: now).params["start"] == .string("2027-01-05T09:00"))
    }

    @Test func aRoutinesOwnIntervalStaysAChoice() {
        #expect(RoutineEvery.label(1440) == "day" && RoutineEvery.label(180) == "3 hours" && RoutineEvery.label(4320) == "3 days" && RoutineEvery.label(90) == "90 min")
        #expect(RoutineEvery.choices(with: 1440).count == RoutineEvery.choices.count)
        #expect(RoutineEvery.choices(with: 180).map(\.minutes) == [60, 120, 180, 240, 360, 720, 1440, 10080])
    }

    @Test func figuresReadAsOnTheMac() {
        #expect(StatWords.tokens(842) == "842" && StatWords.tokens(12_300) == "12k" && StatWords.tokens(3_400_000) == "3.4M" && StatWords.tokens(2e9) == "2B")
        #expect(StatWords.span(12 * 60_000) == "12 min" && StatWords.span(185 * 60_000) == "3 h 5 min" && StatWords.span(52 * 3_600_000) == "2 d 4 h")
        #expect(StatWords.trend(12, 10) == "▲ 20%" && StatWords.trend(5, 10) == "▼ 50%" && StatWords.trend(5, 0) == nil)
    }

    @Test func theAccountOrderListsEachAgentsAccounts() throws {
        let o: WireAccountsOrder = try read(#"""
        {"order":"manual","custom":true,"line":[{"id":"b","provider":"claude","name":"Work","needsAuth":false},{"id":"c","provider":"codex","name":"Codex","needsAuth":true},{"id":"a","provider":"claude","name":"Home","needsAuth":false}],"accounts":{"claude":["b","a","gone"],"codex":["c"]}}
        """#)
        #expect(o.places("claude").map(\.name) == ["Work", "Home"])
        #expect(o.places("gemini").isEmpty)
    }

    @Test func aMacFromBeforeOffersNoneOfIt() throws {
        let old: WireMachine = try read(#"{"name":"m","appVersion":"2.1.37","protocol":1,"packages":{"lists":2}}"#)
        let new: WireMachine = try read(#"{"name":"m","appVersion":"2.1.38","protocol":1,"packages":{"macSettings":1}}"#)
        #expect(old.packages?.macSettings == nil && new.packages?.macSettings == 1)
    }
}
