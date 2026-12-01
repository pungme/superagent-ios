import XCTest
@testable import SuperAgent

/// The phone's Remove Conductor sheet says what the Mac's does (desktop shared/conductor-remove.test.ts).
final class ConductorRemoveTests: XCTestCase {
    func testWordsMatchTheMac() {
        let w = ConductorRemove.words(name: "wepush", agents: 17, running: 2, today: date(2026, 12, 1))
        XCTAssertEqual(w.title, "Remove the Conductor from wepush?")
        XCTAssertEqual(w.stays[0], "wepush and all its chats stay.")
        XCTAssertTrue(w.stays[1].hasPrefix("Its 17 agents become ordinary chats"))
        XCTAssertTrue(w.stays[2].contains("\"Earlier Conductor (Dec 1)\""))
        XCTAssertEqual(w.runningHead, "2 agents are working and will keep going:")
        XCTAssertEqual(w.confirm, "Remove Conductor")
        XCTAssertEqual(w.done, "Removed the Conductor from wepush")
    }

    func testOneAgentNoneRunningAndNoName() {
        XCTAssertTrue(ConductorRemove.words(name: "x", agents: 1, running: 0).stays[1].hasPrefix("Its 1 agent becomes"))
        XCTAssertNil(ConductorRemove.words(name: "x", agents: 1, running: 0).runningHead)
        XCTAssertEqual(ConductorRemove.words(name: "x", agents: 0, running: 1).runningHead, "1 agent is working and will keep going:")
        XCTAssertEqual(ConductorRemove.words(name: "  ", agents: 0, running: 0).title, "Remove the Conductor from this project?")
    }

    func testOfferedOnlyFromAMacThatCanDoIt() {
        XCTAssertEqual(ConductorRemove.level, 10)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }
}
