import Foundation
import Testing
@testable import SuperAgent

/// A 40-event burst landing in a 26-turn chat and a 26-agent Conductor overview. SwiftUI re-runs
/// the per-row and per-card string work on every pass, so this times the work of 40 passes, with the
/// regex versions the app had before (copied here) against what it does now.
@Suite struct BurstCostTests {
    private func ev(_ seq: Int, _ json: String) -> WireEvent {
        let d = Data(#"{"chatId":"m","seq":\#(seq),"ts":\#(seq),"data":\#(json)}"#.utf8)
        return try! JSONDecoder().decode(WireEvent.self, from: d)
    }

    /// 26 turns, 550 events: a user message (every fourth is a /loop round), steps, a reply, turn_end.
    private func chat() -> [WireEvent] {
        var out: [WireEvent] = []; var n = 0
        func add(_ j: String) { n += 1; out.append(ev(n, j)) }
        let reply = String(repeating: "Done with **the thing** [link](http://x) and `code`. ", count: 25)
        for t in 0..<26 {
            let loop = t % 4 == 0 ? "\\n\\n(/loop 5m: check the deploy and report when it is green or red, whichever comes first.)" : ""
            add(#"{"kind":"user","id":"u\#(t)","text":"Please look at item \#(t) and tell me what you find\#(loop)"}"#)
            for s in 0..<9 {
                add(#"{"kind":"tool","id":"t\#(t)-\#(s)","name":"Bash","detail":"ls -la \#(s)"}"#)
                add(#"{"kind":"tool_result","toolId":"t\#(t)-\#(s)","ok":true,"summary":"ok"}"#)
            }
            add(#"{"kind":"assistant","id":"a\#(t)","text":"\#(reply)"}"#)
            add(#"{"kind":"turn_end","ok":true,"subtype":"success"}"#)
        }
        return out
    }

    // What the app did before: a regex per call.
    private func oldSplit(_ text: String) -> (String, String?) {
        guard let r = text.range(of: #"\n\n\(/loop\b[\s\S]*\)\s*$"#, options: .regularExpression) else { return (text, nil) }
        return (String(text[..<r.lowerBound]), String(text[r]))
    }
    private func oldCollapse(_ s: String) -> String {
        s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func splitLoopNoteAndCollapseAgree() {
        let looped = "Check it\n\n(/loop 5m: do the thing (twice).)"
        #expect(splitLoopNote(looped).main == oldSplit(looped).0)
        #expect(splitLoopNote(looped).note == oldSplit(looped).1?.trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(splitLoopNote("plain").note == nil)
        #expect(loopLabel("(/loop 5m: x)") == "Loop · every 5m")
        #expect(loopLabel("(/loop self-paced)") == "Loop")
        for s in ["a  b\n\tc ", "  lead", "", "one"] { #expect(s.collapsingWhitespace == oldCollapse(s)) }
    }

    @Test func incrementalBurstIsCheap() {
        let events = chat()
        let texts: [String] = events.compactMap { if case let .user(_, t, _, _, _) = $0.data { t } else { nil } }
        let replies: [String] = events.compactMap { if case let .assistant(_, t) = $0.data { t } else { nil } }
        func rows(_ split: (String) -> Any, _ collapse: (String) -> String) {
            for t in texts { _ = split(t) }
            for r in replies { _ = collapse(String(r.prefix(300))) }
        }
        let c0 = ContinuousClock.now
        for _ in 0..<40 { rows({ oldSplit($0) }, oldCollapse) }
        let before = ContinuousClock.now - c0
        let c1 = ContinuousClock.now
        for _ in 0..<40 { rows({ splitLoopNote($0) }, { $0.collapsingWhitespace }) }
        let after = ContinuousClock.now - c1
        print("BurstCost rows(26 turns x 40 passes): before \(before), after \(after)")

        // One coalesced rebuild of the whole pipeline over the 550 events (unchanged by this commit).
        let p0 = ContinuousClock.now
        let order = ConversationOrder.arrange(events)
        let folded = QuietTurns.fold(order.events)
        let turns = TurnBuilder.build(folded)
        _ = TaskList.build(events)
        print("BurstCost pipeline: \(turns.count) turns from \(events.count) events in \(ContinuousClock.now - p0)")
        #expect(turns.count >= 26)
    }

    @Test func overviewCardsBurst() {
        func session(_ i: Int, _ tag: String = "") -> WireConductorSession {
            let j = #"{"chatId":"c\#(i)","summary":"**Done** the [thing](http://x) with `code`. \#(String(repeating: "More words here. ", count: 30))\#(tag)","updatedAt":0,"title":"WD-\#(200 + i) Investigate payment queue issue \#(i) \#(tag)","status":"working"}"#
            return try! JSONDecoder().decode(WireConductorSession.self, from: Data(j.utf8))
        }
        func card(_ s: WireConductorSession) { _ = s.topic; _ = s.ref; _ = s.refIsKey; _ = s.titleWithoutKey; _ = PlainText.of(s.summary) }
        // Before: every pass recomputed (a text the cache has never seen each time).
        let fresh = (0..<40).map { e in (0..<26).map { session($0, "x\(e)") } }
        let a = ContinuousClock.now
        for pass in fresh { pass.forEach(card) }
        let before = ContinuousClock.now - a
        let sessions = (0..<26).map { session($0) }
        sessions.forEach(card)
        let b = ContinuousClock.now
        for _ in 0..<40 { sessions.forEach(card) }
        let after = ContinuousClock.now - b
        print("BurstCost overview(26 cards x 40 passes): before \(before), after \(after)")
        #expect(after < before)
    }

    // The topic guess as it was (build 242): eight regexes per title.
    private func oldTopic(_ title: String) -> AgentTopic {
        var t = title
        if let r = title.range(of: #"^\s*[A-Z][A-Z0-9]{1,9}-\d{1,6}[\s:–-]*"#, options: .regularExpression) { t = String(title[r.upperBound...]) }
        let rules: [(AgentTopic, String)] = [
            (.bug, #"\b(bug|fix|crash|broken|error|regression|hotfix|wrong|fails?|issue)\b"#),
            (.test, #"\b(tests?|e2e|spec|coverage|qa|check)\b"#),
            (.release, #"\b(release|deploy|ship|publish|version|rollout|migration)\b"#),
            (.design, #"\b(design|ui|ux|layout|style|css|header|button|screen|page|copy|onboarding)\b"#),
            (.backend, #"\b(api|backend|server|database|db|payout|invoice|payment|wallet|downpayment|queue|endpoint|analytics|monitoring|targeting)\b"#),
            (.docs, #"\b(docs?|readme|notes|changelog|requirements|specification)\b"#),
            (.research, #"\b(research|investigate|explore|spike|review|discovery|compare|audit|analy[sz]e)\b"#),
            (.chat, #"\b(question|how|why|what|help|discuss|chat|idea)\b"#),
        ]
        for (topic, re) in rules where t.range(of: re, options: [.regularExpression, .caseInsensitive]) != nil { return topic }
        return .default
    }

    private static let titles = [
        "WD-284 Fix the header crash", "UI-12: Plan the quarterly thing", "  SON-4161 overbooking waitlist", "Release 1.0.9 to TestFlight",
        "Seamless Windows first run", "beta 2.1.5-beta.2", "How do I get the docs?", "Analyse the payout invoice", "ANALYZE it", "e2e_tests run",
        "prefix-fix", "fix_this", "fixed it", "Debugging the fails", "docs", "doc", "Docx", "", "WD-1234567 test", "AB-1 : – - spec", "wd-12 bug",
        "#142 Check the page", "Ünïcode crash", "  ", "Nothing matches here at all", "Review: Onboarding on iOS and Android",
    ]

    @Test func topicWordsAgreeWithTheOldRegexes() {
        for t in Self.titles { #expect(AgentTopic.of(title: t, icon: nil) == oldTopic(t), "\(t)") }
    }

    /// A Conductor chat of 26 turns has a receipt per agent it sent work to: each a title the cache has not seen.
    @Test func receiptsWithNewTitlesBurst() {
        let fresh = (0..<40).map { e in (0..<26).map { "WD-\(100 + $0) Investigate the payment queue issue number \($0) round \(e)" } }
        let a = ContinuousClock.now
        for pass in fresh { for t in pass { _ = oldTopic(t) } }
        let before = ContinuousClock.now - a
        let fresher = (0..<40).map { e in (0..<26).map { "WD-\(100 + $0) Investigate the payment queue issue number \($0) again \(e)" } }
        let b = ContinuousClock.now
        for pass in fresher { for t in pass { _ = AgentTopic.of(title: t, icon: nil) } }
        let after = ContinuousClock.now - b
        print("BurstCost receipts(26 new titles x 40 passes, cold): before \(before), after \(after)")
        #expect(after < before)
    }

    @Test func longReceiptTitles() {
        let long = (0..<30).map { n in String(repeating: "Nothing about the matter at hand here \(n) ", count: 40) }
        let a = ContinuousClock.now
        for t in long { _ = oldTopic(t) }
        let before = ContinuousClock.now - a
        let b = ContinuousClock.now
        for t in long { _ = AgentTopic.of(title: t, icon: nil) }
        let after = ContinuousClock.now - b
        print("BurstCost long titles(30 x ~1.6k chars, cold): before \(before), after \(after)")
        #expect(after < before)
    }
}
