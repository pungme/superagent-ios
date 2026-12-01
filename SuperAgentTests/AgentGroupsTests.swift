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
