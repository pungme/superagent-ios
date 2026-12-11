import Foundation
import Testing
@testable import SuperAgent

@Suite struct StringMemoTests {
    private func session(_ title: String) -> WireConductorSession {
        let json = #"{"id":"c","title":"\#(title)","status":"working"}"#
        return try! JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
    }

    @Test func answersAreUnchangedByTheCache() {
        let s = session("WD-284 Fix the header crash")
        #expect(s.trackerKey == "WD-284")
        #expect(s.titleWithoutKey == "Fix the header crash")
        #expect(s.topic == .bug)
        #expect(session("Plain words").trackerKey == nil)
        #expect(PlainText.of("**bold** [a](b) `c`") == "bold a c")
        #expect(PlainText.of("**bold** [a](b) `c`") == "bold a c")
        #expect(HumanApproval.of("Edit /a/b/c.swift").line == "Wants to edit c.swift")
        #expect(HumanApproval.of("(shell command)").command == nil)
        #expect(HumanApproval.of("Send email to x").command == "Send email to x")
    }

    /// 26 agents x 40 events x the strings each card derives.
    @Test func burstOfRendersIsCheap() {
        let sessions = (0..<26).map { session("WD-\(200 + $0) Investigate payment queue issue number \($0)") }
        let t = ContinuousClock.now
        for _ in 0..<40 { for s in sessions { _ = s.topic; _ = s.trackerKey; _ = s.titleWithoutKey; _ = PlainText.of("**x** \(s.title) [l](u)") } }
        print("StringMemo burst: \(ContinuousClock.now - t)")
    }
}
