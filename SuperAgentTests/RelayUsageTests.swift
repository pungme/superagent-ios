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

final class PlusTokenTests: XCTestCase {
    /// Vector produced by the verifier's TypeScript (appAccountTokenFor('ab' × 32)); both sides must agree.
    func testMatchesTheVerifier() {
        XCTAssertEqual(PlusToken.forMachine(String(repeating: "ab", count: 32)).uuidString.lowercased(),
                       "eb260545-bfc7-473b-a769-6323c586636d")
    }
}

final class PlusConfigTests: XCTestCase {
    func testVerifierURLMustBeHTTPS() {
        XCTAssertNil(PlusConfig.url(fromInfo: nil))
        XCTAssertNil(PlusConfig.url(fromInfo: ""))
        XCTAssertNil(PlusConfig.url(fromInfo: "http://plus.example.com"))
        XCTAssertNil(PlusConfig.url(fromInfo: "not a url"))
        XCTAssertEqual(PlusConfig.url(fromInfo: " https://plus.example.com ")?.host, "plus.example.com")
    }

    func testShippedConfigPointsAtTheRelayChecker() {
        XCTAssertEqual(PlusConfig.verifierURL?.absoluteString, "https://superagent-relay.superagent-relay.workers.dev/plus")
        XCTAssertEqual(PlusConfig.verifierURL?.appendingPathComponent("apple/transaction").path, "/plus/apple/transaction")
        XCTAssertTrue(PlusConfig.isAvailable)
    }
}
