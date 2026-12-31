import Foundation
import Testing
@testable import SuperAgent

/// "Why cant i approve here?" (2026-12-31): "Waiting for you" over a permission without buttons or a reason.
@MainActor
struct RequestStandingTests {
    private let until = 1_000_000.0
    private func ask(_ id: String, seq: Int, preview: String = "ls", tool: String = "Bash") -> WireEvent {
        WireEvent(chatId: "c", seq: seq, ts: 0, data: .approval(id: id, toolName: tool, preview: preview, approvalKind: "permission",
                                                                expiresAt: until, line: nil, risk: nil))
    }
    private func end(_ id: String, _ outcome: ApprovalOutcome, seq: Int, at: Double = 500_000, again: Bool = false) -> WireEvent {
        WireEvent(chatId: "c", seq: seq, ts: at, data: .approvalEnd(id: id, outcome: outcome, by: .desktop, again: again))
    }
    private func words(_ seq: Int) -> WireEvent { WireEvent(chatId: "c", seq: seq, ts: 0, data: .assistant(id: "a\(seq)", text: "x")) }
    private func standing(_ id: String, _ events: [WireEvent], clockOver: Bool = false, refused: Bool = false) -> RequestStanding {
        .of(ApprovalStates(events).ended[id], clockOver: clockOver, refused: refused)
    }

    @Test func everyEndSaysWhatHappened() {
        #expect(standing("p", [ask("p", seq: 1)]) == .waiting)
        #expect(standing("p", [ask("p", seq: 1), end("p", .approved, seq: 2)]) == .allowed)
        #expect(standing("p", [ask("p", seq: 1), end("p", .denied, seq: 2)]) == .denied)
        #expect(standing("p", [ask("p", seq: 1), end("p", .expired, seq: 2)]) == .withdrawn)
        #expect(standing("p", [ask("p", seq: 1), end("p", .expired, seq: 2, at: until)]) == .expired)
        // It can be shown again: its time ran out, whatever the clocks say.
        #expect(standing("p", [ask("p", seq: 1), end("p", .expired, seq: 2, again: true)]) == .expired)
        #expect(standing("p", [ask("p", seq: 1)], clockOver: true) == .expired)
        #expect(standing("p", [ask("p", seq: 1)], refused: true) == .gone)
        // What really became of it wins over the refused tap and the clock.
        #expect(standing("p", [ask("p", seq: 1), end("p", .approved, seq: 2)], clockOver: true, refused: true) == .allowed)
    }

    @Test func onlyOneThatWaitsIsCalledWaiting() {
        for s in [RequestStanding.allowed, .denied, .withdrawn, .expired, .gone] { #expect(s.title != RequestStanding.waiting.title) }
        for s in [RequestStanding.allowed, .denied, .gone] { #expect(s.line() != nil) }
        #expect(RequestStanding.waiting.line() == nil)
    }

    /// It arrived in a hole: the newest event stays the same, and the sheet went by that alone.
    @Test func oneThatFillsAHoleWaits() {
        var t = Transcript()
        t.events = [words(1), words(3)]
        t.lastSeq = 3
        let newest = t.events.last?.seq
        let filled = t.fillHole(ask("p", seq: 2))
        #expect(filled)
        #expect(t.events.last?.seq == newest)
        #expect(ApprovalStates(t.events).open == ["p"])
        #expect(standing("p", t.events) == .waiting)
    }

    @Test func overIsOverInAnyOrder() {
        let s = ApprovalStates([end("p", .approved, seq: 1), ask("p", seq: 2), ask("q", seq: 3)])
        #expect(s.open == ["q"])
        #expect(s.ended["p"]?.outcome == .approved)
    }

    @Test func shownAgainOnlyForTheSameToolAndCommand() {
        let old = [ask("p", seq: 1), end("p", .expired, seq: 2, again: true)]
        #expect(OpenRequest.plainAgain("p", in: old + [ask("q", seq: 3)]) == "q")
        #expect(OpenRequest.plainAgain("p", in: old + [ask("q", seq: 3, preview: "rm -rf /")]) == nil)
        #expect(OpenRequest.plainAgain("p", in: old + [ask("q", seq: 3, tool: "Write")]) == nil)
        #expect(OpenRequest.plainAgain("p", in: old + [ask("q", seq: 3), end("q", .denied, seq: 4)]) == nil)
        #expect(OpenRequest.plainAgain("p", in: [ask("q", seq: 0)] + old) == nil)
    }
}
