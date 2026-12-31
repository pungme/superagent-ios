import SwiftUI
import XCTest
@testable import SuperAgent

/// Invented agents, shaped like real days.
enum WorkSamples {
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
        ]
    }
}

/// iOS may cut a Live Activity off above 160 points (Displaying live data with Live Activities), without a word.
@MainActor
final class WorkCardTests: XCTestCase {
    private func height(_ v: some View, _ size: DynamicTypeSize) throws -> CGFloat {
        let r = ImageRenderer(content: v.dynamicTypeSize(size).environment(\.colorScheme, .dark))
        return try XCTUnwrap(r.uiImage).size.height
    }
    func testNothingIsCutOff() throws {
        var tallest: CGFloat = 0
        for size in DynamicTypeSize.allCases {
            for titles in [false, true] {
                for (i, f) in WorkSamples.rich(titles: titles).enumerated() {
                    let g = WorkGlance(f, machineId: "m", stale: false, now: Date())
                    for width in [343.0, 371, 408] {
                        let h = try height(WorkActivityView(glance: g).frame(width: width), size)
                        XCTAssertLessThanOrEqual(h, 160, "sample \(i), titles \(titles), \(size), \(width) wide")
                        tallest = max(tallest, h)
                    }
                }
            }
        }
        XCTAssertGreaterThan(tallest, 140, "The room is there to be used")
    }
}
