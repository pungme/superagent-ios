import XCTest
@testable import SuperAgent

final class RelayLimitPromptTests: XCTestCase {
    private let free = RelayUsage(day: "today", bytes: 500_000_000, limit: 500_000_000)

    func testExhaustedFreeRelayOffersUpgrade() {
        XCTAssertTrue(RelayLimitPrompt.offersUpgrade(state: .connected, usage: free))
        var beforeClose = free
        beforeClose.bytes = 499_999_999
        XCTAssertTrue(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: beforeClose))
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .connected, usage: beforeClose))
    }

    func testPaidAndUnknownPlansNeverUpsell() {
        var paid = free
        paid.tier = "plus"
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: paid))
        paid.tier = "future-plan"
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: paid))
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: nil))
        XCTAssertTrue(RelayLimitPrompt.isExhausted(state: .quotaExhausted, usage: nil))
    }

    func testReconnectQuotaFrameCarriesThePlanWithoutPriorUsage() {
        let usage = RelayLimitPrompt.offlineUsage(#"{"t":"offline","reason":"quota","tier":"free","bytes":500000000,"limit":500000000}"#)
        XCTAssertTrue(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: usage))
        XCTAssertNil(RelayLimitPrompt.offlineUsage(#"{"t":"offline","reason":"quota"}"#))
    }

    func testProviderQuotaAndNetworkErrorsNeverUpsell() {
        for state: Connection.State in [.failed("quota"), .failed("429"), .failed("network"), .machineOffline, .connecting] {
            XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: state, usage: nil))
        }
        XCTAssertNil(RelayLimitPrompt.offlineState(#"{"t":"error","reason":"quota","message":"offline"}"#))
        XCTAssertNil(RelayLimitPrompt.offlineState("offline quota"))
        XCTAssertEqual(RelayLimitPrompt.offlineState(#"{"t":"offline","reason":"quota"}"#), .quotaExhausted)
        XCTAssertEqual(RelayLimitPrompt.offlineState(#"{"t":"offline","message":"quota"}"#), .machineOffline)
    }
}
