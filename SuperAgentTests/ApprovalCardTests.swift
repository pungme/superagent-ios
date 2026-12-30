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
        XCTAssertTrue(rest.takesAnswer("a", now: at(0.6)))
        rest.saw("a", request: "1", top: 100, bottom: 200, now: at(1))
        XCTAssertTrue(rest.takesAnswer("a", now: at(1)), "a poll that moves nothing costs no tap")
        rest.saw("a", request: "1", top: 180, bottom: 280, now: at(2))
        XCTAssertFalse(rest.takesAnswer("a", now: at(2.2)), "it jumped")
        XCTAssertTrue(rest.takesAnswer("a", now: at(2.6)))
        rest.saw("a", request: "1", top: 180, bottom: 300, now: at(3))
        XCTAssertFalse(rest.takesAnswer("a", now: at(3.1)), "it grew: its buttons moved")
        rest.saw("a", request: "2", top: 180, bottom: 300, now: at(4))
        XCTAssertFalse(rest.takesAnswer("a", now: at(4.1)), "another request in the same place")
        rest.scrolling = true
        rest.saw("a", request: "2", top: 20, bottom: 140, now: at(5))
        rest.saw("b", request: "3", top: 140, bottom: 240, now: at(5))
        XCTAssertTrue(rest.takesAnswer("a", now: at(5)), "the finger moved the list: the next tap answers")
        XCTAssertFalse(rest.takesAnswer("b", now: at(5.1)), "never on screen before, scrolling or not")
        rest.forget("b")
        rest.saw("b", request: "3", top: 160, bottom: 260, now: at(5.55))
        XCTAssertTrue(rest.takesAnswer("b", now: at(5.55)), "it scrolled back in")
        rest.changed(now: at(5.6))
        rest.saw("a", request: "2", top: 140, bottom: 260, now: at(5.6))
        XCTAssertFalse(rest.takesAnswer("a", now: at(5.7)), "it changed place during a scroll")
        rest.scrolling = false
        rest.changed(now: at(5.9))
        XCTAssertTrue(rest.takesAnswer("a", now: at(6.2)), "a change that moves nothing costs no tap")
        // Judged at touch-down: a finger that rests on the button has read no more for it.
        XCTAssertFalse(rest.takesAnswer("a", now: at(6.8), down: at(5.9)), "down 0.3 s after it came to stand there")
        XCTAssertTrue(rest.takesAnswer("a", now: at(6.8), down: at(6.2)), "a slow press on a card that stood still")
        rest.saw("a", request: "4", top: 140, bottom: 260, now: at(6.9))
        XCTAssertFalse(rest.takesAnswer("a", now: at(7.8), down: at(6.8)), "another request came while the finger was down")
        // The same question drawn by another view: the old one leaving does not wipe it.
        let written = DrawnMark(), row = DrawnMark()
        rest.saw("q", request: "ask", top: 0, bottom: 50, mark: written, now: at(7))
        rest.saw("q", request: "ask", top: 0, bottom: 50, mark: row, now: at(7.1))
        rest.forget("q", mark: written)
        XCTAssertFalse(rest.takesAnswer("q", now: at(7.2)))
        rest.saw("b", request: nil, top: 0, bottom: 0, now: at(6))
        XCTAssertTrue(rest.takesAnswer("b", now: at(6)))
    }
}
