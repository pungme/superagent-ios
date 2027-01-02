import ActivityKit
import CryptoKit
import XCTest
@testable import SuperAgent

@MainActor
final class WorkActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private var ms: Double { now.timeIntervalSince1970 * 1000 }
    private func clock(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
    }
    private func facts(_ needs: Int, _ working: Int, _ ready: Int = 0) -> WorkFacts {
        .init(needsYou: needs, working: working, ready: ready, at: ms - 10_000, until: ms + 590_000)
    }
    private func glance(_ f: WorkFacts?, stale: Bool = false, at: Date? = nil) -> WorkGlance {
        WorkGlance(f, machineId: "mac", stale: stale, now: at ?? now)
    }

    func testWorkingSaysSoAndThatNothingIsNeeded() {
        var f = facts(0, 15, 2)
        f.since = ms - 600_000
        let g = glance(f)
        XCTAssertEqual([g.headline, g.note, g.quiet, g.word, g.asOf], ["15 agents working", "Nothing needs you", nil, "15", clock(f.at)])
        XCTAssertEqual(g.spoken, "Superagent, 15 agents working, Nothing needs you, as of \(clock(f.at))")
        // Who finished, only when the Mac counted it, and never more than it watched.
        f.more = .init(projects: 1, finished: .init(n: 3, from: f.at - 3_600_000))
        XCTAssertEqual(glance(f).quiet, "3 finished in the last hour")
        f.more?.finished?.from = f.at - 1_200_000
        XCTAssertEqual(glance(f).quiet, "3 finished since \(clock(f.at - 1_200_000))")
        f.more?.finished?.n = 0
        XCTAssertNil(glance(f).quiet)
        var one = facts(0, 1, 4)
        one.done = 3; one.total = 7
        XCTAssertEqual([glance(one).headline, glance(one).quiet], ["1 agent working", "3 of 7 steps done"])
    }
    func testNeedsYouIsOneNumberWithItsParts() {
        func said(_ n: Int, _ q: Int?, _ a: Int?, signIns: Int? = nil) -> [String?] {
            var f = facts(n, 15, 2)
            f.more = .init(projects: 5, questions: q, permissions: a, signIns: signIns, asked: ms - 540_000)
            let g = glance(f)
            return [g.headline, g.note, g.quiet, g.word]
        }
        let since = "since \(clock(ms - 540_000))"
        XCTAssertEqual(said(5, 5, 0), ["5 questions for you", "Oldest waiting \(since)", "15 agents working", "5"])
        XCTAssertEqual(said(5, 3, 2), ["3 questions, 2 approvals", "Oldest waiting \(since)", "15 agents working", "5"])
        XCTAssertEqual(said(1, 0, 1), ["1 approval for you", "Waiting \(since)", "15 agents working", "1"])
        XCTAssertEqual(said(1, nil, nil, signIns: 1)[0], "1 sign-in for you")
        XCTAssertEqual(said(6, nil, nil, signIns: 1).prefix(2), ["6 waiting for you", "Oldest waiting \(since)"])
        // An older Mac's parts leave some out, and so does its time: 10 with 5 questions. One number, no second one.
        XCTAssertEqual(said(10, 5, 0), ["10 waiting for you", "Open to answer", "15 agents working", "10"])
        XCTAssertEqual([glance(facts(1, 0)).headline, glance(facts(1, 0)).note, glance(facts(1, 0)).quiet], ["1 waiting for you", "Open to answer", nil])
    }
    /// What the overview does not show stays off: who is to check, which project, the longest run.
    func testNothingElseIsSaid() {
        for (name, f) in WorkSamples.states(now: now) {
            let g = glance(f)
            for word in ["check", "project", "longest", "updated"] { XCTAssertFalse(g.spoken.contains(word), "\(name): \(g.spoken)") }
        }
    }
    func testFinished() {
        var f = facts(0, 0, 2)
        f.finishedAt = ms - 300_000
        XCTAssertEqual(glance(f).phase, .finished)
        XCTAssertEqual([glance(f).headline, glance(f).note, glance(f).quiet, glance(f).word], ["All done", "Finished at \(clock(ms - 300_000))", nil, "Done"])
        f.more = .init(projects: 0, finished: .init(n: 12, from: ms - 20_000_000))
        XCTAssertEqual([glance(f).note, glance(f).quiet], ["12 finished since \(clock(ms - 20_000_000))", "The last one at \(clock(ms - 300_000))"])
        f.more?.finished?.n = 1
        XCTAssertEqual([glance(f).note, glance(f).quiet], ["1 finished at \(clock(ms - 300_000))", nil])
    }
    func testDoneOnlyWhenItIs() {
        let all = WorkSamples.rest(now: now).map { glance($0) }
        XCTAssertEqual(all.map(\.headline), ["All done", "Nothing running", "Nothing running", "Nothing running", "All done"])
        XCTAssertEqual(all.map(\.phase), [.finished, .quiet, .quiet, .quiet, .finished])
        // For what, only when the Mac knows it of every one of them.
        XCTAssertEqual(all.map(\.quiet), [nil, "1 waiting for CI or a review", "3 waiting, not for you", nil, nil])
        XCTAssertEqual(all.map(\.word), ["Done", "Idle", "Idle", "Idle", "Done"])
        for g in all {
            XCTAssertTrue(g.spoken.hasPrefix("Superagent, \(g.headline), \(g.note)"))
            XCTAssertFalse(g.old)
        }
    }
    func testNothingRunningGivesWayToWorkQuestionsAndOldNews() {
        var f = WorkSamples.rest(now: now)[1]
        XCTAssertEqual(glance(f, stale: true).headline, "Last seen \(clock(f.at))")
        XCTAssertNil(glance(f, stale: true).quiet)
        f.away = true
        XCTAssertEqual(glance(f).headline, "Mac offline")
        f.away = nil; f.needsYou = 1
        XCTAssertEqual(glance(f).phase, .needsYou)
        f.needsYou = 0; f.working = 1
        XCTAssertEqual(glance(f).phase, .working)
        // Without the summary the words are the same.
        f.working = 0; f.more = nil
        XCTAssertEqual(glance(f).quiet, "1 waiting for CI or a review")
    }
    /// The app before this change reads the same bytes, without `rest`.
    func testAnOlderAppStillReadsIt() throws {
        struct Older: Decodable { var needsYou, working, ready: Int; var at, until: Double; var finishedAt: Double? }
        let f = WorkSamples.rest(now: now)[1]
        let old = try JSONDecoder().decode(Older.self, from: JSONEncoder().encode(f))
        XCTAssertEqual([old.needsYou, old.working, old.ready], [0, 0, 2])
        XCTAssertEqual(old.finishedAt, f.finishedAt)
    }
    func testOldNewsIsLastSeenNeverWorking() {
        let f = facts(0, 3)
        // iOS says it is stale, or its time is simply over (a push that came late).
        for g in [glance(f, stale: true), glance(f, at: now.addingTimeInterval(600))] {
            XCTAssertEqual(g.phase, .lastSeen)
            XCTAssertTrue(g.old)
            XCTAssertEqual(g.spoken, "Superagent, Last seen \(clock(f.at)), Open for the latest")
        }
        XCTAssertEqual(glance(nil).headline, "Open to check")
    }
    func testOffline() {
        var f = facts(0, 1)
        f.away = true
        let g = glance(f)
        XCTAssertEqual([g.headline, g.note, g.quiet, g.word], ["Mac offline", "Last seen \(clock(f.at))", nil, "Offline"])
        XCTAssertEqual(glance(f, stale: true).phase, .offline)
        // What waited still does. In the past tense.
        f.needsYou = 5; f.more = .init(projects: 1, questions: 3, permissions: 2)
        XCTAssertEqual(glance(f).quiet, "3 questions, 2 approvals were waiting for you")
        f.needsYou = 1; f.more = nil
        XCTAssertEqual(glance(f).quiet, "1 was waiting for you")
        // Yesterday's news has its day.
        XCTAssertTrue(glance(f, at: now.addingTimeInterval(86_400)).note.hasPrefix("Last seen \(Date(timeIntervalSince1970: f.at / 1000).formatted(.dateTime.weekday(.abbreviated))) "))
    }
    func testTapOpensTheRequest() {
        var f = facts(1, 0)
        f.chat = "c 1"; f.request = "r1"
        let route = SummaryRoute(glance(f).url)
        XCTAssertEqual([route?.machineId, route?.chatId, route?.requestId], ["mac", "c 1", "r1"])
        XCTAssertEqual(route?.everything, false)
        XCTAssertNil(SummaryRoute(glance(facts(0, 0)).url)?.chatId)
        // Several: all of them, and the first for a Mac that cannot list them.
        f.needsYou = 5
        XCTAssertEqual(SummaryRoute(glance(f).url)?.everything, true)
        XCTAssertEqual(SummaryRoute(glance(f).url)?.chatId, "c 1")
    }
    /// The number on the card and what a tap finds: the same list on the Mac, over all projects.
    func testATapFindsAsManyAsTheCardSays() {
        func ask(_ q: String) -> WireConductorSession.Ask { .init(question: q, options: [.init(label: "Yes"), .init(label: "No")]) }
        func item(_ chat: String, _ id: String, approval: Bool = false) -> WireDecisions.Item {
            .init(id: id, chatId: chat, title: chat, approval: approval ? .init(requestId: id, preview: "ls") : nil, ask: approval ? nil : ask(id), askAt: 5, updatedAt: 1)
        }
        func state(_ items: [WireDecisions.Item]) -> WireConductorState { var s = WireConductorState(chatId: "main", routing: "auto", sessions: []); s.decisions = .init(open: items); return s }
        let card = CardNeeds(needs: [
            .init(chat: "a", project: "p", title: "a", id: "r1", request: "r1"), .init(chat: "a", project: "p", title: "a", id: "r2", request: "r2"),
            .init(chat: "marked", project: "p", title: "m", id: "q1"), .init(chat: "b", project: "q", title: "b", id: "q2"),
            .init(chat: "solo", project: "x", title: "Solo", request: "r9", plain: true)])
        XCTAssertEqual(card.projects, ["p", "q"])
        let found = card.decisions(["p": state([item("a", "r1", approval: true), item("a", "r2", approval: true), item("marked", "q1"), item("later", "q7")]),
                                    "q": state([item("b", "q2")])], in: [])
        XCTAssertEqual(found.count, card.needs.count, "Without the one the person put on Later")
        XCTAssertEqual(Set(found.map(\.session.chatId)), ["a", "marked", "b", "solo"])
        XCTAssertEqual(DecisionWalk(found).round.count, 5)
    }
    private static func oneQuestion(_ chat: String, _ id: String) -> WireConductorState {
        var s = WireConductorState(chatId: "main", routing: "auto", sessions: [])
        s.decisions = .init(open: [.init(id: id, chatId: chat, title: chat, approval: nil, ask: .init(question: id, options: [.init(label: "Yes"), .init(label: "No")]), askAt: 5, updatedAt: 1)])
        return s
    }
    /// One project cannot be read and one says nothing: the third and the ordinary chat are there at once.
    @MainActor func testAProjectThatCannotBeReadHidesNoOther() async {
        let board = CardBoard(), solo = CardNeeds.Need(chat: "solo", project: "x", title: "Solo", request: "r9", plain: true)
        board.patience = .milliseconds(150)
        func ids() -> Set<String> { Set(board.decisions(in: []).map(\.session.chatId)) }
        func need(_ p: String, _ id: String = "q") -> CardNeeds.Need { .init(chat: p, project: p, title: p, id: id) }
        board.hear(.init(needs: [need("good"), need("broken"), need("silent"), need("silent", "q2"), solo]))
        XCTAssertEqual(ids(), ["solo"], "Before any project was read")
        var broken = true, asked: [String] = []
        let (answers, late) = AsyncStream.makeStream(of: Void.self)
        func read(_ p: String) async throws -> WireConductorState {
            asked.append(p)
            if p == "broken", broken { throw RpcError(code: "not-found", message: "") }
            if p == "silent" { for await _ in answers { break } }
            return Self.oneQuestion(p, "q")
        }
        let round = Task { await board.catchUp(read) }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(ids(), ["solo", "good"])
        XCTAssertEqual(board.unread.map(\.id), ["broken"])
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(board.unread.map(\.id), ["broken", "silent"])
        XCTAssertEqual(board.unread.map(\.waiting), [1, 2])
        XCTAssertFalse(board.nothing)
        // The next round asks neither the one that was read nor the one that still owes an answer.
        asked = []; broken = false
        await board.catchUp(read)
        XCTAssertEqual(asked, ["broken"])
        XCTAssertEqual(ids(), ["solo", "good", "broken"])
        late.yield(); await round.value
        XCTAssertEqual(ids(), ["solo", "good", "broken", "silent"])
        XCTAssertTrue(board.unread.isEmpty); XCTAssertFalse(board.incomplete)
        // It fails later on: its last list stays, without what was answered, and the sheet says so.
        broken = true
        board.hear(.init(needs: [need("good"), need("broken"), need("broken", "new"), solo]))
        await board.catchUp(read)
        XCTAssertEqual(ids(), ["solo", "good", "broken"])
        XCTAssertEqual(board.unread.map(\.waiting), [2])
        board.hear(.init(needs: []))
        XCTAssertTrue(board.nothing && board.unread.isEmpty && ids().isEmpty)
    }
    @MainActor func testAProjectIsReadAgainOnlyWhenItsNeedsChanged() async {
        let board = CardBoard()
        var asked: [String] = []
        func look(_ needs: [CardNeeds.Need]) async -> [String] {
            asked = []
            board.hear(.init(needs: needs))
            await board.catchUp { asked.append($0); return Self.oneQuestion($0, "q") }
            return asked.sorted()
        }
        let a = CardNeeds.Need(chat: "a", project: "a", title: "a", id: "q", at: 1), b = CardNeeds.Need(chat: "b", project: "b", title: "b", id: "q", at: 1)
        var first = await look([a, b]); XCTAssertEqual(first, ["a", "b"])
        first = await look([a, b]); XCTAssertEqual(first, [])
        var later = b; later.at = 2
        first = await look([a, later]); XCTAssertEqual(first, ["b"])
        first = await look([a]); XCTAssertEqual(first, [])
        first = await look([a, later]); XCTAssertEqual(first, ["b"])
    }
    /// Counted, and not to be shown here: a row that opens its chat, one for each chat.
    func testWhatCannotBeShownOpensItsChat() {
        let needs = CardNeeds(needs: [.init(chat: "solo", project: "x", title: "Solo", plain: true),
                                      .init(chat: "a", project: "p", title: "A", id: "gone"), .init(chat: "a", project: "p", title: "A", id: "gone too")])
        let states = ["p": Self.oneQuestion("b", "q")]
        let found = needs.decisions(states, in: [])
        XCTAssertEqual(found.map(\.id).sorted(), ["c:a", "c:solo"])
        XCTAssertTrue(found.allSatisfy(\.chatOnly))
        XCTAssertEqual(needs.decisions(states, in: [], old: ["p"]).map(\.id), ["c:solo"], "A list from before says nothing of what is new")
    }

    /// The projects on the card add up to its two numbers; the fourth place says how many more there are.
    func testTheProjectsOnTheCard() {
        let all = WorkSamples.projects(now: now).map { glance($0) }
        XCTAssertEqual(all.map(\.running), ["10 agents working", "6 agents working", "117 agents working", "1 agent working", nil, "10 agents working", "9999 agents working"])
        XCTAssertEqual(all.map(\.projects.count), [4, 2, 3, 1, 2, 4, 3])
        XCTAssertEqual(all.map(\.others), [0, 0, 6, 0, 0, 0, 401])
        XCTAssertEqual([all[0].projects.map(\.n).reduce(0, +), all[0].projects.map(\.q).reduce(0, +)], [10, 5])
        XCTAssertEqual([all[3].steps, all[0].steps], ["3 of 7 steps", nil])
        XCTAssertEqual(all[0].headline, "5 questions for you")
        // Old news names no project, and an older Mac sends none.
        XCTAssertTrue(glance(WorkSamples.projects(now: now)[0], stale: true).projects.isEmpty)
        XCTAssertTrue(glance(WorkSamples.real(now: now)).projects.isEmpty)
    }
    /// Counts that cannot be (#913, E1) neither stop the card nor stand on it.
    func testImpossibleProjectsAreLeftOut() throws {
        func by(_ json: String) throws -> WorkGlance {
            let ms = now.timeIntervalSince1970 * 1000
            return glance(try JSONDecoder().decode(WorkFacts.self, from: Data(#"{"needsYou":5,"working":10,"ready":0,"at":\#(ms),"until":\#(ms + 600_000),"by":\#(json)}"#.utf8)))
        }
        let huge = try by(#"{"list":[{"id":"a","n":9223372036854775807,"q":9223372036854775807},{"id":"b","n":1,"q":0}],"more":9223372036854775807}"#)
        XCTAssertEqual(huge.projects.map(\.n), [9_999, 1]); XCTAssertEqual(huge.projects[0].q, 9_999); XCTAssertEqual(huge.others, 9_999)
        let wrong = try by(#"{"list":[{"id":"a","n":-5,"q":0},{"id":"b","n":2,"q":-1},{"id":"c","n":1,"q":1},{"id":"c","n":7,"q":7}],"more":-9}"#)
        XCTAssertEqual(wrong.projects, [.init(id: "c", n: 1, q: 1)]); XCTAssertEqual(wrong.others, 0)
        XCTAssertFalse(wrong.told.contains("-"))
        let many = try by(#"{"list":[\#((0..<500).map { #"{"id":"\#($0)","n":1,"q":0}"# }.joined(separator: ","))],"more":2}"#)
        XCTAssertEqual([many.projects.count, many.others], [3, 499])
    }
    func testTheLastTileHoldsItsNumber() {
        XCTAssertEqual([1, 6, 99, 100, 403, 9_999].map(WorkProjects.further), ["+1", "+6", "+99", "99+", "99+", "99+"])
    }
    /// The person's switch, read where the card is drawn. On unless it was turned off.
    func testSwitchedOffTheCardDrawsNoProject() {
        let was = CardTitles.defaults?.object(forKey: CardProjects.key)
        defer { CardTitles.defaults?.set(was, forKey: CardProjects.key) }
        let card = WorkActivityAttributes(machineId: "mac", key: WorkActivityAttributes.newKey(), startedAt: now)
        let push = WorkActivityAttributes.ContentState(WorkSamples.projects(now: now)[0], key: card.key)
        func drawn() -> WorkGlance { WorkGlance(push, card, stale: false, now: now) }
        CardTitles.defaults?.removeObject(forKey: CardProjects.key)
        XCTAssertEqual(drawn().projects.count, 4)
        CardProjects.shown = false
        XCTAssertTrue(drawn().projects.isEmpty && drawn().others == 0)
        XCTAssertEqual(drawn().running, "10 agents working")
        CardProjects.shown = true
        XCTAssertEqual(drawn().projects.count, 4)
    }

    func testWithTitles() {
        let all = WorkSamples.rich(titles: true, now: now).map { glance($0) }
        XCTAssertEqual([all[2].note, all[2].tail], ["Check the user interface in every language and on every size of screen", "since \(clock(ms - 540_000))"])
        XCTAssertEqual([all[0].note, all[0].quiet], ["Nothing needs you", "Prepare the calendar for the next exhibition"])
        let bare = WorkSamples.rich(titles: true, now: now)[2].untitled
        XCTAssertFalse(String(decoding: try! JSONEncoder().encode(bare), as: UTF8.self).contains("poster"))
    }
    /// Off is the phone's word: a push from a Mac that has not heard of it still carries titles.
    func testSwitchedOffTheCardDrawsNoTitleWhateverThePushCarries() throws {
        let was = CardTitles.defaults?.object(forKey: CardTitles.key)
        defer { CardTitles.defaults?.set(was, forKey: CardTitles.key) }
        let card = WorkActivityAttributes(machineId: "mac", key: WorkActivityAttributes.newKey(), startedAt: now)
        for f in WorkSamples.rich(titles: true, now: now) where f.needsYou > 0 || f.working == 1 {
            let push = WorkActivityAttributes.ContentState(f, key: card.key)
            let titles = try XCTUnwrap(push.opened(with: card.key)?.more?.rows).map(\.title)
            // As the widget calls it: it reads the switch itself.
            func drawn() -> WorkGlance { WorkGlance(push, card, stale: false, now: now) }
            CardTitles.shown = true
            XCTAssertTrue(titles.contains { drawn().spoken.contains($0) })
            CardTitles.shown = false
            XCTAssertEqual(drawn(), glance(f.untitled))
            for t in titles { XCTAssertFalse(String(describing: drawn()).contains(t) || drawn().spoken.contains(t), t) }
            CardTitles.defaults?.removeObject(forKey: CardTitles.key)
            XCTAssertEqual(drawn(), glance(f.untitled), "Never chosen is off")
        }
    }
    func testSwitchingOffReachesTheCardBeforeAnyMacAnswers() {
        let was = CardTitles.shown, chosen = UserDefaults.standard.object(forKey: WorkActivityFollower.titlesKey)
        defer { CardTitles.shown = was; UserDefaults.standard.set(chosen, forKey: WorkActivityFollower.titlesKey) }
        CardTitles.shown = true
        UserDefaults.standard.set(false, forKey: WorkActivityFollower.titlesKey)
        CompanionSummaryPublisher.shared.titlesChanged()
        XCTAssertFalse(CardTitles.shown)
    }
    func testTheMacIsOnTheCardWhileItReports() {
        // Online with its battery. Gone: "Offline" the moment its word ends, or when iOS says it is stale, and no battery.
        for f in [facts(0, 3, 4), facts(1, 2), facts(0, 0)] + WorkSamples.rest(now: now) {
            for mac in [WorkSamples.macs[0], WorkSamples.macs[1], WorkSamples.macs[3]] {
                let f = WorkSamples.with(mac, f), end = Date(timeIntervalSince1970: f.until / 1000)
                XCTAssertNil(glance(f).low); XCTAssertNil(glance(f).cpu)
                XCTAssertTrue(glance(f).online); XCTAssertTrue(glance(f).spoken.contains("Mac online"))
                XCTAssertEqual(glance(f).spoken.contains("battery"), mac.battery != nil)
                XCTAssertFalse(glance(f, at: end.addingTimeInterval(-1)).old)
                for old in [glance(f, at: end), glance(f, stale: true)] {
                    XCTAssertEqual([old.headline, old.note, old.word], ["Mac offline", "Last seen \(clock(f.at))", "Offline"])
                    XCTAssertFalse(old.online); XCTAssertNil(old.battery); XCTAssertFalse(old.spoken.contains("battery"))
                }
            }
        }
    }
    func testTheCPUIsSaidOnlyWhileItIsNews() {
        let mac = WorkFacts.Mac(battery: .init(percent: 64, pluggedIn: false), cpu: 42)
        for f in [facts(0, 3, 4), facts(1, 2)] {
            let f = WorkSamples.with(mac, f), g = glance(f), end = Date(timeIntervalSince1970: f.until / 1000)
            XCTAssertEqual(g.cpu, 42)
            XCTAssertNotNil(g.asOf, "Its time stands beside it")
            XCTAssertEqual(glance(f, at: now.addingTimeInterval(285)).cpu, 42)
            XCTAssertNil(glance(f, at: now.addingTimeInterval(295)).cpu, "Dropped while the rest still holds")
            XCTAssertTrue(g.spoken.hasSuffix("Mac CPU 42 percent, as of \(clock(f.at))"), g.spoken)
            XCTAssertFalse(g.word.contains("42"), "The small Island keeps its count")
            var away = f
            away.away = true
            for old in [glance(f, at: end), glance(f, stale: true), glance(away), glance(WorkActivityFollower.bounded(f, macFollows: false))] {
                XCTAssertNil(old.cpu)
                XCTAssertFalse(old.spoken.contains("CPU"), old.spoken)
            }
        }
        // An older Mac, and numbers that cannot be.
        XCTAssertFalse(glance(WorkSamples.with(WorkSamples.macs[0], facts(0, 3))).spoken.contains("CPU"))
        XCTAssertEqual([-3, 250].map { glance(WorkSamples.with(.init(cpu: $0), facts(0, 3))).cpu }, [0, 100])
    }
    /// "Offline" needs a Mac that was going to speak again. Without that the card only knows when it last heard something.
    func testOfflineIsNotSaidOfAMacThatOnlyStoppedFollowing() {
        let f = WorkSamples.with(WorkSamples.macs[0], facts(0, 3))
        XCTAssertEqual(WorkActivityFollower.bounded(f, macFollows: true), f)
        let alone = WorkActivityFollower.bounded(f, macFollows: false)
        for g in [glance(alone, at: now.addingTimeInterval(300)), glance(facts(0, 3), stale: true)] {
            XCTAssertEqual(g.phase, .lastSeen)
            XCTAssertEqual(g.headline, "Last seen \(clock(f.at))")
            XCTAssertFalse(g.spoken.localizedCaseInsensitiveContains("offline"))
        }
    }
    func testLowIsSaidOnlyNowAndOnlyWithoutTheCharger() {
        func low(_ percent: Int, _ pluggedIn: Bool, stale: Bool = false) -> Int? {
            glance(WorkSamples.with(.init(battery: .init(percent: percent, pluggedIn: pluggedIn)), facts(0, 1)), stale: stale).low
        }
        XCTAssertEqual([low(20, false), low(21, false), low(5, true), low(5, false, stale: true)], [20, nil, nil, nil])
        XCTAssertTrue(glance(WorkSamples.with(WorkSamples.macs[2], facts(0, 1))).spoken.contains("Mac battery low, 12 percent"))
    }
    /// The app on the phone may be the older one: it reads what it knows (WorkFacts as of 1.0.20).
    func testAnOlderAppReadsANewMac() throws {
        struct Older: Decodable { var needsYou: Int, working: Int, ready: Int, at: Double, until: Double; var more: WorkFacts.More?; var rest: WorkFacts.Rest? }
        let f = WorkSamples.with(WorkSamples.macs[0], WorkSamples.rich(titles: false)[1])
        XCTAssertEqual(try JSONDecoder().decode(Older.self, from: JSONEncoder().encode(f)).working, 5)
    }

    /// The Mac's own bytes (superagent-desktop fixtures/companion/work-activity.json), as Apple delivers them.
    func testOpensWhatTheMacSealed() throws {
        for name in ["work-activity", "work-activity-more", "work-activity-rest", "work-activity-mac", "work-activity-cpu", "work-activity-words", "work-activity-projects", "work-activity-conductors"] { try opens(name) }
    }
    private func opens(_ name: String) throws {
        struct Vector: Decodable { var key: Data; var facts: WorkFacts; var sealed: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
        let v = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
        let state = try JSONDecoder().decode(WorkActivityAttributes.ContentState.self,
                                             from: JSONEncoder().encode(["sealed": v.sealed]))
        XCTAssertEqual(state.opened(with: v.key), v.facts)
        XCTAssertNil(state.opened(with: WorkActivityAttributes.newKey()), "Another card's key opens nothing")
        XCTAssertNil(WorkFacts.open("AAAA", key: v.key))
        XCTAssertEqual(WorkActivityAttributes.newKey().count, 32)
        XCTAssertNotEqual(WorkActivityAttributes.newKey(), WorkActivityAttributes.newKey())
    }

    /// Without the card's key nothing gets on it: not the relay, not Apple, not a holder of the token.
    func testAnUpdateThatIsNotSealedShowsNothingOfIt() throws {
        let card = WorkActivityAttributes(machineId: "mac", key: WorkActivityAttributes.newKey(), startedAt: now)
        let forged = Data(#"{"facts":{"needsYou":0,"working":9,"ready":0,"at":\#(ms),"until":\#(ms + 9e9),"chat":"CHOSEN","request":"CHOSEN-R"}}"#.utf8)
        let state = try JSONDecoder().decode(WorkActivityAttributes.ContentState.self, from: forged)
        for at in [now, now.addingTimeInterval(86_400)] {
            let g = WorkGlance(state, card, stale: false, now: at)
            XCTAssertEqual([g.headline, g.note, g.word], ["Open to check", "No news from your Mac", "Check"])
            XCTAssertNil(g.quiet)
            XCTAssertEqual(g.url.absoluteString, "superagent://summary?machine=mac")
        }
    }
    /// The app's own updates go the same way, so there is no other door.
    func testTheAppSealsItsOwnUpdates() throws {
        var f = facts(1, 2); f.chat = "chat-1"
        let key = WorkActivityAttributes.newKey()
        let state = WorkActivityAttributes.ContentState(f, key: key)
        XCTAssertEqual(state.opened(with: key), f)
        XCTAssertNil(state.opened(with: WorkActivityAttributes.newKey()))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(state), as: UTF8.self).contains("chat-1"))
    }
    /// Cards that are gone, or whose Mac was removed, are reported until their Mac heard it.
    func testAMacIsToldOfACardThatIsGone() {
        WorkActivityFollower.followed = []
        defer { WorkActivityFollower.followed = [] }
        WorkActivityFollower.followed = ["a", "b"]
        XCTAssertEqual(WorkActivityFollower.gone(card: "a"), ["b"])
        XCTAssertEqual(WorkActivityFollower.gone(card: nil), ["a", "b"])
        // Removed on the phone: said on the way out, once, and only to a Mac that follows a card.
        guard case .req(_, "activity.forget", _)? = WorkActivityFollower.farewell(to: "a") else { return XCTFail("nothing said") }
        XCTAssertNil(WorkActivityFollower.farewell(to: "a"))
        XCTAssertEqual(WorkActivityFollower.followed, ["b"])
    }

    func testOlderMacCountsAgentsAndOtherRunningChats() {
        func item(_ id: String, _ s: CompanionSummary.WorkState) -> CompanionSummary.Item {
            .init(id: id, projectId: "p", state: s, updatedAt: now, title: "PRIVATE")
        }
        func chat(_ id: String, live: Bool, _ role: String? = nil) -> WireChat {
            .init(id: id, workspaceId: "p", title: "PRIVATE", updatedAt: 0, live: live, preview: nil, conductor: role)
        }
        let mac = CompanionSummary.Machine(id: "mac", observedAt: now, connection: .connected, projects: [],
                                           items: [item("a", .working), item("b", .ready)])
        let chats = [chat("a", live: true, "session"), chat("main", live: true, "main"), chat("solo", live: true), chat("old", live: false)]
        let f = WorkActivityFollower.count(mac, chats: chats, was: nil, now: now)
        XCTAssertEqual([f.needsYou, f.working, f.ready], [0, 2, 1], "The Conductor is not one of its agents")
        XCTAssertEqual(f.until - f.at, WorkActivityFollower.alone)
        XCTAssertFalse(String(decoding: try! JSONEncoder().encode(f), as: UTF8.self).contains("PRIVATE"))
        // Finished keeps its first time through later looks.
        let none = CompanionSummary.Machine(id: "mac", observedAt: now, connection: .connected, projects: [], items: [])
        let done = WorkActivityFollower.count(none, chats: [], was: nil, now: now)
        XCTAssertEqual(WorkActivityFollower.count(none, chats: [], was: done, now: now.addingTimeInterval(60)).finishedAt, done.finishedAt)
    }
    func testTheMacsWordIsShortUntilItFollowsTheCard() {
        var f = facts(0, 1)
        f.until = f.at + WorkActivityFollower.word
        XCTAssertEqual(WorkActivityFollower.bounded(f, macFollows: false).until, f.at + WorkActivityFollower.alone)
        XCTAssertEqual(WorkActivityFollower.bounded(f, macFollows: true).until, f.until)
    }
    func testDismissedStaysAwayOnlyForTheSameRun() {
        var f = facts(0, 1)
        f.since = 5
        var later = f; later.working = 4; later.chat = "other"
        XCTAssertEqual(WorkActivityFollower.run(f, machineId: "m"), WorkActivityFollower.run(later, machineId: "m"))
        later.since = 9
        XCTAssertNotEqual(WorkActivityFollower.run(f, machineId: "m"), WorkActivityFollower.run(later, machineId: "m"))
        // Nothing ran, an agent only waited: the same question stays away, its next one gets a card.
        var waits = facts(1, 0)
        waits.chat = "c"; waits.request = "r1"
        var ready = waits; ready.ready = 3
        XCTAssertEqual(WorkActivityFollower.run(waits, machineId: "m"), WorkActivityFollower.run(ready, machineId: "m"))
        var next = waits; next.request = "r2"
        XCTAssertNotEqual(WorkActivityFollower.run(waits, machineId: "m"), WorkActivityFollower.run(next, machineId: "m"))
    }

    /// The Mac ends a card that iOS is about to end (work-activity.ts `endMs`): over on any clock.
    func testTheMacsLastWordOnALongCardReadsLastSeen() {
        var f = facts(0, 2)
        f.since = ms - 8 * 3_600_000; f.until = 0
        for at in [now, now.addingTimeInterval(-60)] {
            let g = glance(f, at: at)
            XCTAssertEqual([g.headline, g.quiet], ["Last seen \(clock(f.at))", nil])
        }
    }
    func testOnlyACardThePersonSwipedAwayStaysAway() {
        let card = WorkActivityFollower.LastCard(id: "a", run: "m|5", startedAt: now)
        func after(_ s: ActivityState?, hours: Double) -> WorkActivityFollower.LastCard? {
            WorkActivityFollower.remembered(card, state: s, now: now.addingTimeInterval(hours * 3600))
        }
        XCTAssertEqual(after(.active, hours: 1), card)
        XCTAssertEqual(after(.stale, hours: 1), card)
        // Ended by iOS or the Mac, still on the Lock Screen: the same work gets a new one.
        XCTAssertNil(after(.ended, hours: 1))
        XCTAssertNil(after(.ended, hours: 8.5))
        // Only an observed dismissal counts; mere absence after a launch does not.
        XCTAssertEqual(after(.dismissed, hours: 1)?.dismissed, true)
        XCTAssertNil(after(nil, hours: 1))
        // Ended after its eight hours and taken off the Lock Screen by iOS.
        XCTAssertNil(after(nil, hours: 8))
        XCTAssertNil(after(.dismissed, hours: 12))
        // Even an observed dismissal expires while the same work continues.
        XCTAssertNil(WorkActivityFollower.remembered(after(.dismissed, hours: 1), state: nil, now: now.addingTimeInterval(9 * 3600)))
        XCTAssertNil(WorkActivityFollower.remembered(nil, state: nil, now: now))
    }
    func testTheLastCardIsKeptAcrossLaunches() {
        let was = WorkActivityFollower.last
        defer { WorkActivityFollower.last = was }
        let card = WorkActivityFollower.LastCard(id: "a", run: "m|5", startedAt: now, dismissed: true)
        WorkActivityFollower.last = card
        XCTAssertEqual(WorkActivityFollower.last, card)
        WorkActivityFollower.forgetRun()
        XCTAssertNil(WorkActivityFollower.last)
    }

    /// A Mac played frame by frame: `ahead` is how far its clock runs before this phone's.
    private final class Mac {
        var asked: [String] = []
        var startedAt: Double?
        var working = 1
        var ahead: Double = 0
    }
    private func connection(_ mac: Mac) async -> Connection {
        let c = Connection(machine: PairedMachine(id: "work-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        c.frameHook = { [weak c] frame in
            guard case let .req(id, method, params) = frame, method.hasPrefix("activity.") else { return }
            mac.asked.append(method)
            if case let .object(o)? = params, case let .number(n)? = o["startedAt"] { mac.startedAt = n }
            // More began to work between the card's start and its registration.
            if method == "activity.register" { mac.working = 4 }
            let at = (Date().timeIntervalSince1970 + mac.ahead) * 1000
            let f = WorkFacts(needsYou: 0, working: mac.working, ready: 0, at: at, until: at + 600_000)
            let data = method == "activity.facts" ? try! JSONEncoder().encode(f) : Data("{}".utf8)
            Task { @MainActor in c?._applyForTests(.res(id: id, result: .success(data))) }
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.38", protocolVersion: 1, remoteControl: nil,
                                                       conductor: 17, workActivity: 1), tree: [], chats: []))
        try? await Task.sleep(for: .milliseconds(40))
        return c
    }
    func testAnAddressBringsTheMacsNewestWordNotTheCardsFirst() async {
        WorkActivityFollower.followed = []
        defer { WorkActivityFollower.followed = [] }
        let mac = Mac(), c = await connection(mac)
        let card = WorkActivityAttributes(ready: CardKeys.entry(for: c.machine.id)!.id, startedAt: now)
        let f = await WorkActivityFollower.follow(Data([1, 2]), card, c)
        XCTAssertEqual(f?.working, 4)
        XCTAssertEqual(mac.asked, ["activity.facts", "activity.register", "activity.facts"])
        XCTAssertEqual(mac.startedAt, ms, "The Mac ends the card before iOS does")
        XCTAssertEqual(WorkActivityFollower.followed, [c.machine.id])
    }
    func testAMacWhoseClockIsOffDoesNotFollow() async {
        WorkActivityFollower.followed = []
        defer { WorkActivityFollower.followed = [] }
        for ahead in [3600.0, -3600] {
            let mac = Mac(), c = await connection(mac)
            mac.ahead = ahead
            let own = await WorkActivityFollower.ask(c)
            XCTAssertNil(own.facts)
            XCTAssertTrue(own.offClock)
            let card = WorkActivityAttributes(ready: CardKeys.entry(for: c.machine.id)!.id, startedAt: now)
            let f = await WorkActivityFollower.follow(Data([1, 2]), card, c)
            XCTAssertNil(f)
            XCTAssertFalse(mac.asked.contains("activity.register"), "It pushes at once when registered, with times that mean nothing here")
            XCTAssertTrue(WorkActivityFollower.followed.isEmpty)
        }
        let answered = now.addingTimeInterval(20)
        XCTAssertTrue(WorkActivityFollower.inStep(ms - 59_000, asked: now, answered: answered))
        XCTAssertTrue(WorkActivityFollower.inStep(ms + 79_000, asked: now, answered: answered), "A slow answer is not a wrong clock")
        XCTAssertFalse(WorkActivityFollower.inStep(ms + 81_000, asked: now, answered: answered))
    }
}
