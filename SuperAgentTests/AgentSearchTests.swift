import XCTest
@testable import SuperAgent

/// Searching agents by number and ticket key (2026-12-01: "i should be able to search by the number"),
/// the same rules and queries as the Mac's `shared/agent-search.test.ts`.
final class AgentSearchTests: XCTestCase {
    private func agent(_ id: String, _ ticket: Int, _ title: String, _ summary: String = "") -> WireConductorSession {
        WireConductorSession(chatId: id, title: title, ticket: ticket, summary: summary, status: "idle", updatedAt: Double(1000 + ticket))
    }
    private lazy var list = [
        agent("xss", 145, "Android XSS fix Play review", "Google Play review of 8.2.16, carries WD-428"),
        agent("latency", 142, "WD-299 Backend latency fix", "A full day of CPU data on Ingenia test"),
        agent("payin", 139, "WD-429 Order payin ownership fix"),
        agent("videos", 121, "WD-255 Reference videos"),
        agent("billing", 119, "WD-375 Billing address per team"),
        agent("down", 103, "Downpayment flow"),
        agent("n299", 299, "Payout export"),
    ]
    private func ids(_ q: String) -> [String] { orderAgents(list, filter: .active, query: q).map(\.chatId) }

    func testByNumberWithOrWithoutHash() {
        XCTAssertEqual(ids("142").first, "latency")
        XCTAssertEqual(ids("#142").first, "latency")
        XCTAssertEqual(ids("#103"), ["down"])
    }

    func testByTicketKeyHoweverTyped() {
        for q in ["WD-299", "wd-299", "wd299", "WD 299", " wd-299 "] { XCTAssertEqual(ids(q).first, "latency", q) }
    }

    func testExactNumberFirstThenKeysNumber() {
        XCTAssertEqual(Array(ids("299").prefix(2)), ["n299", "latency"])
    }

    func testAMentionIsOnlyAWordMatch() {
        XCTAssertEqual(list[0].matchScore("WD-428"), 1)
        XCTAssertEqual(ids("WD-429").first, "payin")
    }

    func testPrefixesAndWords() {
        XCTAssertEqual(Set(ids("#14")), ["latency", "xss"])
        XCTAssertFalse(ids("wd-2").contains("down"))
        XCTAssertEqual(ids("billing"), ["billing"])
        XCTAssertEqual(list[5].matchScore("wd"), 0)
    }

    func testTheIdShownIsTheKeyElseTheNumber() {
        XCTAssertEqual(list[1].ref, "WD-299")
        XCTAssertTrue(list[1].refIsKey)
        XCTAssertEqual(list[5].ref, "#103")
        XCTAssertFalse(list[5].refIsKey)
        var keyed = agent("k", 150, "Backend latency")
        keyed.key = "WD-500"
        XCTAssertEqual(keyed.ref, "WD-500")
        XCTAssertEqual(keyed.matchScore("wd500"), 4)
    }
}
