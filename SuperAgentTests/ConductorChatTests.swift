import XCTest
@testable import SuperAgent

final class ConductorChatTests: XCTestCase {
    private func decode(_ extra: String) throws -> WireChat {
        let json = "{\"id\":\"c1\",\"workspaceId\":\"w1\",\"updatedAt\":1,\"live\":false," + extra + "}"
        return try JSONDecoder().decode(WireChat.self, from: Data(json.utf8))
    }

    func testASessionLeadsWithItsNumber() throws {
        let c = try decode("\"title\":\"Fix the header\",\"conductor\":\"session\",\"ticket\":101")
        XCTAssertEqual(c.displayTitle, "Fix the header")
        XCTAssertFalse(c.isClosedSession)
    }

    func testTrackerKeyComesFromTheTitle() {
        let s = WireConductorSession(chatId: "a", title: "WD-284 Fix header wrap", ticket: 101, summary: "", status: "idle", updatedAt: 0)
        XCTAssertEqual(s.trackerKey, "WD-284")
        XCTAssertEqual(s.titleWithoutKey, "Fix header wrap")
        let n = WireConductorSession(chatId: "b", title: "Pricing page", ticket: 102, summary: "", status: "idle", updatedAt: 0)
        XCTAssertNil(n.trackerKey)
        XCTAssertEqual(n.titleWithoutKey, "Pricing page")
    }

    func testAClosedSessionIsHidden() throws {
        let c = try decode("\"title\":\"Old\",\"conductor\":\"session\",\"ticket\":102,\"closed\":true")
        XCTAssertTrue(c.isClosedSession)
    }

    func testMainAndOrdinaryChats() throws {
        let m = try decode("\"title\":null,\"conductor\":\"main\"")
        XCTAssertTrue(m.isConductorMain)
        XCTAssertEqual(m.displayTitle, "Conductor")
        let o = try decode("\"title\":\"Plain\"")
        XCTAssertEqual(o.displayTitle, "Plain")
        XCTAssertFalse(o.isConductorMain || o.isClosedSession)
    }
}

final class ConductorStateDecodeTests: XCTestCase {
    func testTheMacsSessionListDecodes() throws {
        let json = """
        {"chatId":"m","routing":"auto","unlinked":[],"sessions":[
          {"chatId":"a","title":"Fix header","ticket":101,"summary":"","status":"needs-you","updatedAt":1,
           "approval":{"requestId":"r","preview":"Run: make"},"branch":"fix-header","unmerged":2,"files":["a.ts","b.ts"]},
          {"chatId":"b","title":"Pricing","ticket":102,"summary":"Done.","status":"idle","updatedAt":2}]}
        """
        let s = try JSONDecoder().decode(WireConductorState.self, from: Data(json.utf8))
        XCTAssertEqual(s.routing, "auto")
        XCTAssertEqual(s.sessions.count, 2)
        XCTAssertEqual(s.sessions[0].approval?.preview, "Run: make")
        XCTAssertEqual(s.sessions[0].files?.count, 2)
        XCTAssertNil(s.sessions[1].branch)
    }
}

final class ConductorReceiptTests: XCTestCase {
    func testMainsRoutingStandsAsAReceiptNotAStep() {
        let ev: (Int, WireEventData) -> WireEvent = { WireEvent(chatId: "c", seq: $0, ts: Double($0), data: $1) }
        let turns = TurnBuilder.build([
            ev(1, .user(id: "u1", text: "Fix the header", images: [], from: .ios, replyTo: nil)),
            ev(2, .tool(id: "t1", name: "Read", detail: "a.ts", task: nil)),
            ev(3, .tool(id: "t2", name: "mcp__cove-browser__conductor_spawn_session", detail: "Fix the header", task: nil)),
        ])
        XCTAssertEqual(turns.count, 1)
        // The Read folds into steps; the spawn is a row of its own.
        let receipts = turns[0].items.filter {
            if case let .event(e) = $0, case let .tool(_, name, _, _, _, _) = e.data { return ConductorReceipt.of(name) != nil }
            return false
        }
        XCTAssertEqual(receipts.count, 1)
        XCTAssertEqual(ConductorReceipt.of("mcp__cove-browser__conductor_spawn_session")?.word, "New agent")
        XCTAssertNil(ConductorReceipt.of("mcp__cove-browser__browser_navigate"))
    }
}

final class ConductorAgentsTests: XCTestCase {
    private func s(_ title: String, _ status: String, summary: String = "", ticket: Int? = nil, icon: String? = nil, at: Double = 0) -> WireConductorSession {
        WireConductorSession(chatId: title, title: title, ticket: ticket, summary: summary, status: status, updatedAt: at, icon: icon)
    }

    func testAgentsGroupByTheMacsStateAndASummaryIsNeverDone() {
        var done = s("c", "idle", summary: "ok"); done.state = "done"
        var later = s("f", "idle"); later.state = "later"
        var waiting = s("d", "idle", summary: "reported"); waiting.state = "waiting"
        // Stopped (the Mac's idle: no report, nothing it waits on) is its own group below Done, never Waiting.
        var stopped = s("g", "idle", summary: "no status"); stopped.state = "idle"
        let g = groupAgents([s("a", "needs-you"), s("b", "working"), done, waiting, s("e", "closed"), later, stopped])
        XCTAssertEqual(g.map(\.group), [.needsYou, .working, .later, .idle, .done, .stopped, .closed])
        XCTAssertEqual(AgentGroup.stopped.label, "Stopped")
        XCTAssertEqual(groupAgents([s("Fix header", "idle"), s("Pricing", "idle")], query: "pric").flatMap(\.items).map(\.title), ["Pricing"])
        XCTAssertEqual(groupAgents([s("x", "idle", ticket: 107)], query: "#107").count, 1)
    }

    func testCardsListIsOneOrderNeedsYouFirstThenWorkingThenRecency() {
        let all = [s("old idle", "idle", at: 1), s("new idle", "idle", at: 9), s("w", "working", at: 2), s("n", "needs-you", at: 0), s("x", "closed", at: 5)]
        XCTAssertEqual(orderAgents(all, filter: .active).map(\.title), ["n", "w", "new idle", "old idle"])
        XCTAssertEqual(orderAgents(all, filter: .needs).map(\.title), ["n"])
        XCTAssertEqual(orderAgents(all, filter: .closed).map(\.title), ["x"])
        // A search looks through every agent, closed ones too, whatever the filter.
        XCTAssertEqual(orderAgents(all, filter: .needs, query: "x").map(\.title), ["x"])
    }

    func testInsideEachGroupTheMostRecentlyActiveComesFirst() {
        var late = s("late", "idle", ticket: 105, at: 100)
        late.latestAt = 900
        var marked = s("marked", "idle", ticket: 103, at: 50)
        marked.hand = .init(at: 950)
        let all = [s("139", "idle", ticket: 139, at: 500), late, marked, s("126", "idle", ticket: 126, at: 500), s("w", "working", ticket: 101, at: 1)]
        XCTAssertEqual(orderAgents(all, filter: .active).map(\.title), ["w", "marked", "late", "139", "126"])
        XCTAssertEqual(groupAgents(all).first { $0.group == .stopped }?.items.map(\.title), ["marked", "late", "139", "126"])
    }

    func testSystemNoticesAreNotTheUsersBubble() throws {
        func event(_ extra: String, _ text: String) throws -> WireEventData {
            let json = #"{"chatId":"c","seq":1,"ts":1,"data":{"kind":"user","id":"u","text":"\#(text)"\#(extra)}}"#
            return try JSONDecoder().decode(WireEvent.self, from: Data(json.utf8)).data
        }
        // The flag, and the old prefix.
        guard case let .notice(a) = try event(#","source":"system""#, "Superagent noticed it stopped") else { return XCTFail("flag") }
        XCTAssertEqual(a, "Superagent noticed it stopped")
        guard case let .notice(b) = try event("", "[Superagent] Superagent noticed it stopped") else { return XCTFail("prefix") }
        XCTAssertEqual(b, "Looking at something Superagent flagged")
        // A person's own words stay a bubble, and a phone-typed "[Superagent]" stays theirs.
        guard case .user = try event("", "hello") else { return XCTFail("user") }
        guard case .user = try event(#","from":"ios""#, "[Superagent] mine") else { return XCTFail("ios") }
    }

    func testAnApprovalIsAHumanLineNeverAScript() {
        XCTAssertEqual(HumanApproval.of("Edit e2e/conductor.spec.ts").line, "Wants to edit conductor.spec.ts")
        let r = HumanApproval.of("source ~/.nvm/nvm.sh; python3 - <<'E'\nprint(1)\nE")
        XCTAssertEqual(r.line, "Wants to run a command")
        XCTAssertTrue(r.command?.contains("python3") == true)
        XCTAssertEqual(HumanApproval.of("Send email to a@b.c").line, "Wants to send an email")
        XCTAssertEqual(HumanApproval.of("mcp__cove-browser__app_stop_chat: abc").line, "Wants to use app stop chat")
        XCTAssertNil(HumanApproval.of("(shell command)").command)
    }

    func testSummariesLoseTheirMarkdown() {
        XCTAssertEqual(PlainText.of("**What's live** `npm test` ![image](x.png) and [a link](http://a)"), "What's live npm test image and a link")
    }

    func testTopicFollowsTheConductorsChoiceThenTheTitle() {
        XCTAssertEqual(s("WD-1 Fix the header", "idle").topic, .bug)
        XCTAssertEqual(s("Fix the header", "idle", icon: "design").topic, .design)
        XCTAssertEqual(s("Plan the trip", "idle").topic, .default)
    }

    func testANewerMacsSessionFieldsDecodeAndAnOlderMacsDoNot_Break() throws {
        let json = """
        {"chatId":"m","routing":"auto","sessions":[
          {"chatId":"a","title":"Fix","ticket":7,"summary":"","status":"idle","updatedAt":1,"icon":"bug","images":["/tmp/a.png","https://x/y.png"],"preview":"hi","account":"Work","messages":4},
          {"chatId":"b","title":"Old","ticket":8,"summary":"","status":"idle","updatedAt":1}]}
        """
        let st = try JSONDecoder().decode(WireConductorState.self, from: Data(json.utf8))
        XCTAssertEqual(st.sessions[0].localImages, ["/tmp/a.png"])
        XCTAssertEqual(st.sessions[0].icon, "bug")
        XCTAssertNil(st.sessions[1].images)
        XCTAssertEqual(st.sessions[1].localImages, [])
    }

    func testReceiptNamesTheAgentItWentTo() throws {
        let chat = { (id: String, ticket: Int, title: String) in
            WireChat(id: id, workspaceId: "w", title: title, updatedAt: 0, live: false, preview: nil, conductor: "session", ticket: ticket)
        }
        let chats = [chat("c107", 107, "Fix the header")]
        let send = "mcp__cove-browser__conductor_send_to_session"
        let said = ConductorReceipt.said(tool: send, route: ToolRoute(ticket: 107), detail: "go on", chats: chats, workspaceId: "w")
        XCTAssertEqual(said?.head, "Sent to")
        XCTAssertEqual(said?.tail, "Fix the header #107")
        // An older Mac sends no route: the plain word and the text, as before.
        let old = ConductorReceipt.said(tool: send, route: nil, detail: "go on", chats: chats, workspaceId: "w")
        XCTAssertEqual(old?.head, "Sent to an agent")
        XCTAssertEqual(old?.tail, "go on")
    }

    func testTheToolEventCarriesItsRouteAndAnOldOneDecodes() throws {
        let withRoute = #"{"kind":"tool","id":"t","name":"x","detail":"d","route":{"ticket":107,"chatId":"c"}}"#
        guard case let .tool(_, _, _, _, _, route) = try JSONDecoder().decode(WireEventData.self, from: Data(withRoute.utf8)) else { return XCTFail() }
        XCTAssertEqual(route?.ticket, 107)
        let without = #"{"kind":"tool","id":"t","name":"x","detail":"d"}"#
        guard case let .tool(_, _, _, _, _, none) = try JSONDecoder().decode(WireEventData.self, from: Data(without.utf8)) else { return XCTFail() }
        XCTAssertNil(none)
    }

    func testTheMachineSaysWhichConductorMethodsItAnswers() throws {
        let m = try JSONDecoder().decode(WireMachine.self, from: Data(#"{"name":"Mac","appVersion":"2","protocol":1,"conductor":2}"#.utf8))
        XCTAssertEqual(m.conductor, 2)
        let old = try JSONDecoder().decode(WireMachine.self, from: Data(#"{"name":"Mac","appVersion":"2","protocol":1}"#.utf8))
        XCTAssertNil(old.conductor)
    }
}

final class ConductorLookTests: XCTestCase {
    func testAReviewDecodesAndSaysWhatTheMacSays() throws {
        let json = """
        {"chatId":"a","title":"Fix","ticket":7,"summary":"","status":"idle","updatedAt":1,
         "review":{"state":"verified","verdict":"pass-with-notes","rounds":1,"target":"branch","signature":"x","at":1}}
        """
        let s = try JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
        XCTAssertEqual(s.review?.label, "verified · notes")
        XCTAssertEqual(WireReview(state: "reviewing").label, "reviewing")
        XCTAssertEqual(WireReview(state: "needs-fixes").label, "needs fixes")
        XCTAssertEqual(WireReview(state: "inconclusive").label, "review unclear")
        let none = try JSONDecoder().decode(WireConductorSession.self, from: Data(#"{"chatId":"b","title":"Old","summary":"","status":"idle","updatedAt":1}"#.utf8))
        XCTAssertNil(none.review)
    }

    func testTheOverviewCarriesItsCountsAndOlderOnesLackTheReviewOnes() throws {
        let o = try JSONDecoder().decode(WireConductorOverview.self, from: Data(#"{"workspaceId":"w","name":"api","mainChatId":"m","total":3,"needsYou":1,"working":1,"reviewing":1,"needsFixes":0}"#.utf8))
        XCTAssertEqual(o.reviewing, 1)
        XCTAssertEqual(o.agentsLine, "3 agents")
        let old = try JSONDecoder().decode(WireConductorOverview.self, from: Data(#"{"workspaceId":"w","name":"api","mainChatId":"m","total":1,"needsYou":0,"working":0}"#.utf8))
        XCTAssertNil(old.reviewing)
        XCTAssertEqual(old.agentsLine, "1 agent")
    }

    func testAStatusSortsIntoTheMacsGroupsAndColours() {
        func s(_ status: String, _ summary: String = "") -> WireConductorSession {
            WireConductorSession(chatId: status, title: "t", ticket: 1, summary: summary, status: status, updatedAt: 0)
        }
        XCTAssertEqual(s("needs-you").group, .needsYou)
        // An idle agent with a report is not Done: only the Mac's state says Done. With no state (an older Mac)
        // idle is Stopped, as the Mac's `groupOf` (rules v10); only a real wait is Waiting.
        XCTAssertEqual(s("idle", "reported").group, .stopped)
        XCTAssertEqual(s("idle").group, .stopped)
        XCTAssertEqual(AgentGroup.idle.label, "Waiting")
        XCTAssertEqual(s("closed").group, .closed)
        // Working blue, Done green, Needs you amber, Idle grey: the Mac's, not the project status's green.
        XCTAssertNotEqual(CD.color(.working), CD.color(.done))
        XCTAssertEqual(CD.color(.idle), CD.color(.closed))
    }

    func testAReceiptFindsItsAgentByNumberOrId() {
        let chat = WireChat(id: "c107", workspaceId: "w", title: "Fix the header", updatedAt: 0, live: false, preview: nil, conductor: "session", ticket: 107)
        let byNumber = ConductorReceipt.target(route: ToolRoute(ticket: 107), chats: [chat], workspaceId: "w")
        XCTAssertEqual(byNumber?.chatId, "c107")
        XCTAssertEqual(byNumber?.title, "Fix the header")
        XCTAssertEqual(ConductorReceipt.target(route: ToolRoute(chatId: "c107"), chats: [chat], workspaceId: "w")?.number, 107)
        // Another project's agent is not this one, and no route means no target.
        XCTAssertNil(ConductorReceipt.target(route: ToolRoute(ticket: 107), chats: [chat], workspaceId: "other")?.chatId.flatMap { _ in "x" })
        XCTAssertNil(ConductorReceipt.target(route: nil, chats: [chat], workspaceId: "w"))
    }

    func testTheMainsTitleIsAlwaysConductor() {
        let main = WireChat(id: "m", workspaceId: "w", title: "Untitled chat", updatedAt: 0, live: false, preview: nil, conductor: "main")
        XCTAssertEqual(main.displayTitle, "Conductor")
    }
}
