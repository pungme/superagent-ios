import XCTest
@testable import SuperAgent

/// A closed agent's countdown to the Mac's automatic cleanup, in the same words and cases as the
/// Mac's `shared/conductor-cleanup.test.ts` ("the closed card says when the cleanup deletes it").
final class ConductorCleanupWordsTests: XCTestCase {
    private let cal = Calendar.current
    private func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }
    private func ms(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }

    func testCalendarDays() {
        let now = at(3, 14)
        XCTAssertEqual(ConductorCleanupWords.deletesLabel(at: ms(at(3, 23)), now: now), "deletes today")
        XCTAssertEqual(ConductorCleanupWords.deletesLabel(at: ms(at(4, 0, 30)), now: now), "deletes tomorrow")
        XCTAssertEqual(ConductorCleanupWords.deletesLabel(at: ms(at(4, 23)), now: now), "deletes tomorrow")
        XCTAssertEqual(ConductorCleanupWords.deletesLabel(at: ms(at(8, 9)), now: now), "deletes in 5 days")
        XCTAssertEqual(ConductorCleanupWords.deletesLabel(at: ms(at(3, 10)), now: now), "deletes soon")
    }

    func testBeforeTheFirstOK() {
        let now = at(3, 14)
        XCTAssertEqual(ConductorCleanupWords.deletesLabel(at: ms(at(3, 10)), now: now, asks: true), "waits for your OK")
        XCTAssertEqual(ConductorCleanupWords.deletesLabel(at: ms(at(8, 9)), now: now, asks: true), "deletes in 5 days")
    }

    func testRuleLine() {
        XCTAssertEqual(ConductorCleanupWords.closedRuleLine(days: 30), "Closed agents are deleted after 30 days")
        XCTAssertEqual(ConductorCleanupWords.closedRuleLine(days: 7, asks: true), "Closed agents are deleted after 7 days (asks first)")
        XCTAssertEqual(ConductorCleanupWords.closedRuleLine(days: 0), "Kept until you delete them")
    }

    func testCardWord() throws {
        let now = at(3, 14)
        let json = #"{"chatId":"a","title":"t","summary":"","status":"closed","updatedAt":1,"deletesAt":\#(ms(at(15, 9)))}"#
        var s = try JSONDecoder().decode(WireConductorSession.self, from: Data(json.utf8))
        XCTAssertEqual(ConductorCleanupWords.word(for: s, days: 30, asks: false, now: now), "deletes in 12 days")
        // Off, or a Mac too old to say: nothing.
        XCTAssertNil(ConductorCleanupWords.word(for: s, days: 0, asks: false, now: now))
        XCTAssertNil(ConductorCleanupWords.word(for: s, days: nil, asks: false, now: now))
        // Kept beats the countdown.
        s.keptReason = "kept: unmerged work"
        XCTAssertEqual(ConductorCleanupWords.word(for: s, days: 30, asks: false, now: now), "kept: unmerged work")
        // An open agent never shows it.
        s.status = "idle"
        XCTAssertNil(ConductorCleanupWords.word(for: s, days: 30, asks: false, now: now))
    }
}
