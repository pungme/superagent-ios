import XCTest
@testable import SuperAgent

/// The phone's side of shared/quiet-turns.ts: Superagent's notices as one human line, check-ins
/// that found nothing folded into "Checked … nothing new". The heartbeat is the real one the
/// WePush Conductor showed on 2026-11-30.
final class QuietTurnsTests: XCTestCase {
    static let heartbeat = #"[Superagent] heartbeat: nothing happened for 10 min. #103 "Downpayment flow" waits on deploy; #145 "Android XSS fix Play review" waits on Google Play review of 8.2.16 (262536051). The load is 20.4. Check whether what they wait on is true now and send them on if it is; if it is not, set a conductor_watch for it. Say nothing to the person unless something changed for them."#
    static let nothingNew = "Nothing new for you. Two things still need your answer: the merge of the 40 changes (#143), and WD-368 (#126)."

    private func ev(_ seq: Int, _ data: WireEventData, ts: Double = 0) -> WireEvent {
        WireEvent(chatId: "m", seq: seq, ts: ts, data: data)
    }
    private func clock(_ ms: Double) -> String { "t\(Int(ms))" }
    private func drawn(_ events: [WireEvent]) -> [String] {
        QuietTurns.fold(events, clock: clock).compactMap {
            switch $0.data {
            case let .notice(t): "· " + t
            case let .assistant(_, t), let .user(_, t, _, _, _): t
            case .tool: "[step]"
            default: nil
            }
        }
    }

    func testARawHeartbeatReadsAsOneHumanLine() throws {
        let obj: [String: Any] = ["chatId": "m", "seq": 1, "ts": 1, "data": ["kind": "user", "id": "u", "source": "superagent", "text": Self.heartbeat]]
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard case let .notice(line) = try JSONDecoder().decode(WireEvent.self, from: data).data else { return XCTFail("notice") }
        XCTAssertEqual(line, "Let me check on the agents…")
        XCTAssertEqual(QuietTurns.line(for: ##"[Superagent] Watch "#142 idle 10 min" fired: x."##), "Checking on #142…")
        XCTAssertEqual(QuietTurns.line(for: "[Superagent] Finished: #212 \"Scroll\" done.\n\nreport"), "#212 finished, let me look")
        XCTAssertEqual(QuietTurns.line(for: "[Superagent] Finished: 2 agents. #212 \"A\" done; #207 \"B\" done.\n\nx"), "#212 and #207 finished, let me look")
    }

    func testTheScreenshotFoldsIntoOneLine() {
        let events = [
            ev(1, .user(id: "u", text: "status?", images: [], from: .ios, replyTo: nil)),
            ev(2, .assistant(id: "a", text: "#103 waits on deploy.")),
            ev(3, .turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: nil, contextTokens: nil)),
            ev(4, .notice(text: "Let me check on the agents…"), ts: 100),
            ev(5, .tool(id: "t", name: "mcp__cove-browser__conductor_list", detail: "", task: nil)),
            ev(6, .assistant(id: "b", text: Self.nothingNew), ts: 200),
            ev(7, .turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: nil, contextTokens: nil))
        ]
        XCTAssertEqual(drawn(events), ["status?", "#103 waits on deploy.", "· Checked on the agents at t200, nothing new"])
        // The Mac's own line after the turn ended (the real 00:14 "Freed the folders…") is not its answer.
        let later = events + [ev(8, .assistant(id: "", text: "Freed the folders of 3 finished agents."), ts: 300)]
        XCTAssertEqual(drawn(later).suffix(2), ["· Checked on the agents at t200, nothing new", "Freed the folders of 3 finished agents."])
    }

    func testQuietChecksInARowCollapseAndNewsStays() {
        let end = WireEventData.turnEnd(ok: true, subtype: "success", costUsd: nil, tokens: nil, contextTokens: nil)
        let events = [
            ev(1, .notice(text: "Let me check on the agents…"), ts: 10), ev(2, .unknown(kind: "hidden"), ts: 11), ev(3, end),
            ev(4, .notice(text: "Let me check on the agents…"), ts: 20), ev(5, .assistant(id: "q", text: "[quiet]"), ts: 21), ev(6, end),
            ev(7, .notice(text: "Checking on #142…"), ts: 30), ev(8, .assistant(id: "n", text: "#142 is on main."), ts: 31), ev(9, end),
            ev(10, .notice(text: "Let me check on the agents…"), ts: 40)
        ]
        XCTAssertEqual(drawn(events), [
            "· Checked on the agents at t21, nothing new (2 checks since t10)",
            "· Checking on #142…", "#142 is on main.",
            "· Let me check on the agents…"
        ])
    }

    func testAFinishNoticeKeepsMainsReport() {
        let events = [ev(1, .notice(text: "#212 finished, let me look")), ev(2, .assistant(id: "a", text: "Nothing new on #212 — it is done and on main."))]
        XCTAssertEqual(drawn(events).count, 2)
        XCTAssertTrue(QuietTurns.mayBeQuiet("[qu"))
        XCTAssertFalse(QuietTurns.mayBeQuiet("[Image]"))
    }
}
