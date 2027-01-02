import Foundation
import Testing
@testable import SuperAgent

/// One decision after another on the phone (2026-12-30): the Mac's rules (shared/decisions.test.ts).
struct DecisionWalkTests {
    private func s(_ n: Int, _ approval: String? = nil, ask: String? = nil, at: Double? = nil) -> WireConductorSession {
        var x = WireConductorSession(chatId: "c\(n)", title: "Agent \(n)", ticket: n, summary: "", status: "needs-you", updatedAt: Double(n))
        if let approval { x.approval = .init(requestId: approval, preview: "ls", toolName: "Bash") }
        if let ask { x.ask = .init(question: ask, options: [.init(label: "Yes"), .init(label: "No")]); x.askAt = at ?? Double(n) }
        return x
    }
    private func q(_ n: Int) -> WireConductorSession { s(n, ask: "Which colour for \(n)?") }
    private func go(_ n: Int) -> WireConductorSession { s(n, ask: "Merge \(n) into main?") }
    private func key(_ n: Int) -> WireConductorSession { s(n, "g\(n)") }
    private func walk(_ l: [WireConductorSession]) -> DecisionWalk { DecisionWalk(Decision.open(l)) }
    private func nums(_ w: DecisionWalk) -> [Int] { w.round.compactMap { w.items[$0]?.session.ticket } }

    @Test func thoseThatStandStillFirstThenQuestionsThenWhatLetsSomethingOut() {
        var idle = q(9); idle.status = "idle"
        #expect(nums(walk([go(1), q(4), key(5), q(2), key(3), idle, s(8)])) == [3, 5, 2, 4, 1])
    }

    @Test func answerGoesOnToTheEnd() {
        var w = walk([key(1), q(2), go(3)])
        for n in 1...3 {
            #expect(w.position == n)
            w.settle(w.cur!, "Yes"); w.goOn()
        }
        #expect(w.ended && w.answered == 3 && w.open.isEmpty)
    }

    /// "Waiting for you" stands only over something that waits.
    @Test func theTitleIsAboutTheOneOnScreen() {
        let waits = "Waiting for you"
        var w = walk([key(1), key(3), q(2)])
        #expect(w.title(card: waits) == waits)
        // The card knows better: its time ran out, or it is not on this device.
        #expect(w.title(card: "Ran out of time") == "Ran out of time")
        // Answered on the Mac while it was on screen.
        w.sync(Decision.open([key(3), q(2)]))
        #expect(w.current?.session.ticket == 1 && w.title(card: waits) == "No longer waiting")
        w.goOn()
        #expect(w.title(card: waits) == waits)
        // Answered here, and looked at again.
        w.settle(w.cur!, "Allowed")
        #expect(w.title(card: waits) == "Already answered")
        w.goOn(); w.putOff()
        #expect(w.ended && w.title(card: waits) == waits, "the question kept for later still waits")
        w.show(w.open[0]); w.settle(w.cur!, "Yes"); w.goOn()
        #expect(w.ended && w.title(card: waits) == "Nothing waiting")
    }

    @Test func laterBackAndClosingAnswerNothing() {
        var w = walk([key(1), q(2), go(3)])
        w.putOff(); #expect(w.current?.session.ticket == 2)
        w.back(); #expect(w.current?.session.ticket == 1 && w.later.isEmpty)
        w.putOff(); w.putOff(); w.putOff()
        #expect(w.ended && w.done.isEmpty && w.open.count == 3)
        w.show(w.open[0]); #expect(w.current?.session.ticket == 1)
    }

    @Test func aNewOneNeverTakesThePlaceOfTheOneOnScreen() {
        var w = walk([q(2), go(3)])
        w.sync(Decision.open([q(2), go(3), key(4), q(5)]))
        #expect(w.current?.session.ticket == 2)
        #expect(nums(w) == [2, 4, 3, 5])
        w.sync(Decision.open([q(2), go(3), key(4), key(6), q(5)]))
        #expect(nums(w) == [2, 4, 6, 3, 5])
    }

    @Test func answeredElsewhereItStaysAndDoesNotJump() {
        var w = walk([key(1), q(2)])
        w.sync(Decision.open([q(2)]))
        #expect(w.current?.session.ticket == 1 && w.done[w.cur!]?.here == false && w.answered == 0)
        w.goOn(); w.sync(Decision.open([q(2)]))
        #expect(nums(w) == [2])
        // One that was not on screen just leaves.
        var v = walk([key(1), q(2)])
        v.sync(Decision.open([key(1)]))
        #expect(nums(v) == [1])
    }

    @Test func whatWasAnsweredHereStaysAnswered() {
        var w = walk([key(1), q(2)])
        w.settle(w.cur!, "Allowed once")
        w.sync(Decision.open([key(1), q(2)]))
        #expect(w.done["a:g1"]?.text == "Allowed once")
        w.goOn(); w.settle(w.cur!, "Yes"); w.goOn()
        #expect(w.ended)
        w.sync(Decision.open([key(1), q(2), key(7)]))
        #expect(w.current?.session.ticket == 7)
    }

    /// "Maybe i should be able to swipe to go left and right here" (2027-01-02): a swipe looks, and that is all.
    @Test func aSwipeOnlyLooks() {
        var w = walk([key(1), q(2), go(3)])
        #expect(w.beside(-1) == nil && w.beside(1) == w.round[1])
        w.look(at: w.beside(1)!); w.look(at: w.beside(1)!)
        #expect(w.current?.session.ticket == 3 && w.position == 3 && w.beside(1) == nil)
        #expect(w.done.isEmpty && w.later.isEmpty && w.open.count == 3 && !w.ended)
        // Gone past, its turn still comes: after the last one it is the first again, not the end.
        w.settle(w.cur!, "Merge"); w.goOn()
        #expect(w.current?.session.ticket == 1)
        w.look(at: "nothing of that name")
        #expect(w.current?.session.ticket == 1)
    }

    /// Later goes on and does not ask again in this round; a swipe over it changes that neither way.
    @Test func whatWasPutOffStaysPutOffWhenSwipedOver() {
        var w = walk([key(1), q(2), go(3)])
        w.putOff()
        w.look(at: w.beside(-1)!)
        #expect(w.current?.session.ticket == 1 && w.later == ["a:g1"])
        w.look(at: w.beside(1)!)
        w.settle(w.cur!, "Yes"); w.goOn(); w.settle(w.cur!, "Yes"); w.goOn()
        #expect(w.ended && w.open == ["a:g1"])
        // Back means to take it up again, as ever.
        var v = walk([key(1), q(2)])
        v.putOff(); v.back()
        #expect(v.later.isEmpty)
    }

    /// An answer belongs to the request it was given on, whichever is on screen when it arrives.
    @Test func anAnswerThatArrivesAfterASwipeSettlesItsOwn() {
        var w = walk([key(1), key(2), q(3)])
        let asked = w.cur!
        w.look(at: w.beside(1)!)
        w.settle(asked, "Allowed"); w.settle(asked, "Not allowed")
        #expect(w.done.keys.sorted() == ["a:g1"] && w.done["a:g1"]?.text == "Allowed")
        #expect(w.cur == "a:g2" && w.open.count == 2)
    }

    @Test func theOneThatCameInIsTheOneThatStays() {
        // The Mac ended it, and something new came, while it was on its way: both are heard once it stands.
        var w = walk([key(1), key(2), q(3)])
        w.look(at: w.beside(1)!)
        w.sync(Decision.open([key(1), q(3), key(4)]))
        #expect(w.cur == "a:g2" && w.done["a:g2"]?.here == false)
        #expect(nums(w) == [1, 2, 4, 3])
    }

    @Test func theOneThatWasTappedIsFirstOnScreen() {
        let r = RequestToAnswer(in: WireWorkspace(id: "w", name: "shop", path: "/shop", kind: "local", status: .idle), sessions: [key(1), q(2), go(3)], at: "c2")
        #expect(r?.chatId == "c2" && r?.requestId.hasPrefix("q:c2@") == true)
        #expect(RequestToAnswer(in: WireWorkspace(id: "w", name: "shop", path: "/shop", kind: "local", status: .idle), sessions: []) == nil)
    }

    // MARK: The Mac's own list (level 18)

    private func item(_ id: String, _ chat: String, main: Bool? = nil, approval: String? = nil, ask: String? = nil, at: Double) -> WireDecisions.Item {
        .init(id: id, chatId: chat, title: main == true ? "The Conductor" : chat, ticket: nil, main: main,
              approval: approval.map { .init(requestId: $0, preview: "ls", toolName: "Bash") },
              ask: ask.map { .init(question: $0, options: [.init(label: "Yes"), .init(label: "No")]) }, askAt: ask == nil ? nil : at, updatedAt: at)
    }
    private func state(_ sessions: [WireConductorSession], _ list: WireDecisions?) -> WireConductorState {
        var st = WireConductorState(chatId: "main", routing: "auto", sessions: sessions)
        st.decisions = list
        return st
    }

    @Test func everyRequestOfAnAgentAndTheConductorsOwn() {
        let sessions = [key(1), q(2)]
        let st = state(sessions, .init(open: [item("a:g0", "c1", approval: "g0", at: 1), item("a:g1", "c1", approval: "g1", at: 2),
                                              item("a:m", "main", main: true, approval: "m", at: 3), item("mac-2", "c2", ask: "Which colour for 2?", at: 4),
                                              item("mac-3", "main", main: true, ask: "Start it?", at: 5)]))
        let open = Decision.open(st)
        #expect(open.map(\.id) == ["a:g0", "a:g1", "a:m", "mac-2", "mac-3"])
        #expect(open.map(\.main) == [false, false, true, false, true])
        // What the phone knows of the agent goes along; the request is the listed one, not the card's.
        #expect(open[0].session.title == "Agent 1" && open[0].session.approval?.requestId == "g0")
        #expect(open[4].session.chatId == "main" && open[4].session.title == "The Conductor")
        #expect(RequestToAnswer(in: WireWorkspace(id: "w", name: "shop", path: "/shop", kind: "local", status: .idle), open: open, at: "c2")?.requestId == "mac-2")
    }

    @Test func aNewerRequestOfTheSameAgentDoesNotEndTheOneOnScreen() {
        var w = DecisionWalk(Decision.open(state([key(1)], .init(open: [item("a:g1", "c1", approval: "g1", at: 1)]))))
        w.sync(Decision.open(state([key(1)], .init(open: [item("a:g1", "c1", approval: "g1", at: 1), item("a:g2", "c1", approval: "g2", at: 2)]))))
        #expect(w.cur == "a:g1" && w.done.isEmpty && w.round == ["a:g1", "a:g2"])
    }

    @Test func anAgentTheMacsListLeavesOutIsStillThere() {
        #expect(Decision.open(state([key(1), q(2)], .init(open: [item("a:g1", "c1", approval: "g1", at: 1)]))).count == 2)
    }

    @Test func anOlderMacAndAListItCannotReadFallBackToTheCards() throws {
        #expect(!state([key(1)], nil).oneByOne)
        #expect(Decision.open(state([key(1), q(2)], nil)).map(\.session.ticket) == [1, 2])
        for bad in [#"{"v":2,"open":[]}"#, #"{"v":1,"open":[{"id":4}]}"#, #"{"v":1}"#, "7", "[]"] {
            let json = #"{"chatId":"main","routing":"auto","sessions":[{"chatId":"c1","title":"A","summary":"","status":"needs-you","updatedAt":1,"approval":{"requestId":"g","preview":"ls"}}],"decisions":"# + bad + "}"
            let st = try JSONDecoder().decode(WireConductorState.self, from: Data(json.utf8))
            #expect(!st.oneByOne, "\(bad)")
            #expect(Decision.open(st).map(\.id) == ["a:g"])
        }
        let good = #"{"chatId":"main","routing":"auto","sessions":[],"decisions":{"v":1,"open":[{"id":"a:h","chatId":"main","title":"The Conductor","ticket":null,"main":true,"updatedAt":3,"approval":{"requestId":"h","preview":"Solve it","kind":"handoff"}}]}}"#
        let st = try JSONDecoder().decode(WireConductorState.self, from: Data(good.utf8))
        #expect(st.oneByOne && Decision.open(st).first?.session.approval?.kind == "handoff")
    }
}
