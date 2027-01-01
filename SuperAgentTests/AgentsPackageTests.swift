import Foundation
import Testing
@testable import SuperAgent

/// Package A: agents from the phone (rows 3, 4, 5, 11, 12, 17, 18).
@MainActor
struct AgentsPackageTests {
    private func agent(_ id: String, _ state: String, status: String = "idle", at: Double = 1, queued: Bool = false) -> WireConductorSession {
        var s = WireConductorSession(chatId: id, title: id, ticket: nil, summary: "", status: status, updatedAt: at)
        s.state = state
        if queued { s.queued = true }
        return s
    }

    private var mixed: [WireConductorSession] {
        [agent("n", "needs-you", status: "needs-you"), agent("w", "working", status: "working"), agent("wa", "waiting"),
         agent("l", "later"), agent("r", "ready"), agent("d", "done"), agent("s", "idle"), agent("c", "closed", status: "closed")]
    }

    @Test func eachFilterHoldsItsOwnState() {
        let want: [AgentFilter: [String]] = [.needs: ["n"], .working: ["w"], .waiting: ["wa"], .later: ["l"], .ready: ["r"],
                                             .done: ["d"], .stopped: ["s"], .closed: ["c"]]
        for (f, ids) in want { #expect(mixed.filter(f.holds).map(\.chatId) == ids, "\(f)") }
        let counts = AgentFilter.counts(mixed)
        #expect(counts[.active] == 7)
        // Every open agent is behind exactly one filter beside All.
        for s in mixed { #expect(AgentFilter.allCases.filter { $0 != .active && $0.holds(s) }.count == 1, "\(s.chatId)") }
    }

    @Test func heldAgentsAreASectionOfTheirOwnAfterNeedsYou() {
        let held = agent("h", "working", status: "working", at: 1, queued: true)
        let all = [agent("w", "working", status: "working", at: 9), held, agent("n", "needs-you", status: "needs-you")]
        #expect(orderAgents(all, filter: .active).map(\.chatId) == ["n", "h", "w"])
        #expect(agentSection(held, groups: []) == .queued)
        #expect(!AgentFilter.stopped.holds(held))
    }

    @Test func anAgentIsOnAUsedUpAccountOnlyUntilTheReset() {
        let now = Date(timeIntervalSince1970: 1_000)
        var s = agent("a", "idle")
        #expect(!s.isOnUsedUpAccount(now: now))
        s.accountLimitedUntil = 1_500_000
        #expect(s.isOnUsedUpAccount(now: now))
        s.accountLimitedUntil = 900_000
        #expect(!s.isOnUsedUpAccount(now: now))
    }

    @Test func anOlderMacsStateStillReads() throws {
        let st = try JSONDecoder().decode(WireConductorState.self, from: Data(#"""
        {"chatId":"m","routing":"auto","sessions":[{"chatId":"a","title":"A","summary":"","status":"idle","updatedAt":1}]}
        """#.utf8))
        #expect(st.mainBehind == nil && st.unlinked == nil)
        #expect(st.sessions[0].queuedWhy == nil && !st.sessions[0].isQueued)
    }

    @Test func theMacsWordsAreReadAsOneLine() {
        #expect(WireMainBehind(branch: "main", remote: "origin/main", behind: 1).words == "main is 1 commit behind origin.")
        #expect(WireMainBehind(branch: "main", remote: "origin/main", behind: 5).words == "main is 5 commits behind origin.")
        #expect(WireAccountMove(moved: [.init(chatId: "a", account: "Work"), .init(chatId: "b", account: "Work")]).words == "2 agents moved to Work.")
        #expect(WireAccountMove(moved: [], why: "No agent here is on a used-up account.").words == "No agent here is on a used-up account.")
        #expect(AgentDetailsView.toolName("mcp__cove-browser__browser_click") == "browser click")
        #expect(AgentDetailsView.toolName("Bash") == "Bash")
    }

    // MARK: Auto-allow

    private func harness(_ level: Int) -> Connection {
        let c = Connection.sidebarHarness()
        c.seedHarnessAgents(level: level)
        return c
    }

    @Test func turningOffIsFreeAndMoreOfItIsAskedFirst() async throws {
        let c = harness(1)
        let before = try await c.autoAllowRules()
        let on = try #require(before.first { $0.on }), off = try #require(before.first { !$0.on })
        let less = try await c.changeAutoAllow(workspaceId: on.workspaceId, on: false, keep: false)
        #expect(less.ask == nil && less.rules.first { $0.id == on.id }?.on == false)
        // More: a card, and nothing changed until it is signed.
        let more = try await c.changeAutoAllow(workspaceId: off.workspaceId, on: true, keep: false)
        #expect(more.ask?.what == "auto-allow")
        #expect(more.rules.first { $0.id == off.id }?.on == false)
        #expect(try await c.autoAllowRules().first { $0.id == off.id }?.on == false)
    }

    @Test func lettingARuleLastIsMoreToo() async throws {
        let c = harness(1)
        let r = try #require(try await c.autoAllowRules().first { $0.on && !$0.keep })
        #expect(try await c.changeAutoAllow(workspaceId: r.workspaceId, on: true, keep: true).ask != nil)
        let k = try #require(try await c.autoAllowRules().first { $0.on && $0.keep })
        #expect(try await c.changeAutoAllow(workspaceId: k.workspaceId, on: true, keep: false).ask == nil)
    }

    @Test func anOlderMacIsNotAskedForAnyOfIt() {
        #expect(harness(0).agentsLevel == 0)
    }
}
