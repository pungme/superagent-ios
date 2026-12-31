import XCTest
@testable import SuperAgent

final class RelayUsageTests: XCTestCase {
    func testFreeSummaryAndNote() {
        let u = RelayUsage(day: "2026-12-12", bytes: 12_000_000, limit: 500_000_000)
        XCTAssertEqual(u.summary, "12 MB of 500 MB today")
        XCTAssertFalse(u.isNearLimit)
        XCTAssertTrue(u.note.hasPrefix("Resets at midnight"))
    }

    func testNearAndOverSayWhatHappensAndSellNothing() {
        let near = RelayUsage(day: "d", bytes: 420_000_000, limit: 500_000_000)
        XCTAssertTrue(near.isNearLimit)
        XCTAssertFalse(near.isOver)
        let over = RelayUsage(day: "d", bytes: 500_000_000, limit: 500_000_000)
        XCTAssertTrue(over.isOver)
        XCTAssertTrue(over.note.contains("midnight UTC"))
        for note in [near.note, over.note] { XCTAssertFalse(note.contains("Plus")) }
    }

    func testAHigherLimitShowsInGigabytes() {
        XCTAssertEqual(RelayUsage(day: "d", bytes: 1_200_000_000, limit: 5_000_000_000).summary, "1.2 GB of 5 GB today")
    }
}
