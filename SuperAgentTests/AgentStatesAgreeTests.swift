import XCTest
@testable import SuperAgent

/// The same agents the Mac's `conductor-done-strict.test.ts` judges (fixture owned by the desktop repo,
/// copied by `make fixtures`): the phone must put each one in the group the Mac's card shows. Strict
/// Done (2026-12-01): Done only when the Mac's state says done, never because an idle agent has a summary.
final class AgentStatesAgreeTests: XCTestCase {
    private final class Marker {}
    private struct Row: Decodable {
        struct Session: Decodable { var status: String; var state: String; var stateWhy: String?; var summary: String }
        var name: String
        var session: Session
        var group: String
    }

    func testEveryAgentLandsInTheMacsGroup() throws {
        let url = try XCTUnwrap(Bundle(for: Marker.self).url(forResource: "agent-states-agree", withExtension: "json"))
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(rows.count, 10)
        for r in rows {
            var s = WireConductorSession(chatId: r.name, title: r.name, ticket: nil, summary: r.session.summary, status: r.session.status, updatedAt: 0)
            s.state = r.session.state
            s.stateWhy = r.session.stateWhy
            // The Mac's group names; its "waiting" is the phone's .idle (labelled Waiting) and its "idle" the phone's
            // .stopped (rules v10, 2026-12-01: Stopped is its own section below Done, never Waiting).
            let mac = r.group == "waiting" ? "idle" : r.group == "idle" ? "stopped" : r.group
            XCTAssertEqual(s.group.rawValue, mac, r.name)
            XCTAssertEqual(StatusPill.words(s.group, r.session.stateWhy).hasPrefix(s.group.label), true, r.name)
        }
        XCTAssertEqual(rows.filter { $0.group == "done" }.map(\.name), ["clean DONE", "DONE, in a release", "person marked done"])
        XCTAssertEqual(rows.filter { $0.group == "ready" }.count, 3)
        // Stopped: no report, nothing it waits on. Never Waiting.
        XCTAssertEqual(rows.filter { $0.group == "idle" }.map(\.name), ["no DONE line", "stopped on an error"])
        XCTAssertEqual(AgentGroup.stopped.label, "Stopped")
        XCTAssertEqual(AgentGroup.allCases.map(\.rawValue), ["needs-you", "working", "later", "idle", "ready", "done", "stopped", "closed"])
        XCTAssertEqual(AgentGroup.ready.label, "Ready to check")
        // The pill reads like the Mac's chip.
        XCTAssertEqual(StatusPill.words(.ready, "try it in TestFlight 233"), "Ready to check · try it in TestFlight 233")
        XCTAssertEqual(StatusPill.words(.done, "in beta.87"), "Done · in beta.87")
        XCTAssertEqual(StatusPill.words(.idle, "not on main yet"), "Waiting")
        XCTAssertEqual(StatusPill.words(.stopped, "not finished"), "Stopped · no report")
        XCTAssertEqual(StatusPill.words(.stopped, "no DONE line"), "Stopped · no DONE line")
        XCTAssertEqual(StatusPill.words(.stopped, nil), "Stopped · no report")
    }

    /// A finished reviewer says what it found (2026-12-23, "What do u mean done but verdict fail"), from an older Mac
    /// ("verdict: fail") and a newer one ("review found problems") alike; it stays in Done, in red when it found problems.
    func testFinishedReviewSaysWhatItFound() {
        for why in ["verdict: fail", "review found problems"] {
            XCTAssertEqual(StatusPill.words(.done, why), "Reviewed · problems found")
        }
        for why in ["verdict: pass", "review passed"] { XCTAssertEqual(StatusPill.words(.done, why), "Reviewed · passed") }
        for why in ["verdict: pass with notes", "review passed with notes"] {
            XCTAssertEqual(StatusPill.words(.done, why), "Reviewed · passed with notes")
        }
        XCTAssertEqual(StatusPill.words(.done, "verdict"), "Reviewed")
        XCTAssertTrue(StatusPill.isLong(.done, "review passed"), "under the title, never beside it")
        XCTAssertFalse(StatusPill.isLong(.done, nil))

        var s = WireConductorSession(chatId: "r", title: "Review: Select a time range to edit", ticket: 269, summary: "", status: "idle", updatedAt: 0)
        s.state = "done"; s.stateWhy = "review found problems"
        XCTAssertEqual(s.group, .done)
        XCTAssertEqual(CD.color(s), CD.problems)
        XCTAssertNil(s.sentBackLine, "not known: left out")
        s.sentBackTo = "#268"
        XCTAssertEqual(s.sentBackLine, "Sent back to #268")
        s.stateWhy = "review passed with notes"
        XCTAssertEqual(CD.color(s), CD.done)
        XCTAssertNil(s.sentBackLine)
        // Working again, or closed: its group's own colour.
        s.stateWhy = "review found problems"; s.status = "working"
        XCTAssertEqual(CD.color(s), CD.working)
    }

    /// Its findings were checked since (2026-12-26, "then the agent should be able to change it no?"): no longer red, and the
    /// line says what was found, where it was fixed and who looked. Some still open: red, with the count.
    func testCheckedReviewSaysWhatBecameOfItsFindings() throws {
        let json = ##"{"chatId":"r","title":"Review: x","summary":"","status":"idle","state":"done","stateWhy":"review problems resolved","sentBackTo":"#275","reviewCheck":"2 of 2 fixed in 75f2779f · checked by #283","updatedAt":1}"##
        var s = try JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
        XCTAssertEqual(StatusPill.words(.done, s.stateWhy), "Reviewed · problems resolved")
        XCTAssertEqual(CD.color(s), CD.done)
        XCTAssertEqual(s.sentBackLine, "2 of 2 fixed in 75f2779f · checked by #283")
        s.stateWhy = "review found problems"; s.reviewCheck = "1 of 2 still open · checked by #283"
        XCTAssertEqual(CD.color(s), CD.problems)
        XCTAssertEqual(s.sentBackLine, "1 of 2 still open · checked by #283")
        // Minor points left: the label counts them, in grey, never a plain "resolved".
        s.stateWhy = "review has 2 minor points open"
        XCTAssertEqual(StatusPill.words(.done, s.stateWhy), "Reviewed · 2 minor points open")
        XCTAssertEqual(CD.color(s), CD.idle)
        s.stateWhy = "review has 1 minor point open"
        XCTAssertEqual(StatusPill.words(.done, s.stateWhy), "Reviewed · 1 minor point open")
        let left = #"{"state":"needs-fixes","verdict":"fail","resolved":true,"minorOpen":2}"#
        XCTAssertEqual(try JSONDecoder().decode(WireReview.self, from: Data(left.utf8)).label, "2 minor open")
        s.stateWhy = "replaced by a newer review (#281)"; s.reviewCheck = nil
        XCTAssertEqual(StatusPill.words(.done, s.stateWhy), "Replaced by a newer review")
        XCTAssertEqual(CD.color(s), CD.idle)
        XCTAssertNil(s.sentBackLine)
        // With nothing left open the Mac sends "verified", so that a phone from before `resolved` clears it too.
        let settled = #"{"state":"verified","verdict":"fail","resolved":true}"#
        XCTAssertEqual(try JSONDecoder().decode(WireReview.self, from: Data(settled.utf8)).label, "fixes checked")
        let chip = #"{"state":"needs-fixes","verdict":"fail","resolved":true}"#
        XCTAssertEqual(try JSONDecoder().decode(WireReview.self, from: Data(chip.utf8)).label, "fixes checked")
    }

    func testSentBackDecodesAndOlderMacsLeaveItOut() throws {
        let old = #"{"chatId":"r","title":"Review: x","summary":"","status":"idle","state":"done","stateWhy":"verdict: fail","updatedAt":1}"#
        XCTAssertNil(try JSONDecoder().decode(WireConductorSession.self, from: Data(old.utf8)).sentBackTo)
        let new = old.replacingOccurrences(of: #""updatedAt":1"#, with: #""updatedAt":1,"sentBackTo":"WD-268""#)
        XCTAssertEqual(try JSONDecoder().decode(WireConductorSession.self, from: Data(new.utf8)).sentBackLine, "Sent back to WD-268")
    }
}
