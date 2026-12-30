import XCTest
@testable import SuperAgent

final class CompanionSummaryBuilderTests: XCTestCase {
    private func session(_ state: String) -> WireConductorSession {
        var s = WireConductorSession(chatId: "invented-chat", title: "A made-up task", ticket: 17,
            summary: "PRIVATE SUMMARY", status: state == "working" || state == "needs-you" ? state : "idle", updatedAt: 1_800_000_000_000)
        s.state = state
        s.preview = "PRIVATE MESSAGE"
        return s
    }
    func testNeverCopiesApprovalCommandOrQuestionIntoSummary() throws {
        var s = session("needs-you")
        s.approval = .init(requestId: "fake-request", preview: "SECRET COMMAND", line: "SECRET KEY NAME")
        s.ask = .init(question: "PRIVATE QUESTION", multiple: false, options: [], fromText: nil)
        let item = try XCTUnwrap(CompanionSummaryBuilder.item(s, projectId: "fake-project"))
        let json = String(decoding: try JSONEncoder().encode(item), as: UTF8.self)
        for forbidden in ["SECRET", "PRIVATE", "preview", "summary", "command"] { XCTAssertFalse(json.contains(forbidden)) }
        XCTAssertNil(item.question)
        XCTAssertEqual(item.requestId, "fake-request")
    }
    func testStoppedNeverBecomesFinished() {
        XCTAssertNil(CompanionSummaryBuilder.item(session("idle"), projectId: "p"))
        XCTAssertEqual(CompanionSummaryBuilder.item(session("done"), projectId: "p")?.state, .done)
        XCTAssertEqual(CompanionSummaryBuilder.item(session("ready"), projectId: "p")?.state, .ready)
    }
    func testProgressRequiresExactValidSteps() {
        var s = session("working")
        s.progress = .init(pct: 40, approx: true)
        XCTAssertNil(CompanionSummaryBuilder.item(s, projectId: "p")?.totalSteps)
        s.progress?.done = 3; s.progress?.total = 7
        XCTAssertEqual(CompanionSummaryBuilder.item(s, projectId: "p")?.completedSteps, 3)
        s.progress?.done = 8
        XCTAssertNil(CompanionSummaryBuilder.item(s, projectId: "p")?.totalSteps)
    }
}
