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
    private func height(_ v: some View, _ size: DynamicTypeSize) throws -> CGFloat {
        let r = ImageRenderer(content: v.dynamicTypeSize(size).environment(\.colorScheme, .dark))
        r.scale = 3 // as the iPhones have it; at 1 every line is rounded up
        return try XCTUnwrap(r.uiImage).size.height
    }
    /// The rule itself: fonts measure differently from one iOS to the next (155 points on one simulator, 172 on another).
    func testNoLineUnderFiguresOnTheirOwnLine() {
        var clocks = 0
        for f in WorkSamples.rich(titles: false) + WorkSamples.rich(titles: true) {
            let g = WorkGlance(f, machineId: "m", stale: false, now: Date())
            for size in DynamicTypeSize.allCases where size > .xxLarge && g.timer != nil && !g.figures.isEmpty {
                clocks += 1
                XCTAssertTrue(WorkSummary.lines(g, size, island: false).isEmpty, "\(g.headline), \(size)")
            }
            XCTAssertEqual(WorkSummary.lines(g, .large, island: false), g.lines, "Untouched at the usual size")
        }
        XCTAssertGreaterThan(clocks, 0)
    }
    /// The open Island cannot be drawn in a test. With the computer's line it is never taller than without.
    func testTheIslandIsNotTallerWithTheComputer() throws {
        for size in DynamicTypeSize.allCases {
            for f in WorkSamples.rich(titles: false) + WorkSamples.rich(titles: true) where f.needsYou + f.working > 0 {
                let h = try [nil, WorkSamples.macs[2], WorkSamples.busy].map { mac in
                    let g = WorkGlance(WorkSamples.with(mac, f), machineId: "m", stale: false, now: Date()), look = CardLook(dark: true)
                    return try height(VStack(alignment: .leading, spacing: 7) { WorkRow(glance: g, look: look, island: true); WorkSummary(glance: g, look: look, island: true) }.frame(width: 340), size)
                }
                XCTAssertLessThanOrEqual(h[1], h[0] + 0.5, "\(size), \(f.working) working")
                XCTAssertLessThanOrEqual(h[2], h[1] + 0.5, "With the CPU: \(size), \(f.working) working")
            }
        }
    }
    func testNothingIsCutOff() throws {
        var tallest: CGFloat = 0
        for size in DynamicTypeSize.allCases {
            for (titles, mac) in [(false, nil), (true, nil), (false, WorkSamples.macs[2]), (true, WorkSamples.macs[2]), (false, WorkSamples.busy)] {
                var older = WorkSamples.rich(titles: titles)[2]
                older.more = nil
                var away = older
                away.away = true
                var seen = older
                seen.until = 0
                for (i, f) in (WorkSamples.rich(titles: titles) + [older, away, seen] + WorkSamples.rest()).enumerated() {
                    let g = WorkGlance(WorkSamples.with(mac, f), machineId: "m", stale: false, now: Date())
                    for width in [320.0, 330, 343, 371, 408] { // narrower than any iPhone: wider digits or an AM/PM clock wrap there as well
                        let h = try height(WorkActivityView(glance: g).frame(width: width), size)
                        XCTAssertLessThanOrEqual(h, 160, "sample \(i), titles \(titles), Mac \(mac != nil), \(size), \(width) wide")
                        tallest = max(tallest, h)
                    }
                }
            }
        }
        XCTAssertGreaterThan(tallest, 140, "The room is there to be used")
    }
}
