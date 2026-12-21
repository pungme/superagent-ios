import XCTest
@testable import SuperAgent

/// The same references the Mac's `splitAgentRefs` finds (renderer/src/lib/agent-chips.test.ts).
final class AgentChipsTests: XCTestCase {
    func testKeyNumberAndTitle() {
        let parts = AgentChips.split(#"tell agent WD-516 (#251) "Fix the header" to stop"#)
        XCTAssertEqual(parts, [.text("tell "), .ref(.init(key: "WD-516", ticket: 251, title: "Fix the header")), .text(" to stop")])
    }

    func testNumberOnlyAndSeveral() {
        let parts = AgentChips.split(#"agent #232 "Video stats" and (agent #7)"#)
        XCTAssertEqual(parts, [.ref(.init(key: nil, ticket: 232, title: "Video stats")), .text(" and ("),
                               .ref(.init(key: nil, ticket: 7, title: "")), .text(")")])
    }

    func testPlainTextUntouched() {
        XCTAssertEqual(AgentChips.split("the agent is fine"), [.text("the agent is fine")])
        XCTAssertFalse(AgentChips.hasRefs("an agent #x"))
        XCTAssertFalse(AgentChips.hasRefs("reagent #12"))
    }

    // The Mac's agent-chips.test.ts: what a dropped agent sends is the same text from either.
    func testDroppedChipMatchesTheMac() {
        let c = AgentChips.chip(title: "Reference video stats everywhere", ticket: 232, key: nil)!
        XCTAssertEqual(c.label, "#232 Reference video stats everywhere")
        XCTAssertEqual(c.sent, #"agent #232 "Reference video stats everywhere""#)
        let k = AgentChips.chip(title: "WD-464 Manager max CPM per campaign", ticket: 225, key: nil)!
        XCTAssertEqual(k.label, "WD-464 Manager max CPM per campaign")
        XCTAssertEqual(k.sent, #"agent WD-464 (#225) "Manager max CPM per campaign""#)
        XCTAssertNil(AgentChips.chip(title: "x", ticket: nil, key: nil))
        let t = "A very long title that goes on and on about many different things at once"
        let long = AgentChips.chip(title: t, ticket: 9, key: nil)!
        XCTAssertLessThanOrEqual(long.label.count, 50)
        XCTAssertTrue(long.label.hasSuffix("…"))
        XCTAssertTrue(long.sent.contains(t))
    }

    func testAttachedAgentsGoAsLinesAboveTheWords() {
        let a = AgentChips.chip(title: "Go port deal and product fallbacks", ticket: 244, key: nil)!
        let b = AgentChips.chip(title: "WD-464 Manager max CPM per campaign", ticket: 225, key: nil)!
        let list = AgentChips.attach(AgentChips.attach(AgentChips.attach([], a), b), a)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(AgentChips.withAgents("what are these doing?", list),
                       "agent #244 \"Go port deal and product fallbacks\"\nagent WD-464 (#225) \"Manager max CPM per campaign\"\nwhat are these doing?")
        XCTAssertEqual(AgentChips.withAgents("", [a]), #"agent #244 "Go port deal and product fallbacks""#)
        XCTAssertEqual(AgentChips.withAgents("hi", []), "hi")
        let refs = AgentChips.split(AgentChips.withAgents("stop it", [a])).compactMap { p -> AgentChips.Ref? in
            if case let .ref(r) = p { r } else { nil }
        }
        XCTAssertEqual(refs, [AgentChips.Ref(key: nil, ticket: 244, title: "Go port deal and product fallbacks")])
    }

    func testDragCarriesTheChip() async {
        var c = AgentChips.chip(title: "Fix header", ticket: 3, key: "WD-9")!
        c.topic = "bug"; c.group = "working"; c.chatId = "abc"
        let back = await AgentChips.load([AgentChips.itemProvider(c)])
        XCTAssertEqual(back, [c])
    }
}
