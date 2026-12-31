import Foundation
import Testing
@testable import SuperAgent

/// "Why cant i approve here?" (2026-12-31): "Waiting for you" over a permission without buttons or a reason.
@MainActor
struct RequestStandingTests {
    private let until = 1_000_000.0
    private func ask(_ id: String, seq: Int, preview: String = "ls", tool: String = "Bash", at: Double = 0) -> WireEvent {
        WireEvent(chatId: "c", seq: seq, ts: at, data: .approval(id: id, toolName: tool, preview: preview, approvalKind: "permission",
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

    /// The end came first, but it was stamped after the request was made: it is this one's.
    @Test func overIsOverInAnyOrder() {
        let s = ApprovalStates([end("p", .approved, seq: 1, at: 500_000), ask("p", seq: 2, at: 400_000), ask("q", seq: 3, at: 400_000)])
        #expect(s.open == ["q"])
        #expect(s.ended["p"]?.outcome == .approved)
    }

    /// Macs up to 2.1.37 count from `gate-1` again after each start.
    @Test func aNewRequestWithAnOldIdWaits() {
        let old = ask("gate-1", seq: 1, preview: "ls", at: 100_000), new = ask("gate-1", seq: 9, preview: "rm -rf build", at: 700_000)
        let events = [old, end("gate-1", .approved, seq: 2, at: 200_000), new]
        let s = ApprovalStates(events)
        #expect(s.waits("gate-1", 9))
        #expect(standing("gate-1", events) == .waiting)
        // The older card keeps its own end, and never gets buttons that would answer the newer one.
        #expect(!s.waits("gate-1", 1))
        #expect(s.end("gate-1", 1)?.outcome == .approved)
        #expect(s.end("gate-1", 9) == nil)
        #expect(OpenRequest.plain("gate-1", in: events)?.seq == 9)
        #expect(!OpenRequest.isStillAsked(old, in: events))
        #expect(OpenRequest.isStillAsked(new, in: events))
        // The request itself is older than what this device holds: only its end is here, stamped before the new one.
        #expect(ApprovalStates([end("gate-1", .approved, seq: 2, at: 200_000), new]).waits("gate-1", 9))
        // And its own end ends it.
        let over = ApprovalStates(events + [end("gate-1", .denied, seq: 10, at: 800_000)])
        #expect(over.open.isEmpty)
        #expect(over.end("gate-1", 9)?.outcome == .denied)
        #expect(over.end("gate-1", 1)?.outcome == .approved)
    }

    /// The Mac was quit while it waited: nothing ended it, and the id went to another.
    @Test func oneThatLostItsIdIsNoLongerNeeded() {
        let s = ApprovalStates([ask("gate-1", seq: 1, at: 100_000), ask("gate-1", seq: 5, preview: "make", at: 700_000)])
        #expect(!s.waits("gate-1", 1))
        #expect(s.end("gate-1", 1) == .init(outcome: .expired, again: false, withdrawn: true))
        #expect(s.waits("gate-1", 5))
    }

    @Test func showAgainNeverTakesAnOlderRequestOfTheSameId() {
        let events = [ask("p", seq: 1), end("p", .expired, seq: 2, again: true), ask("q", seq: 3), end("q", .denied, seq: 4),
                      ask("q", seq: 5, preview: "rm -rf /", at: 900_000)]
        #expect(OpenRequest.plainAgain("p", in: events) == nil)
    }

    @Test func theMacsWordByIdIsAboutKeysAndLoginsOnly() {
        func request(_ tool: String?) -> RequestToAnswer { .init(chatId: "c", approval: .init(requestId: "r", preview: "", toolName: tool)) }
        #expect(!request(nil).isSecure)
        #expect(!request("Bash").isSecure)
        #expect(request("mcp__cove-browser__run_with_key").isSecure)
        #expect(request("mcp__cove-browser__sign_in").isSecure)
    }

    @Test func itIsLookedForWhileTheChatComesIn() {
        let t = Date(timeIntervalSince1970: 1_000)
        var s = RequestSearch(1, now: t)
        let over = [(1, 5.0), (40, 8), (80, 10), (80, 13), (99, 30)].map { s.isOver($0.0, now: t + $0.1) }
        #expect(over == [false, false, false, true, true])
    }

    /// Answered, and the app is left at once: drawn anew inside the 30 s, one time.
    @Test func anAnswerRedrawsTheWidgetOnce() {
        let t = Date(timeIntervalSince1970: 1_000)
        var r = WidgetRedraw()
        let before = [0.0, 5].map { r.isDue(now: t + $0, changed: false) }
        r.asked = true
        let after = [6.0, 7, 36].map { r.isDue(now: t + $0, changed: false) }
        #expect(before == [true, false])
        #expect(after == [true, false, true])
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
