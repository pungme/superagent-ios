import XCTest
@testable import SuperAgent

/// Letting an agent use the Mac needs Face ID on the phone before its yes.
final class ApprovalCardTests: XCTestCase {
    func testOnlyUsingTheMacNeedsFaceIdFirst() {
        XCTAssertTrue(ApprovalCard.isMacOnly("mcp__cove-browser__computer_use"))
        for other in ["Bash", "Write", "mcp__cove-browser__mail_send", "mcp__cove-browser__computer_state", ""] {
            XCTAssertFalse(ApprovalCard.isMacOnly(other), other)
        }
    }
}

final class AnswerRestTests: XCTestCase {
    /// What `AnswerRest` lets through; the real card in the real list: `AnswerUnderTheFingerUITests`.
    @MainActor
    func testACardThatJustMovedTakesNoAnswer() {
        let rest = AnswerRest(), t = Date()
        func at(_ s: Double) -> Date { t.addingTimeInterval(s) }
        rest.saw("a", request: "1", top: 100, bottom: 200, now: at(0))
        XCTAssertFalse(rest.takesAnswer("a", now: at(0.1)), "it only just came")
        XCTAssertTrue(rest.takesAnswer("a", now: at(0.5)))
        rest.saw("a", request: "1", top: 100, bottom: 200, now: at(1))
        XCTAssertTrue(rest.takesAnswer("a", now: at(1)), "a poll that moves nothing costs no tap")
        rest.saw("a", request: "1", top: 180, bottom: 280, now: at(2))
        XCTAssertFalse(rest.takesAnswer("a", now: at(2.2)), "it jumped")
        XCTAssertTrue(rest.takesAnswer("a", now: at(2.5)))
        rest.saw("a", request: "1", top: 180, bottom: 300, now: at(3))
        XCTAssertFalse(rest.takesAnswer("a", now: at(3.1)), "it grew: its buttons moved")
        rest.saw("a", request: "2", top: 180, bottom: 300, now: at(4))
        XCTAssertFalse(rest.takesAnswer("a", now: at(4.1)), "another request in the same place")
        rest.scrolling = true
        rest.saw("a", request: "2", top: 20, bottom: 140, now: at(5))
        rest.saw("b", request: "3", top: 140, bottom: 240, now: at(5))
        rest.scrolling = false
        XCTAssertTrue(rest.takesAnswer("a", now: at(5)), "the finger moved the list: the next tap answers")
        XCTAssertTrue(rest.takesAnswer("b", now: at(5)))
        rest.saw("b", request: nil, top: 0, bottom: 0, now: at(6))
        XCTAssertTrue(rest.takesAnswer("b", now: at(6)))
    }
}
