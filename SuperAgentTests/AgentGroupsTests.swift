import XCTest
@testable import SuperAgent

/// Custom groups in the agents list (Mac level 11, `shared/agent-groups.ts`): the same order as the Mac's
/// `orderAgents(…, groups)`: Needs you first even when grouped, then each group oldest first (state order
/// inside, then the newest activity), then the other agents; Closed only under its filter.
final class AgentGroupsTests: XCTestCase {
    private let list: [WireConductorSession] = [
        WireConductorSession(chatId: "w1", title: "w1", ticket: nil, summary: "", status: "working", updatedAt: 995),
        WireConductorSession(chatId: "w2", title: "w2", ticket: nil, summary: "", status: "working", updatedAt: 999),
        WireConductorSession(chatId: "n1", title: "n1", ticket: nil, summary: "", status: "needs-you", updatedAt: 991),
        WireConductorSession(chatId: "d1", title: "d1", ticket: nil, summary: "", status: "idle", updatedAt: 998),
        WireConductorSession(chatId: "wt1", title: "wt1", ticket: nil, summary: "", status: "idle", updatedAt: 997),
        WireConductorSession(chatId: "wt2", title: "wt2", ticket: nil, summary: "", status: "idle", updatedAt: 996),
        WireConductorSession(chatId: "c1", title: "c1", ticket: nil, summary: "", status: "closed", updatedAt: 1000),
    ]
    private let groups = [
        WireAgentGroup(id: "apple", name: "Waiting on Apple", icon: "release", by: "conductor", at: 1, members: ["wt2", "d1", "n1", "w1"]),
        WireAgentGroup(id: "beta", name: "Beta", by: "person", at: 2, members: ["wt1"]),
    ]

    func testNeedsYouThenGroupsThenTheRest() {
        XCTAssertEqual(orderAgents(list, filter: .active, groups: groups).map(\.chatId), ["n1", "w1", "d1", "wt2", "wt1", "w2"])
        XCTAssertEqual(agentSection(list[2], groups: groups), .needs)
        XCTAssertEqual(agentSection(list[0], groups: groups), .group("apple"))
        XCTAssertEqual(agentSection(list[1], groups: groups), .rest)
    }

    func testStoppedAgentsFormTheirOwnSectionAfterTheRest() {
        var stopped = WireConductorSession(chatId: "s1", title: "s1", ticket: nil, summary: "", status: "idle", updatedAt: 2000)
        stopped.state = "idle"
        var waiting = WireConductorSession(chatId: "wa", title: "wa", ticket: nil, summary: "", status: "idle", updatedAt: 1)
        waiting.state = "waiting"
        var done = WireConductorSession(chatId: "dn", title: "dn", ticket: nil, summary: "", status: "idle", updatedAt: 2)
        done.state = "done"
        let all = [stopped, waiting, done]
        // Stopped is newest but sits last, in a section of its own; Waiting and Done stay in the rest.
        XCTAssertEqual(orderAgents(all, filter: .active).map(\.chatId), ["dn", "wa", "s1"])
        XCTAssertEqual(agentSection(stopped, groups: []), .stopped)
        XCTAssertEqual(agentSection(waiting, groups: []), .rest)
        XCTAssertEqual(agentSection(done, groups: []), .rest)
        // A custom group still holds its member, whatever its state.
        XCTAssertEqual(agentSection(stopped, groups: [WireAgentGroup(id: "g", name: "G", by: "person", at: 1, members: ["s1"])]), .group("g"))
    }

    func testOverviewCountsStoppedApartFromWaiting() {
        let row = WireConductorOverview(workspaceId: "w", name: "mff", mainChatId: "m", total: 19, needsYou: 2, working: 0, waiting: 0, ready: 5, idle: 7, done: 10)
        let parts = ConductorSidebarRow.parts(row)
        XCTAssertEqual(parts.map(\.label), ["2 need you", "5 to check", "10 done", "7 stopped"])
    }

    /// The Mac's `leadLine`: one alone reads as the state itself, more as a count, the rest after it.
    func testSidebarLeadLineReadsLikeTheMac() {
        var row = WireConductorOverview(workspaceId: "w", name: "x", mainChatId: "m", total: 9, needsYou: 1, working: 1, waiting: 5, idle: 0, done: 2)
        XCTAssertEqual(ConductorSidebarRow.leadLine(row).parts, ["Needs you", "1 working", "5 waiting", "2 done"])
        XCTAssertTrue(ConductorSidebarRow.leadLine(row).ask)
        row.needsYou = 0; row.working = 3
        XCTAssertEqual(ConductorSidebarRow.leadLine(row).parts.first, "3 working")
        XCTAssertFalse(ConductorSidebarRow.leadLine(row).ask)
        row.working = 1; row.later = 2
        XCTAssertEqual(ConductorSidebarRow.leadLine(row).parts, ["Working", "2 later", "5 waiting", "2 done"])
        let empty = WireConductorOverview(workspaceId: "w", name: "x", mainChatId: "m", total: 0, needsYou: 0, working: 0, waiting: 0, idle: 0, done: 0)
        XCTAssertEqual(ConductorSidebarRow.leadLine(empty).parts, ["No agents"])
    }

    /// The Mac's `stripFit` with its own numbers (cell 20, step 16, plus 32, max 8).
    func testAgentStackFitsLikeTheMac() {
        let f = { (count: Int, width: CGFloat) in AgentStack.fit(count: count, width: width, cell: 20, step: 16, plus: 32, max: 8) }
        XCTAssertEqual(f(0, 200), 0)
        XCTAssertEqual(f(3, 200), 3)
        XCTAssertEqual(f(8, 132), 8)          // 20 + 7 × 16 = 132
        XCTAssertEqual(f(20, 200), 8)         // capped, "+12" after
        XCTAssertEqual(f(20, 100), 4)         // 4 × 16 + 32 = 96
        XCTAssertEqual(f(5, 10), 1)           // always at least one
    }

    func testDecodesTheOverviewAgents() throws {
        let json = #"{"workspaceId":"w","name":"wepush","mainChatId":"m","total":2,"needsYou":1,"working":1,"later":0,"agents":[{"chatId":"a","title":"Fix login","ticket":3,"key":"WD-1","state":"needs-you","icon":"bug"},{"chatId":"b","title":"Ship","ticket":null,"state":"idle"}]}"#
        let o = try JSONDecoder().decode(WireConductorOverview.self, from: Data(json.utf8))
        XCTAssertEqual(o.agents?.map(\.chatId), ["a", "b"])
        XCTAssertEqual(o.agents?.first?.topic, .bug)
        XCTAssertEqual(o.agents?.last?.stateWord, "Stopped")
    }

    func testNoGroupsKeepsTheOrder() {
        XCTAssertEqual(orderAgents(list, filter: .active).map(\.chatId), ["n1", "w2", "w1", "d1", "wt1", "wt2"])
    }

    func testClosedAndSearch() {
        XCTAssertEqual(orderAgents(list, filter: .closed, groups: groups).map(\.chatId), ["c1"])
        XCTAssertEqual(orderAgents(list, filter: .active, query: "w2", groups: groups).first?.chatId, "w2")
    }

    func testDecodesTheMacsGroups() throws {
        let json = #"{"chatId":"cm","routing":"auto","sessions":[{"chatId":"a","title":"A","ticket":101,"summary":"","status":"idle","updatedAt":1,"group":"g1"}],"groups":[{"id":"g1","name":"iPhone","by":"person","at":5,"members":["a"]}]}"#
        let st = try JSONDecoder().decode(WireConductorState.self, from: Data(json.utf8))
        XCTAssertEqual(st.groups?.first?.name, "iPhone")
        XCTAssertEqual(agentSection(st.sessions[0], groups: st.groups ?? []), .group("g1"))
        XCTAssertTrue(st.groups?.first?.byPerson == true)
    }
}
