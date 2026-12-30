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

    @Test func theOneThatWasTappedIsFirstOnScreen() {
        let r = RequestToAnswer(in: WireWorkspace(id: "w", name: "shop", path: "/shop", kind: "local", status: .idle), sessions: [key(1), q(2), go(3)], at: "c2")
        #expect(r?.chatId == "c2" && r?.requestId.hasPrefix("q:c2@") == true)
        #expect(RequestToAnswer(in: WireWorkspace(id: "w", name: "shop", path: "/shop", kind: "local", status: .idle), sessions: []) == nil)
    }
}
