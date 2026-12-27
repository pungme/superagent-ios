import XCTest
@testable import SuperAgent

/// Today groups the Mac's agents like the desktop's `shared/today-agents.test.ts`: what needs you, what is
/// moving, what landed today.
final class TodayAgentsTests: XCTestCase {
    /// Midday, so "done 0.2 h ago" is today whatever time the suite runs (it failed just after midnight).
    private let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    private func s(_ n: Int, _ state: String, ago: Double = 0.01, title: String? = nil) -> WireConductorSession {
        let status = state == "working" ? "working" : state == "needs-you" ? "needs-you" : state == "closed" ? "closed" : "idle"
        var x = WireConductorSession(chatId: "c\(n)", title: title ?? "Agent \(n)", ticket: 100 + n, summary: "", status: status,
                                     updatedAt: now.timeIntervalSince1970 * 1000 - ago * 3_600_000 - Double(n) * 60_000)
        x.state = state
        return x
    }
    private func one(_ sessions: [WireConductorSession]) -> [TodayAgents.Project] {
        [.init(workspaceId: "w", name: "wepush", mainChatId: "m", sessions: sessions)]
    }

    func testSortsIntoNeedsYouMovingAndLanded() {
        let t = TodayAgents.build(one([
            s(1, "needs-you"), s(2, "ready"), s(3, "working"), s(4, "waiting"), s(5, "later"),
            s(6, "done", ago: 0.2), s(7, "done", ago: 30), s(8, "idle"), s(9, "closed"),
        ]), now: now)
        XCTAssertEqual(t.needsYou.map(\.id), ["c1"])
        XCTAssertEqual(t.ready.map(\.id), ["c2"])
        XCTAssertEqual(t.moving.map(\.id), ["c3", "c5", "c4"])
        XCTAssertEqual(t.landed.map(\.id), ["c6"])
        XCTAssertEqual(t.stopped, 1)
        XCTAssertEqual(t.working, 1)
        XCTAssertEqual(t.waiting, 1)
    }

    func testAReviewerThatIsDoneDidNotLand() {
        let t = TodayAgents.build(one([s(1, "done", title: "Review: Today view")]), now: now)
        XCTAssertTrue(t.landed.isEmpty)
    }

    func testHeadlineNamesOnlyWhatIsNotZero() {
        let t = TodayAgents.build(one([s(1, "needs-you"), s(2, "needs-you"), s(3, "working")]), now: now)
        XCTAssertEqual(t.headline, "2 need you · 1 working")
        XCTAssertEqual(TodayAgents.build(one([]), now: now).headline, "")
        // The page drops whole counts from the end where the line is short of room: loudest first, never cut inside one.
        XCTAssertEqual(t.headlineParts, ["2 need you", "1 working"])
    }

    func testTheQuestionLeadsANeedsYouLine() {
        var a = s(1, "needs-you")
        a.ask = .init(question: "Ship it?", multiple: false, options: [.init(label: "Yes"), .init(label: "No")], fromText: nil)
        XCTAssertEqual(a.attentionLine, "Ship it?")
    }
}
