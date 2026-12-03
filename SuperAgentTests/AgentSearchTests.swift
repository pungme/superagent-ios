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

    // MARK: Fuzzy words (2026-12-03, "Make it fuzzy"): the Mac's fixture, every case.

    private final class Marker {}
    private struct Fixture: Decodable {
        struct Agent: Decodable { var chatId: String; var ticket: Int; var title: String; var summary: String; var branch: String? }
        struct Case: Decodable {
            var query: String
            var first: String?
            var order: [String]?
            var includes: [String]?
            var excludes: [String]?
            var none: Bool?
        }
        var agents: [Agent]
        var cases: [Case]
    }

    func testTheSharedFixture() throws {
        let url = try XCTUnwrap(Bundle(for: Marker.self).url(forResource: "agent-search", withExtension: "json"))
        let f = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
        let agents = f.agents.map { a -> WireConductorSession in
            var s = WireConductorSession(chatId: a.chatId, title: a.title, ticket: a.ticket, summary: a.summary, status: "idle", updatedAt: Double(1000 + a.ticket))
            s.branch = a.branch
            return s
        }
        XCTAssertGreaterThan(f.cases.count, 20)
        for c in f.cases {
            let got = orderAgents(agents, filter: .active, query: c.query).map(\.chatId)
            if let first = c.first { XCTAssertEqual(got.first, first, c.query) }
            if let order = c.order { XCTAssertEqual(got, order, c.query) }
            if c.none == true { XCTAssertEqual(got, [], c.query) }
            for x in c.includes ?? [] { XCTAssertTrue(got.contains(x), "\(c.query) should find \(x)") }
            for x in c.excludes ?? [] { XCTAssertFalse(got.contains(x), "\(c.query) should not find \(x)") }
        }
    }

    func testTyposAndNegatives() {
        func score(_ q: String, _ title: String) -> Int { AgentFuzzy.score(AgentFuzzy.words(q), [title]) }
        XCTAssertGreaterThan(score("fuzy", "Fuzzy agent search"), 0)
        XCTAssertGreaterThan(score("statstics", "Statistics: project icons"), 0)
        XCTAssertEqual(score("fzy", "Fuzzy"), 0)
        XCTAssertEqual(score("loggen", "login"), 0)
        XCTAssertEqual(score("xogin", "login"), 0)
        for t in ["Webhooks retry", "Push notifications", "Welcome screen", "We publish weekly", "Fix login", "Downpayment flow"] {
            XCTAssertEqual(score("wepush", t), 0, t)
        }
        XCTAssertGreaterThan(score("split", "Split view"), score("split", "Spilt milk"))
        XCTAssertGreaterThan(score("login", "Fix login"), score("login", "Relogin"))
    }

    func testTheIdScoresStayAsTheyWere() {
        XCTAssertEqual(list[1].matchScore("#142"), 4)
        XCTAssertEqual(list[1].matchScore("299"), 3)
        XCTAssertEqual(list[1].matchScore("#14"), 2)
        XCTAssertEqual(list[1].matchScore("latncy"), 1)
        XCTAssertGreaterThan(list[1].searchScore("299"), list[1].searchScore("backend"))
    }

    func testMarksOnlyTheLettersFound() {
        XCTAssertEqual(AgentFuzzy.marked("Cmd-K shows", query: "cmdk"), [0, 1, 2, 4])
        XCTAssertEqual(AgentFuzzy.marked("Fix login", query: "login fix"), [0, 1, 2, 4, 5, 6, 7, 8])
        XCTAssertEqual(AgentFuzzy.marked("Fix login", query: "zzz"), [])
    }

    func testFastOnHundredsOfAgents() {
        let words = ["login", "statistics", "release", "beta", "sidebar", "conductor", "payment", "icons"]
        let many = (0..<400).map { i -> WireConductorSession in
            var s = WireConductorSession(chatId: "c\(i)", title: "\(words[i % 8]) \(words[(i * 3) % 8]) follow-up \(i)", ticket: 100 + i,
                                         summary: String(repeating: "Long report about \(words[(i * 5) % 8]) and the \(words[(i * 7) % 8]) screen. ", count: 3),
                                         status: i % 4 == 0 ? "closed" : "idle", updatedAt: Double(i))
            s.branch = "fix-\(words[i % 8])-\(i)"
            return s
        }
        let t = Date()
        var n = 0
        for q in ["statstics icns", "conductr", "beta94", "wepush"] {
            for k in 1...q.count { _ = orderAgents(many, filter: .active, query: String(q.prefix(k))); n += 1 }
        }
        let per = Date().timeIntervalSince(t) / Double(n)
        XCTAssertLessThan(per, 0.1, "per keystroke on 400 agents")
    }
}
