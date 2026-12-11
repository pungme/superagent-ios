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
}
