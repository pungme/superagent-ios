import XCTest
@testable import SuperAgent

/// The Conductor's chat opens as the Conductor: who waits for you is one amber line, never an agent's card on top.
final class ConductorNeedsLineTests: XCTestCase {
    func testOneAgentIsNamed() {
        XCTAssertEqual(ConductorSummary.needsLine(count: 1, first: "Darken the footer"), "Darken the footer needs you")
    }
    func testOneUntitledAgentIsCounted() {
        XCTAssertEqual(ConductorSummary.needsLine(count: 1, first: nil), "1 needs your decision")
        XCTAssertEqual(ConductorSummary.needsLine(count: 1, first: ""), "1 needs your decision")
    }
    func testSeveralAreCounted() {
        XCTAssertEqual(ConductorSummary.needsLine(count: 4, first: "Darken the footer"), "4 need your decision")
    }
}
