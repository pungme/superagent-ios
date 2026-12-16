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
}
