import Foundation
import Testing
@testable import SuperAgent

@Suite struct StringMemoTests {
    private func session(_ title: String) -> WireConductorSession {
        let json = #"{"chatId":"c","summary":"","updatedAt":0,"title":"\#(title)","status":"working"}"#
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

    /// 26 agents x 40 events x one render pass each. "Before" = every pass computes (what 6e311fc did:
    /// a unique text per pass defeats the cache); "after" = the same texts repeat.
    @Test func burstOfRendersIsCheap() {
        func pass(_ tag: String) {
            for i in 0..<26 {
                let s = session("WD-\(200 + i) Investigate payment queue issue number \(i)\(tag)")
                _ = s.topic; _ = s.trackerKey; _ = s.titleWithoutKey
                _ = PlainText.of("**Done** \(s.title) [thing](http://x) `code` " + String(repeating: "more words here. ", count: 40) + tag)
            }
        }
        let t0 = ContinuousClock.now
        for e in 0..<40 { pass("-\(e)") }
        let before = ContinuousClock.now - t0
        pass("warm")
        let t1 = ContinuousClock.now
        for _ in 0..<40 { pass("warm") }
        let after = ContinuousClock.now - t1
        print("StringMemo burst: before \(before), after \(after)")
        #expect(after < before)
    }
}
