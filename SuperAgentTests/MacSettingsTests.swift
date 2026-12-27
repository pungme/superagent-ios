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
        for late in ["2026-12-29T22:51", "2026-12-29T23:20"] {
            let t = try #require(MacDay.date(late))
            #expect(EventDraft(on: t, now: t).start > t, "never in the past")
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
