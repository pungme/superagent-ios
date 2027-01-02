import SwiftUI
import XCTest
@testable import SuperAgent

/// Invented agents, shaped like real days.
enum WorkSamples {
    /// Nothing runs: finished, one waits for CI, three wait for all sorts, stopped or not known, an older Mac.
    static func rest(now: Date = Date()) -> [WorkFacts] {
        let ms = now.timeIntervalSince1970 * 1000, min = 60_000.0
        return ([.init(waits: 0, finished: ms - 6 * min), .init(waits: 1, checks: true), .init(waits: 3), .init(waits: 0), nil] as [WorkFacts.Rest?]).map {
            WorkFacts(needsYou: 0, working: 0, ready: 2, at: ms - 0.3 * min, until: ms + 9 * min, finishedAt: ms - 8 * min,
                      more: .init(projects: 0, last: ms - 25 * min), rest: $0)
        }
    }
    /// The computer: on battery, charging, low, without one.
    static let macs: [WorkFacts.Mac] = [.init(battery: .init(percent: 64, pluggedIn: false)), .init(battery: .init(percent: 100, pluggedIn: true)),
                                        .init(battery: .init(percent: 12, pluggedIn: false)), .init()]
    /// The person's own Lock Screen of 2027-01-01, with the parts as they add up now.
    static func real(now: Date = Date(), finished: Int = 3) -> WorkFacts {
        let ms = now.timeIntervalSince1970 * 1000, min = 60_000.0
        return WorkFacts(needsYou: 10, working: 15, ready: 2, at: ms - 0.3 * min, until: ms + 9 * min, since: ms - 134 * min, chat: "c", more:
            .init(projects: 5, questions: 8, permissions: 2, asked: ms - 335 * min, longest: ms - 29 * min, last: ms - 4 * min,
                  finished: .init(n: finished, from: ms - 60.3 * min)), mac: .init(battery: .init(percent: 100, pluggedIn: true), cpu: 24))
    }
    /// Every state a card can be in, in the order of the report.
    static func states(now: Date = Date()) -> [(String, WorkFacts)] {
        let ms = now.timeIntervalSince1970 * 1000, min = 60_000.0
        var one = real(now: now); one.needsYou = 5; one.more?.questions = 5; one.more?.permissions = 0
        var two = real(now: now); two.needsYou = 5; two.more?.questions = 3; two.more?.permissions = 2
        var older = real(now: now); older.more?.questions = 5; older.more?.permissions = 0; older.more?.finished = nil; older.mac?.cpu = nil
        var signIn = real(now: now); signIn.more?.questions = nil; signIn.more?.permissions = nil; signIn.more?.signIns = 1
        var works = real(now: now); works.needsYou = 0; works.more?.questions = nil; works.more?.permissions = nil; works.more?.asked = nil
        var early = works; early.more?.finished = .init(n: 3, from: ms - 20 * min)
        var steps = works; steps.working = 1; steps.done = 3; steps.total = 7
        var low = works; low.mac = busy
        var lowAsks = real(now: now); lowAsks.mac = busy
        var done = works; done.working = 0; done.since = nil; done.finishedAt = ms - 6 * min; done.mac?.cpu = nil
        done.more = .init(projects: 0, last: ms - 6 * min, finished: .init(n: 12, from: ms - 335 * min)); done.rest = .init(waits: 0, finished: ms - 6 * min)
        var rest = done; rest.rest = .init(waits: 3, checks: true)
        var away = two; away.away = true
        var gone = works; gone.until = 0
        var seen = works; seen.until = 0; seen.mac = nil
        return [("questions", one), ("questions and approvals", two), ("the real ten", real(now: now)), ("with a sign-in", signIn), ("older Mac", older),
                ("working", works), ("working, just begun", early), ("one agent, steps", steps), ("battery low", low), ("battery low, asks", lowAsks),
                ("all done", done), ("waits for CI", rest), ("offline, asked", away), ("offline", gone), ("last seen", seen)]
    }
    /// By project: four, one, more than fit, only waiting, chats outside any, and with a title.
    static func projects(now: Date = Date()) -> [WorkFacts] { byProject(now: now).plain }
    /// Each Conductor with its steps and its CPU: one, two, three, four, eight, at their widest, with titles.
    static func conductors(now: Date = Date()) -> [WorkFacts] { byProject(now: now).rows }
    private static func byProject(now: Date) -> (plain: [WorkFacts], rows: [WorkFacts]) {
        typealias P = WorkFacts.ByProject.Project
        func f(_ q: Int, _ w: Int, _ by: [P], more: Int = 0) -> WorkFacts {
            var f = real(now: now); f.needsYou = q; f.working = w; f.more?.questions = q; f.more?.permissions = 0; f.by = .init(list: by, more: more); return f
        }
        var many = f(18, 117, [P(id: "a", n: 44, q: 12), P(id: "b", n: 30, q: 3), P(id: "c", n: 0, q: 2), P(id: "d", n: 9, q: 0)], more: 5)
        many.mac = busy; many.more?.permissions = 1
        var step = f(0, 1, [P(id: "a", n: 1, q: 0)]); step.done = 3; step.total = 7
        let four = f(5, 10, [P(id: "a", n: 4, q: 2), P(id: "b", n: 3, q: 1), P(id: "c", n: 2, q: 2), P(id: "d", n: 1, q: 0)])
        var titled = four; titled.more?.rows = [.init(title: "Check the user interface in every language and on every size of screen", state: "ask", at: four.at)]
        let big = f(1234, 9999, [P(id: "a", n: 9000, q: 1000), P(id: "b", n: 900, q: 200), P(id: "c", n: 90, q: 34), P(id: "d", n: 9, q: 0)], more: 400)
        func c(_ id: String, _ n: Int, _ q: Int, _ d: Int?, _ t: Int?, _ c: Double?) -> P { P(id: id, n: n, q: q, d: d, t: t, c: c) }
        let whole = [c("a", 4, 5, 12, 31, 18.4), c("b", 3, 2, 5, 9, 9.1), c("c", 2, 1, nil, nil, 0.4), c("d", 0, 2, 8, 8, 0)]
        func rowsOf(_ n: Int, more: Int = 0) -> WorkFacts { let l = Array(whole.prefix(n)); var g = f(l.reduce(0) { $0 + $1.q }, l.reduce(0) { $0 + $1.n }, l, more: more); g.by?.tap = true; return g }
        var wide = f(9999, 9999, whole.map { c($0.id, 9999, 9999, 9998, 9999, 100) }, more: 9999); wide.mac = busy
        var named = rowsOf(1); named.needsYou = 0; named.more?.questions = nil; named.by?.list[0].q = 0
        named.more?.rows = (0..<3).map { .init(title: "Check the user interface in every language and on every size of screen \($0)", state: "work", done: 120, total: 999, c: 100) }
        var asked = rowsOf(4, more: 4); asked.more?.rows = titled.more?.rows
        return ([four, f(0, 6, [P(id: "a", n: 4, q: 0), P(id: "b", n: 2, q: 0)]), many, step, f(2, 0, [P(id: "a", n: 0, q: 1), P(id: "", n: 0, q: 1)]), titled, big],
                [rowsOf(1), rowsOf(2), rowsOf(3), rowsOf(4), rowsOf(4, more: 4), wide, named, asked])
    }
    /// Everything at its widest on the computer's line.
    static let busy = WorkFacts.Mac(battery: .init(percent: 12, pluggedIn: false), cpu: 100)
    static func with(_ mac: WorkFacts.Mac?, _ f: WorkFacts) -> WorkFacts { var f = f; f.mac = mac; return f }
    /// The taller card: one agent, a few, many, with and without titles.
    static func rich(titles: Bool, now: Date = Date()) -> [WorkFacts] {
        let ms = now.timeIntervalSince1970 * 1000, min = 60_000.0
        func facts(_ asks: Int, _ working: Int, _ ready: Int, _ more: WorkFacts.More, done: Int? = nil, total: Int? = nil) -> WorkFacts {
            var f = WorkFacts(needsYou: asks, working: working, ready: ready, at: ms - 0.3 * min, until: ms + 9 * min,
                              since: working > 0 ? ms - 134 * min : nil, finishedAt: asks + working == 0 ? ms - 6 * min : nil, done: done, total: total, more: more)
            if !titles { f.more?.rows = nil }
            return f
        }
        return [
            facts(0, 1, 0, .init(projects: 1, longest: ms - 134 * min, last: ms - 21 * min, rows: [
                .init(title: "Prepare the calendar for the next exhibition", state: "work", at: ms - 134 * min, done: 3, total: 7),
                .init(title: "Check the opening hours", state: "done", at: ms - 21 * min)]), done: 3, total: 7),
            facts(0, 5, 2, .init(projects: 2, longest: ms - 134 * min, last: ms - 4 * min, rows: [
                .init(title: "Prepare the calendar for the next exhibition", state: "work", at: ms - 134 * min, done: 3, total: 7),
                .init(title: "Translate the audio guide", state: "work", at: ms - 48 * min),
                .init(title: "New ticket page", state: "work", at: ms - 12 * min, done: 1, total: 4)])),
            facts(2, 17, 6, .init(projects: 5, questions: 1, permissions: 1, asked: ms - 9 * min, longest: ms - 134 * min, last: ms - 4 * min, rows: [
                .init(title: "Check the user interface in every language and on every size of screen", state: "ask", at: ms - 9 * min),
                .init(title: "Which photo goes on the poster?", state: "ask", at: ms - 2 * min),
                .init(title: "Prepare the calendar for the next exhibition", state: "work", at: ms - 134 * min, done: 3, total: 7)])),
            facts(0, 0, 4, .init(projects: 0, last: ms - 6 * min, rows: [.init(title: "New ticket page", state: "done", at: ms - 6 * min)])),
            // Few work, others wait elsewhere: the Mac counts one project at work.
            facts(3, 1, 2, .init(projects: 1, questions: 2, permissions: 1, asked: ms - 9 * min, longest: ms - 48 * min, last: ms - 4 * min, rows: [
                .init(title: "Which photo goes on the poster?", state: "ask", at: ms - 9 * min),
                .init(title: "Two dates for the opening", state: "ask", at: ms - 5 * min),
                .init(title: "New ticket page", state: "ask", at: ms - 2 * min)])),
            facts(0, 1, 2, .init(projects: 1, longest: ms - 134 * min, last: ms - 21 * min, rows: [
                .init(title: "Prepare the calendar for the next exhibition", state: "work", at: ms - 134 * min, done: 0, total: 7)]), done: 0, total: 7),
        ]
    }
}

/// iOS may cut a Live Activity off above 160 points (Displaying live data with Live Activities), without a word.
@MainActor
final class WorkCardTests: XCTestCase {
    private func size(_ v: some View, _ size: DynamicTypeSize, dark: Bool = true) throws -> CGSize {
        let r = ImageRenderer(content: v.dynamicTypeSize(size).environment(\.colorScheme, dark ? .dark : .light))
        r.scale = 3 // as the iPhones have it; at 1 every line is rounded up
        return try XCTUnwrap(r.uiImage).size
    }
    private var all: [WorkFacts] {
        WorkSamples.conductors() + WorkSamples.projects() + WorkSamples.states().map(\.1) + [false, true].flatMap { t in [nil, WorkSamples.macs[2], WorkSamples.busy].flatMap { m in
            (WorkSamples.rich(titles: t) + WorkSamples.rest()).map { WorkSamples.with(m, $0) } } }
    }
    func testNothingIsCutOff() throws {
        var tallest: CGFloat = 0
        for text in DynamicTypeSize.allCases {
            for (i, f) in all.enumerated() {
                let g = WorkGlance(f, machineId: "m", stale: false, now: Date())
                for width in [320.0, 343, 371, 408] { // narrower than any iPhone: wider digits or an AM/PM clock
                    let h = try size(WorkActivityView(glance: g).frame(width: width), text).height
                    XCTAssertLessThanOrEqual(h, 156, "sample \(i), \(g.headline), \(text), \(width) wide")
                    tallest = max(tallest, h)
                }
                // The open Island: its top row takes up to 46 of the 160.
                XCTAssertLessThanOrEqual(try size(WorkIsland(glance: g).frame(width: 340), text).height, 110, "\(g.headline), \(text)")
            }
        }
        XCTAssertGreaterThan(tallest, 120, "The room is there to be used")
    }
    /// Each Conductor's own numbers, and only those that are known and true now.
    func testEachConductorsRow() throws {
        let now = Date(), all = WorkSamples.conductors(now: now)
        func card(_ f: WorkFacts, _ at: Date = now, projects: Bool = true) -> WorkGlance { WorkGlance(f, machineId: "m", stale: false, now: at, projects: projects) }
        let eight = card(all[4]), plan = try XCTUnwrap(WorkConductors.plan(eight, rows: 3))
        XCTAssertEqual(plan.rows.map(\.id), ["a", "b", "c"]); XCTAssertEqual(plan.more, 5); XCTAssertFalse(plan.roomy)
        XCTAssertEqual(try XCTUnwrap(WorkConductors.plan(card(all[1]), rows: 3)).roomy, true)
        XCTAssertTrue(eight.told.contains("4 agents 5 waiting for you 12 of 31 steps CPU 18 percent"), eight.told)
        XCTAssertNil(plan.rows[2].steps, "No list, no steps made up")
        XCTAssertEqual(["<1%", "0%", "18%", "100%"], [0.4, 0, 18.4, 99.6].map(WorkFacts.percentWords))
        // As the Mac's own number: never an old one as if it were now.
        let later = card(all[4], now.addingTimeInterval(WorkGlance.cpuGood + 60))
        XCTAssertNil(later.cpu); XCTAssertTrue(later.conductors.allSatisfy { $0.c == nil })
        let quiet = all[6].withoutComputer
        XCTAssertNil(quiet.mac); XCTAssertNil(quiet.by?.list[0].c); XCTAssertNil(quiet.more?.rows?[0].c)
        // Switched off: no name, no row. Titles off: no session.
        XCTAssertNil(WorkConductors.plan(card(all[4], projects: false), rows: 3))
        XCTAssertEqual(card(all[6]).sessions.count, 3); XCTAssertEqual(card(all[6].untitled).sessions, [])
        // What cannot be true.
        var bad = all[0]; bad.by?.list = [.init(id: "a", n: 1, q: 0, d: 9, t: 4, c: .infinity), .init(id: "b", n: 1, q: 0, d: 1, t: 2, c: -5)]
        XCTAssertNil(card(bad).conductors[0].steps); XCTAssertNil(card(bad).conductors[0].c); XCTAssertEqual(card(bad).conductors[1].c, 0)
    }
    /// xxLarge is an ordinary text size: steps and CPU stay, down to one line at the largest.
    func testLargerTextKeepsStepsAndCpu() throws {
        let all = WorkSamples.conductors()
        func card(_ f: WorkFacts) -> WorkGlance { WorkGlance(f, machineId: "m", stale: false, now: Date()) }
        for size in [DynamicTypeSize.xLarge, .xxLarge, .xxxLarge] {
            XCTAssertEqual(WorkConductors.plan(card(all[4]), rows: CardType(size).rows)?.rows.count, 2, "\(size)")
            // With a question's title over them there is one line less.
            XCTAssertEqual(WorkConductors.plan(card(all[7]), rows: CardType(size).rows - 1)?.rows.count, 1, "\(size)")
        }
        XCTAssertEqual(CardType(.accessibility1).rows, 0)
        XCTAssertEqual(WorkFirstConductor.of(card(all[4]))?.id, "a")
        XCTAssertNil(WorkFirstConductor.of(card(WorkSamples.projects()[0])), "A Mac that knows neither number: the icons stay")
    }
    /// What VoiceOver says is what the card shows.
    func testVoiceOverSaysTheSamePercent() {
        XCTAssertEqual([0.4, 0, 18.4, 99.6, 0.94, 0.95].map(WorkFacts.percentSpoken),
                       ["less than 1 percent", "0 percent", "18 percent", "100 percent", "less than 1 percent", "1 percent"])
        let g = WorkGlance(WorkSamples.conductors()[2], machineId: "m", stale: false, now: Date())
        XCTAssertTrue(g.told.contains("CPU less than 1 percent"), g.told); XCTAssertFalse(g.told.contains("CPU 0 percent"), g.told)
    }
    /// The list takes the place of an open question, which is neither answered nor forgotten.
    func testARowClosesTheAnswerSheetAndKeepsWhatWasTyped() throws {
        let app = AppState(machines: [.init(id: "m", name: "Mac", relay: "wss://example.invalid", deviceId: "d", secret: Data(count: 32), token: "t", pairedAt: Date())])
        XCTAssertTrue(app.openSummaryURL(URL(string: "superagent://summary?machine=m&open=needs")!)); XCTAssertNotNil(app.summaryRequest)
        let one = TypedAnswers.key("m", "q:c@1#Which?|A|B")
        TypedAnswers.keep("Neither, the blue one", for: one)
        XCTAssertTrue(app.openSummaryURL(URL(string: "superagent://summary?machine=m&project=b&open=sessions")!))
        XCTAssertNil(app.summaryRequest); XCTAssertEqual(app.workSessions?.project, "b")
        XCTAssertEqual(TypedAnswers.of(one), "Neither, the blue one")
        // Only for that question, as it was asked then, on that Mac.
        XCTAssertEqual(TypedAnswers.of(TypedAnswers.key("m", "q:c@2#Which?|A|B")), ""); XCTAssertEqual(TypedAnswers.of(TypedAnswers.key("n", "q:c@1#Which?|A|B")), "")
        TypedAnswers.keep("  ", for: one); XCTAssertEqual(TypedAnswers.of(one), "")
        TypedAnswers.keep("x", for: one); TypedAnswers.forget(machine: "m"); XCTAssertEqual(TypedAnswers.of(one), "")
    }
    /// A row opens its sessions; what waits keeps its own way; an older Mac has no such list.
    func testWhereARowLeads() throws {
        let all = WorkSamples.conductors(), g = WorkGlance(all[2], machineId: "m", stale: false, now: Date())
        let row = try XCTUnwrap(SummaryRoute(try XCTUnwrap(g.row(g.conductors[1]))))
        XCTAssertTrue(row.sessions); XCTAssertEqual([row.machineId, row.projectId], ["m", "b"]); XCTAssertFalse(row.everything); XCTAssertNil(row.chatId)
        XCTAssertEqual(SummaryRoute(g.url)?.everything, true)
        var calm = all[2]; calm.needsYou = 0
        XCTAssertEqual(SummaryRoute(WorkGlance(calm, machineId: "m", stale: false, now: Date()).url)?.sessions, true)
        var older = all[2]; older.by?.tap = nil
        XCTAssertNil(WorkGlance(older, machineId: "m", stale: false, now: Date()).row(g.conductors[1]))
        let app = AppState(machines: [.init(id: "m", name: "Mac", relay: "wss://example.invalid", deviceId: "d", secret: Data(count: 32), token: "t", pairedAt: Date())])
        XCTAssertTrue(app.openSummaryURL(try XCTUnwrap(g.row(g.conductors[1]))))
        XCTAssertEqual(app.workSessions, .init(machineId: "m", project: "b")); XCTAssertNil(app.summaryRequest); XCTAssertNil(app.openChatId)
    }
    /// Every session, in the card's order, and what the Mac does not know is not there.
    func testTheListOfSessions() throws {
        let s = WorkSessions.sample(), g = s.groups
        XCTAssertEqual(g.map(\.id), ["w1", "w2", ""]); XCTAssertEqual(g.reduce(0) { $0 + $1.sessions.count }, s.sessions.count)
        XCTAssertEqual(g[0].sessions.first?.asks, true); XCTAssertEqual(g[0].sessions.dropFirst().first?.chat, "s1")
        for one in g { XCTAssertEqual(one.sessions.compactMap(\.c).reduce(0, +), one.project.c ?? 0, accuracy: 0.05, "\(one.id) adds up") }
        XCTAssertEqual(g[0].sessions.compactMap(\.done).reduce(0, +), g[0].project.d)
        let wire = #"{"at":1,"needsYou":0,"working":1,"projects":[{"id":"p","n":1,"q":0}],"sessions":[{"chat":"c","project":"p","title":"T","state":"later","done":5,"total":3}]}"#
        let one = try JSONDecoder().decode(WorkSessions.self, from: Data(wire.utf8)).groups[0].sessions[0]
        XCTAssertNil(one.steps); XCTAssertNil(one.c); XCTAssertFalse(one.asks)
        guard let dir = ProcessInfo.processInfo.environment["SHOTS_DIR"] else { return }
        CardProject.samples = ["w1": ("Storefront", nil), "w2": ("Atlas", nil)]
        for dark in [true, false] {
            for (name, old, size) in [("list", false, DynamicTypeSize.large), ("list-old", true, .large), ("list-largest", false, .accessibility2)] {
                let v = WorkSessionsList(now: s, old: old, heard: Date().addingTimeInterval(-40), connected: !old, name: { CardProject.name($0) ?? "A project" })
                    .padding(16).frame(width: 402).background(Theme.content).dynamicTypeSize(size).environment(\.colorScheme, dark ? .dark : .light)
                let r = ImageRenderer(content: v); r.scale = 3
                var image: UIImage?
                UITraitCollection(userInterfaceStyle: dark ? .dark : .light).performAsCurrent { image = r.uiImage }
                try XCTUnwrap(image?.pngData()).write(to: URL(fileURLWithPath: "\(dir)/\(name)-\(dark ? "dark" : "light").png"))
            }
        }
    }
    /// A picture that was not kept is never an empty square, and a card needs no name to be drawn.
    func testAProjectThisPhoneDoesNotKnowIsDrawnToo() throws {
        let g = WorkGlance(WorkSamples.projects()[0], machineId: "m", stale: false, now: Date())
        XCTAssertNil(CardProject.name("a")); XCTAssertNil(CardProject.picture("a", side: 36))
        XCTAssertTrue(g.told.contains("A project 4 agents 2 waiting for you"), g.told)
        XCTAssertGreaterThan(try size(WorkActivityView(glance: g).frame(width: 371), .large).height, 120)
    }
}
