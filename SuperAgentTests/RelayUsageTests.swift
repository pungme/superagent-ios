import XCTest
@testable import SuperAgent

final class RelayUsageTests: XCTestCase {
    func testFreeSummaryAndNote() {
        let u = RelayUsage(day: "2026-12-12", bytes: 12_000_000, limit: 500_000_000)
        XCTAssertEqual(u.summary, "12 MB of 500 MB today")
        XCTAssertFalse(u.isNearLimit)
        XCTAssertTrue(u.note.hasPrefix("Resets at midnight"))
    }

    func testNothingIsSoldWhileThereIsNothingToBuy() {
        RelayUsage.plusForSale = false
        let near = RelayUsage(day: "d", bytes: 420_000_000, limit: 500_000_000)
        XCTAssertFalse(near.note.contains("Plus"))
        let over = RelayUsage(day: "d", bytes: 500_000_000, limit: 500_000_000)
        XCTAssertFalse(over.note.contains("Plus"))
        XCTAssertTrue(over.note.contains("midnight UTC"))
    }

    func testNearAndOverPointAtPlus() {
        RelayUsage.plusForSale = true
        defer { RelayUsage.plusForSale = false }
        let near = RelayUsage(day: "d", bytes: 420_000_000, limit: 500_000_000)
        XCTAssertTrue(near.isNearLimit)
        XCTAssertFalse(near.isOver)
        XCTAssertTrue(near.note.contains("5 GB"))
        let over = RelayUsage(day: "d", bytes: 500_000_000, limit: 500_000_000)
        XCTAssertTrue(over.isOver)
        XCTAssertTrue(over.note.contains("midnight UTC"))
        XCTAssertTrue(over.note.contains("Plus"))
    }

    func testPlusUsesGigabytesAndNeverUpsells() {
        let u = RelayUsage(day: "d", bytes: 1_200_000_000, limit: 5_000_000_000, tier: "plus")
        XCTAssertEqual(u.summary, "1.2 GB of 5 GB today")
        XCTAssertTrue(u.isPlus)
        XCTAssertEqual(u.note, "Superagent Plus. Resets at midnight UTC.")
    }
}
