import XCTest
@testable import SuperAgent

/// The widgets say what the card says, in its words and with its numbers.
@MainActor
final class SummaryOverviewTests: XCTestCase {
    private let now = Calendar.current.date(bySettingHour: 14, minute: 32, second: 0, of: Date())!

    private func machine(_ id: String = "mac", _ connection: CompanionSummary.ConnectionState = .connected, items: [CompanionSummary.Item] = []) -> CompanionSummary.Machine {
        .init(id: id, observedAt: now, connection: connection, projects: [.init(id: "p1", name: "Atelier", symbol: nil), .init(id: "p2", name: "Atlas", symbol: nil)], items: items)
    }
    private func item(_ id: String, _ project: String, _ state: CompanionSummary.WorkState) -> CompanionSummary.Item {
        .init(id: id, projectId: project, requestId: state == .needsYou ? "r-\(id)" : nil, state: state, updatedAt: now, title: "Private words")
    }
    private func facts(_ working: Int = 10, _ needs: Int = 5, at: Date? = nil) -> WorkFacts {
        let ms = (at ?? now).timeIntervalSince1970 * 1000
        var f = WorkFacts(needsYou: needs, working: working, ready: 2, at: ms, until: ms + 120_000, chat: "c", request: "r")
        f.more = .init(projects: 2, questions: needs, permissions: 0, asked: needs > 0 ? ms - 60_000 : nil)
        f.mac = .init(battery: .init(percent: 64, pluggedIn: false), cpu: 24)
        f.by = .init(list: [.init(id: "p1", n: working - 1, q: needs), .init(id: "p2", n: 1, q: 0)], more: 0)
        return f
    }
    private func overview(_ machines: [CompanionSummary.Machine], _ f: [String: WorkFacts], after: TimeInterval = 10, key: String? = nil, projects: Bool = true) -> SummaryOverview {
        .init(.init(snapshot: .init(generatedAt: now, machines: machines), date: now.addingTimeInterval(after), projectKey: key), facts: f, projects: projects)
    }

    func testTheCardsNumbersAndWords() throws {
        let f = facts(), o = overview([machine()], ["mac": f])
        let card = WorkGlance(f, machineId: "mac", stale: false, now: now.addingTimeInterval(10))
        XCTAssertEqual(o.state, .live)
        XCTAssertEqual(o.glance, card)
        XCTAssertEqual(o.working.first, card.running)
        XCTAssertEqual(o.asks.first, card.headline)
        XCTAssertEqual(o.pill.first, "5 questions")
        XCTAssertEqual(o.glance?.projects.reduce(0) { $0 + $1.n }, 10)
        XCTAssertEqual(o.glance?.projects.reduce(0) { $0 + $1.q }, 5)
        XCTAssertEqual(o.macs, [.init(id: "mac", online: true, battery: .init(percent: 64, pluggedIn: false), cpu: 24)])
        for word in ["5 questions for you", "10 agents working", "Mac online", "Mac battery 64 percent", "Mac CPU 24 percent", "as of"] { XCTAssertTrue(o.spoken.contains(word), word) }
        XCTAssertFalse(o.spoken.contains("check"))
    }
    func testTwoMinutesLaterNothingIsCalledCurrent() {
        XCTAssertEqual(overview([machine()], ["mac": facts()], after: 119).state, .live)
        for o in [overview([machine()], ["mac": facts()], after: 120), overview([machine()], ["mac": facts()], after: -5)] {
            XCTAssertEqual(o.state, .old)
            XCTAssertEqual(o.working, ["10 agents were working", "10 were working"])
            XCTAssertEqual(o.asks.first, "5 questions were waiting for you")
            XCTAssertFalse(o.macs[0].online)
            XCTAssertTrue(o.spoken.contains("this was at"))
            for word in ["online", "as of", "Nothing needs you"] { XCTAssertFalse(o.spoken.contains(word), word) }
        }
    }
    func testOfflineInTheCardsWords() {
        let o = overview([machine("mac", .offline)], ["mac": facts()])
        XCTAssertEqual(o.state, .offline)
        XCTAssertEqual(o.plain.title, "Mac offline")
        XCTAssertEqual(o.plain.note, "Last seen \(now.formatted(date: .omitted, time: .shortened))")
        XCTAssertEqual(o.left, "5 questions were waiting for you")
        XCTAssertFalse(o.spoken.contains("battery"))
    }
    func testWithoutNewsThereIsNoNumber() {
        XCTAssertEqual(overview([], [:]).state, .unpaired)
        XCTAssertEqual(overview([machine()], ["mac": facts()], key: SummaryPresentation.key("mac", "gone")).state, .projectGone)
        let o = overview([machine()], [:], after: 20_000)
        XCTAssertEqual(o.state, .old)
        XCTAssertNil(o.glance)
        XCTAssertTrue(o.plain.title.hasPrefix("Last seen"))
        XCTAssertNil(o.macs[0].battery)
    }
    func testHiddenProjectsAreNotThereAtAll() {
        let o = overview([machine()], ["mac": facts()], projects: false)
        XCTAssertTrue(o.glance!.projects.isEmpty)
        XCTAssertEqual(o.line, o.glance?.note)
        XCTAssertFalse(o.spoken.contains("Atelier"))
    }
    func testIdleIsDoneOnlyWhenTheMacSaysSo() {
        var f = facts(0, 0)
        (f.by, f.more) = (nil, nil)
        f.rest = .init(waits: 0, finished: f.at - 60_000)
        XCTAssertEqual(overview([machine()], ["mac": f]).plain.title, "All done")
        XCTAssertEqual(overview([machine()], ["mac": f], after: 900).plain.title, "All done", "it finished then, whatever came after")
        f.rest = .init(waits: 0)
        XCTAssertEqual(overview([machine()], ["mac": f]).plain.title, "Nothing running")
        XCTAssertEqual(overview([machine()], ["mac": f], after: 900).plain.title, "Nothing was running")
    }
    func testSeveralMacsAddUpAndAMissingOneIsSaid() {
        var b = facts(6, 0); b.by = .init(list: [.init(id: "x", n: 6, q: 0)], more: 0)
        let both = overview([machine("a"), machine("b")], ["a": facts(), "b": b])
        XCTAssertEqual(both.working.first, "16 agents working")
        XCTAssertEqual(both.glance?.projects.map(\.id), ["p1", "x", "p2"])
        XCTAssertEqual(both.macWords, "2 Macs online")
        XCTAssertEqual(both.pill.first, "5 questions")
        XCTAssertFalse(both.spoken.contains("battery"), "whose?")
        let one = overview([machine("a"), machine("b", .offline)], ["a": facts(), "b": b])
        XCTAssertEqual(one.state, .live)
        XCTAssertEqual(one.working.first, "10 agents working", "what the missing Mac said is not now")
        XCTAssertEqual(one.macWords, "1 of 2 Macs online")
    }
    func testChatsOutsideProjectsOnTwoMacsAreOnePlace() {
        var a = facts(3, 1), b = facts(4, 2)
        a.by = .init(list: [.init(id: "", n: 2, q: 1), .init(id: "p1", n: 1, q: 0)], more: 0)
        b.by = .init(list: [.init(id: "", n: 4, q: 2)], more: 0)
        let o = overview([machine("a"), machine("b")], ["a": a, "b": b])
        XCTAssertEqual(o.glance?.projects, [.init(id: "", n: 6, q: 3), .init(id: "p1", n: 1, q: 0)])
    }
    func testImpossibleCountsAreReadAsTheCardReadsThem() {
        var f = facts(); f.by = .init(list: [.init(id: "p1", n: -3, q: 1), .init(id: "p2", n: 2, q: 0), .init(id: "p2", n: 7, q: 0), .init(id: "p3", n: .max, q: 0)], more: .max)
        let card = WorkGlance(f, machineId: "mac", stale: false, now: now.addingTimeInterval(10))
        let o = overview([machine()], ["mac": f])
        XCTAssertEqual(o.glance?.projects, card.projects)
        XCTAssertEqual(o.glance?.others, card.others)
        XCTAssertFalse(o.glance!.projects.contains { $0.n < 0 })
        var huge = f; huge.working = .max
        (huge.needsYou, huge.ready, huge.rest) = (.max, .max, .init(waits: .max))
        huge.more = .init(projects: .max, questions: .max, permissions: .max, signIns: .max)
        let two = overview([machine("a"), machine("b")], ["a": huge, "b": huge])
        XCTAssertEqual([two.facts?.needsYou, two.facts?.working, two.facts?.ready, two.facts?.rest?.waits], [9_999, 9_999, 9_999, 9_999], "two of them can be added up")
        XCTAssertEqual([two.facts?.more?.projects, two.facts?.more?.questions, two.facts?.more?.permissions], [9_999, 9_999, 9_999])
        XCTAssertNotNil(overview([machine()], ["mac": huge]).glance, "and the parts of one")
        var below = facts(); (below.needsYou, below.ready, below.rest) = (-4, -1, .init(waits: -2))
        below.more = .init(projects: -1, questions: -4, permissions: -1)
        let sum = overview([machine("a"), machine("b")], ["a": facts(), "b": below]).facts
        XCTAssertEqual([sum?.needsYou, sum?.ready, sum?.rest?.waits, sum?.more?.questions], [5, 2, 0, 5], "nothing is taken off the other Mac")
        XCTAssertEqual(overview([machine()], ["mac": f], key: SummaryPresentation.key("mac", "p2")).facts?.working, 2)
    }
    /// The card's own words (#913, F1): the parts of what waits are added up when a card is drawn.
    func testImpossiblePartsDoNotStopTheCard() {
        func card(_ q: Int?, _ a: Int?, _ s: Int?, needs: Int = 5) -> WorkGlance {
            var f = facts(10, needs); f.more = .init(projects: 2, questions: q, permissions: a, signIns: s)
            return .init(f, machineId: "mac", stale: false, now: now)
        }
        for v in [Int.max, .min, -1] {
            XCTAssertEqual(card(v, v, v).headline, "5 waiting for you")
            XCTAssertEqual(card(v, v, nil).headline, "5 waiting for you")
        }
        XCTAssertEqual(card(6, -1, nil).headline, "5 waiting for you", "not 6 less 1")
        XCTAssertEqual(card(5, 0, nil).headline, "5 questions for you")
        XCTAssertEqual(card(3, 2, nil).headline, "3 questions, 2 approvals")
        XCTAssertEqual(card(3, 1, 1).headline, "3 questions, 1 approval, 1 sign-in")
        XCTAssertEqual(card(9_999, nil, nil, needs: 9_999).headline, "9999 questions for you")
    }
    func testOneProjectOnly() {
        let key = SummaryPresentation.key("mac", "p1")
        XCTAssertEqual(overview([machine()], ["mac": facts()], key: key).facts?.working, 9)
        // Not among the ones the Mac names: the lists say it.
        var f = facts(); f.by = .init(list: [.init(id: "p2", n: 8, q: 5)], more: 2)
        let lists = [item("1", "p1", .working), item("2", "p1", .working), item("3", "p1", .needsYou), item("4", "p2", .working)]
        let o = overview([machine(items: lists)], ["mac": f], key: key)
        XCTAssertEqual([o.facts?.working, o.facts?.needsYou], [2, 1])
        XCTAssertEqual(o.glance?.projects, [.init(id: "p1", n: 2, q: 1)])
        XCTAssertEqual(SummaryRoute(o.url(needs: true))?.requestId, "r-3")
        // The Mac named them all and it is not there: nothing runs, which is not "finished".
        f.by?.more = 0
        XCTAssertEqual(overview([machine(items: lists)], ["mac": f], key: key).plain.title, "Nothing running")
    }
    func testATapOnlyOpens() {
        let o = overview([machine()], ["mac": facts()])
        XCTAssertEqual(SummaryRoute(o.url(needs: true))?.everything, true)
        let agents = SummaryRoute(o.url(needs: false))
        XCTAssertEqual(agents?.machineId, "mac")
        XCTAssertNil(agents?.chatId, "the Agents widget opens no decision")
        let p = SummaryPresentation(snapshot: .init(generatedAt: now, machines: [machine()]), date: now)
        XCTAssertEqual(SummaryRoute(o.url(project: "p2", in: p))?.projectId, "p2")
        XCTAssertEqual(overview([], [:]).url(needs: true).absoluteString, "superagent://summary")
    }

    // MARK: Old agents under new numbers (#917, 1)

    private let hours = -3 * 3600.0
    private func old(_ id: String, _ c: CompanionSummary.ConnectionState) -> CompanionSummary.Machine {
        var m = machine(id, c, items: [item("x", "p1", .needsYou), item("y", "p1", .working), item("z", "p1", .done)])
        m.observedAt = now.addingTimeInterval(hours); return m
    }
    private func rows(_ machines: [CompanionSummary.Machine], _ f: [String: WorkFacts], after: TimeInterval = 10, key: String? = nil) -> [String] {
        let p = SummaryPresentation(snapshot: .init(generatedAt: now, machines: machines), date: now.addingTimeInterval(after), projectKey: key)
        return SummaryOverview(p, facts: f, projects: true).rows(p, limit: 5).map { $0.machine.id + $0.item.id }
    }
    func testAgentsOfAMissingMacAreNotAmongThoseOfNow() {
        let here = machine("a", items: [item("1", "p1", .working)]), f = ["a": facts(1, 0), "b": facts(3, 2, at: now.addingTimeInterval(hours))]
        XCTAssertEqual(rows([here, old("b", .offline)], f), ["a1"])
        XCTAssertEqual(rows([old("b", .offline)], f), ["bx", "by", "bz"], "alone it is the offline widget, in the past tense")
    }
    func testAgentsOfAListThatFailedAreNotShown() {
        XCTAssertEqual(rows([old("a", .unknown)], ["a": facts(4, 0)]), [])
        XCTAssertEqual(rows([old("a", .unknown)], ["a": facts(4, 0)], after: 900), [], "nor as of 14:32, when they were not read")
        var justNow = machine("a", .unknown, items: [item("1", "p1", .working)]); justNow.observedAt = now.addingTimeInterval(-45)
        XCTAssertEqual(rows([justNow], ["a": facts(4, 0)]), [], "the last one failed")
        XCTAssertEqual(rows([machine("a", items: [item("1", "p1", .working)])], ["a": facts(4, 0)], after: 900), ["a1"], "read together, old together")
    }
    func testOneProjectFromAnOldListIsNotCounted() {
        let key = SummaryPresentation.key("a", "p1")
        var f = facts(9, 0); f.by = .init(list: [.init(id: "p2", n: 5, q: 0)], more: 4)
        let o = overview([old("a", .unknown)], ["a": f], key: key)
        XCTAssertNil(o.facts)
        XCTAssertEqual(o.plain.title, "No news of this project")
        XCTAssertTrue(o.plain.note.hasPrefix("Last read "))
        XCTAssertFalse(o.spoken.contains("working"))
        f.by?.list.append(.init(id: "p1", n: 3, q: 1))
        XCTAssertEqual(overview([old("a", .unknown)], ["a": f], key: key).facts?.working, 3, "the Mac itself named it just now")
        XCTAssertEqual(rows([old("a", .unknown)], ["a": f], key: key), [])
    }
    func testOldNewsIsSpokenInThePast() {
        let past = overview([machine()], ["mac": facts()], after: 900).spoken
        XCTAssertTrue(past.contains("A project had 9 agents working and 5 waiting for you"), past)
        XCTAssertTrue(past.contains("Mac battery was 64 percent"), past)
        XCTAssertTrue(overview([machine()], ["mac": facts()]).spoken.contains("A project 9 agents 5 waiting for you"))
    }

    // MARK: Where a tap goes (#917, 3)

    func testWithSeveralMacsATapOpensTheOneWhereMostWaitsAndNamesTheOthers() {
        var b = facts(1, 6); (b.chat, b.request) = ("bc", "br")
        let o = overview([machine("a"), machine("b"), machine("c")], ["a": facts(4, 1), "b": b, "c": facts(2, 0)])
        XCTAssertEqual(o.asks.first, "7 questions for you")
        let r = SummaryRoute(o.url(needs: true))
        XCTAssertEqual([r?.machineId, r?.chatId], ["b", "bc"])
        XCTAssertEqual(r?.everything, true)
        XCTAssertEqual(r?.elsewhere, [.init(machine: "a", n: 1, chat: "c")])
        XCTAssertEqual(SummaryRoute(o.url(needs: false))?.machineId, "a", "where most work")
        XCTAssertEqual(SummaryRoute(overview([machine()], ["mac": facts()]).url(needs: true))?.elsewhere, [])
        XCTAssertEqual(SummaryRoute(URL(string: "superagent://summary?machine=a&open=needs&also=nonsense")!)?.elsewhere, [])
    }
    private func link(_ also: [SummaryRoute.Elsewhere]) throws -> URL {
        let data = try JSONEncoder().encode(also).base64EncodedString()
        return URL(string: "superagent://summary?machine=a&open=needs")!.appending(queryItems: [.init(name: "also", value: data)])
    }
    func testALinksOtherMacsAreLimitedWhenRead() throws {
        // Any app can write such a link, so what `adding` leaves out says nothing here.
        let many = (0..<50).map { SummaryRoute.Elsewhere(machine: "m\($0)", n: $0 == 0 ? .max : $0) }
        let read = SummaryRoute(try link(many))?.elsewhere
        XCTAssertEqual(read?.map(\.machine), (0..<8).map { "m\($0)" })
        XCTAssertEqual(read?.map(\.n), [9_999, 1, 2, 3, 4, 5, 6, 7])
        let twice = try link([.init(machine: "b", n: 2, chat: "c"), .init(machine: "b", n: 5), .init(machine: "a", n: 3), .init(machine: "c", n: 0),
                              .init(machine: "d", n: .min), .init(machine: "e", n: 1)])
        XCTAssertEqual(SummaryRoute(twice)?.elsewhere, [.init(machine: "b", n: 2, chat: "c"), .init(machine: "e", n: 1)], "each Mac once, not the opened one, nothing without a number")
    }
    func testTheSheetStaysWhileAnotherMacIsNamedUnderIt() throws {
        func mac(_ id: String) -> PairedMachine {
            .init(id: id, name: "Mac \(id)", relay: "wss://example.invalid", deviceId: "d", secret: Data(count: 32), token: "t", pairedAt: now)
        }
        let app = AppState(machines: [mac("a"), mac("b")])
        XCTAssertTrue(app.openSummaryURL(try link([.init(machine: "b", n: 1), .init(machine: "unknown", n: 4)])))
        XCTAssertEqual(app.summaryRequest?.machineId, "a")
        XCTAssertEqual(app.waitingElsewhere.map(\.name), ["Mac b"], "only a paired Mac has a row")
        XCTAssertTrue(RequestSheet.stays(several: false, incomplete: false, moreElsewhere: !app.waitingElsewhere.isEmpty))
        // No row, nothing to keep it open for: one alone goes, as ever.
        XCTAssertTrue(app.openSummaryURL(try link([.init(machine: "unknown", n: 4)])))
        XCTAssertFalse(RequestSheet.stays(several: false, incomplete: false, moreElsewhere: !app.waitingElsewhere.isEmpty))
        XCTAssertTrue(RequestSheet.stays(several: true, incomplete: false, moreElsewhere: false))
        XCTAssertTrue(RequestSheet.stays(several: false, incomplete: true, moreElsewhere: false))
    }
    func testAWidgetOfOneProjectOpensThatProject() {
        let o = overview([machine()], ["mac": facts(9, 2)], key: SummaryPresentation.key("mac", "p1"))
        for url in [o.url(needs: true), o.url(needs: false), o.needsURL!] {
            let r = SummaryRoute(url)
            XCTAssertEqual([r?.machineId, r?.projectId], ["mac", "p1"])
            XCTAssertEqual(r?.everything, false)
        }
    }

    // MARK: Impossible data (#917, 2)

    func testWhatIsKeptIsWhatCanBeTrue() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("facts-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        var f = facts()
        (f.working, f.needsYou) = (.min, .max)
        (f.ready, f.done, f.total, f.chat, f.rest) = (.max, .min, .max, String(repeating: "c", count: 5000), .init(waits: .min))
        f.mac = .init(battery: .init(percent: 999_999, pluggedIn: false), cpu: -7)
        f.by = .init(list: (0..<40_000).map { .init(id: "project-\($0)", n: 1, q: 0) }, more: 0)
        WidgetFacts.save(f, machineId: "mac", heard: now, to: file)
        XCTAssertLessThan(try Data(contentsOf: file).count, 10_000)
        let kept = try XCTUnwrap(WidgetFacts.load(from: file, now: now)["mac"])
        XCTAssertEqual([kept.working, kept.needsYou, kept.ready, kept.done, kept.total, kept.rest?.waits], [0, 9_999, 9_999, 0, 9_999, 0])
        XCTAssertEqual([kept.mac?.battery?.percent, kept.mac?.cpu], [100, 0])
        XCTAssertNil(kept.chat)
        XCTAssertEqual([kept.by?.list.count, kept.by?.more], [48, 9_999])
        XCTAssertEqual(kept.checked, kept)
        // The same from a file that was written before.
        try JSONEncoder().encode(["mac": f].mapValues { var g = $0; g.by = nil; g.at = now.timeIntervalSince1970 * 1000; return g }).write(to: file)
        XCTAssertEqual(WidgetFacts.load(from: file, now: now)["mac"]?.needsYou, 9_999)
    }
    func testAFileThatCannotBeReadGoes() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("facts-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        for bad in [Data("nonsense".utf8), Data(count: 2_000_000)] {
            try bad.write(to: file)
            XCTAssertTrue(WidgetFacts.load(from: file, now: now).isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the widget writes and removes nothing")
            WidgetFacts.keep(["mac"], in: file, now: now)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            try bad.write(to: file)
            WidgetFacts.save(facts(), machineId: "mac", heard: now, to: file)
            XCTAssertEqual(WidgetFacts.load(from: file, now: now)["mac"]?.working, 10)
        }
    }

    // MARK: What is written

    func testAnOlderMacsListsAddUpOrSayNoProjects() throws {
        let lists = machine(items: [item("1", "p1", .working), item("2", "p2", .needsYou), item("3", "p2", .ready)])
        let f = try XCTUnwrap(CompanionSummaryPublisher.widgetFacts(nil, lists: lists, chats: [], battery: .init(percent: 40, pluggedIn: true)))
        XCTAssertEqual(f.by?.list, [.init(id: "p2", n: 0, q: 1), .init(id: "p1", n: 1, q: 0)])
        XCTAssertEqual(f.mac?.battery, .init(percent: 40, pluggedIn: true))
        var own = facts(); own.by = nil
        XCTAssertNil(CompanionSummaryPublisher.widgetFacts(own, lists: lists, chats: [], battery: nil)?.by, "10 and 5 are not in these lists")
        var failed = lists; failed.connection = .unknown
        var match = facts(1, 1); match.by = nil
        XCTAssertNotNil(CompanionSummaryPublisher.widgetFacts(match, lists: lists, chats: [], battery: nil)?.by)
        XCTAssertNil(CompanionSummaryPublisher.widgetFacts(match, lists: failed, chats: [], battery: nil)?.by, "an old list that happens to add up")
        XCTAssertNil(CompanionSummaryPublisher.widgetFacts(nil, lists: machine("mac", .unknown), chats: [], battery: nil))
        XCTAssertNotNil(CompanionSummaryPublisher.widgetFacts(own, lists: machine("mac", .unknown), chats: [], battery: nil), "a list that failed takes no count away")
    }
    func testTheFileHoldsNoTitleAndForgets() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("facts-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        var f = facts(at: now.addingTimeInterval(-40))
        f.more?.rows = [.init(title: "Private words", state: "ask")]
        WidgetFacts.save(f, machineId: "mac", heard: now, to: file)
        WidgetFacts.save(facts(), machineId: "other", heard: now, to: file)
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("Private"))
        XCTAssertEqual(WidgetFacts.load(from: file, now: now)["mac"]?.at, now.timeIntervalSince1970 * 1000, "by this phone's clock")
        WidgetFacts.keep(["mac"], in: file, now: now)
        XCTAssertEqual(Set(WidgetFacts.load(from: file, now: now).keys), ["mac"])
        XCTAssertTrue(WidgetFacts.load(from: file, now: now.addingTimeInterval(-3600)).isEmpty, "the clock was set back")
        let late = now.addingTimeInterval(CompanionSummary.keepDetails)
        XCTAssertTrue(WidgetFacts.load(from: file, now: late).isEmpty, "the widget leaves it out")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "and does not write: the app may just have saved")
        WidgetFacts.keep(["mac"], in: file, now: late)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
}
