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
    static func projects(now: Date = Date()) -> [WorkFacts] {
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
        return [four, f(0, 6, [P(id: "a", n: 4, q: 0), P(id: "b", n: 2, q: 0)]), many, step, f(2, 0, [P(id: "a", n: 0, q: 1), P(id: "", n: 0, q: 1)]), titled, big]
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
        WorkSamples.projects() + WorkSamples.states().map(\.1) + [false, true].flatMap { t in [nil, WorkSamples.macs[2], WorkSamples.busy].flatMap { m in
            (WorkSamples.rich(titles: t) + WorkSamples.rest()).map { WorkSamples.with(m, $0) } } }
    }
    func testNothingIsCutOff() throws {
        var tallest: CGFloat = 0
        for text in DynamicTypeSize.allCases {
            for (i, f) in all.enumerated() {
                let g = WorkGlance(f, machineId: "m", stale: false, now: Date())
                for width in [320.0, 343, 371, 408] { // narrower than any iPhone: wider digits or an AM/PM clock
                    let h = try size(WorkActivityView(glance: g).frame(width: width), text).height
                    XCTAssertLessThanOrEqual(h, 160, "sample \(i), \(g.headline), \(text), \(width) wide")
                    tallest = max(tallest, h)
                }
                // The open Island: its top row takes up to 46 of the 160.
                XCTAssertLessThanOrEqual(try size(WorkIsland(glance: g).frame(width: 340), text).height, 110, "\(g.headline), \(text)")
            }
        }
        XCTAssertGreaterThan(tallest, 120, "The room is there to be used")
    }
    /// A picture that was not kept is never an empty square, and a card needs no name to be drawn.
    func testAProjectThisPhoneDoesNotKnowIsDrawnToo() throws {
        let g = WorkGlance(WorkSamples.projects()[0], machineId: "m", stale: false, now: Date())
        XCTAssertNil(CardProject.name("a")); XCTAssertNil(CardProject.picture("a", side: 36))
        XCTAssertTrue(g.told.contains("A project 4 agents 2 waiting for you"), g.told)
        XCTAssertGreaterThan(try size(WorkActivityView(glance: g).frame(width: 371), .large).height, 120)
    }
}
