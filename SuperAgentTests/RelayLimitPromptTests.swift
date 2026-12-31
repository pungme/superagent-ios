import XCTest
@testable import SuperAgent

final class RelayLimitPromptTests: XCTestCase {
    private let spent = RelayUsage(day: "today", bytes: 500_000_000, limit: 500_000_000)

    func testLimitIsReachedByUsageOrByTheRelaysWord() {
        XCTAssertTrue(RelayLimitPrompt.isExhausted(state: .connected, usage: spent))
        var before = spent
        before.bytes = 499_999_999
        XCTAssertFalse(RelayLimitPrompt.isExhausted(state: .connected, usage: before))
        XCTAssertTrue(RelayLimitPrompt.isExhausted(state: .quotaExhausted, usage: before))
        // A phone that connects after the lock gets no usage at all.
        XCTAssertTrue(RelayLimitPrompt.isExhausted(state: .quotaExhausted, usage: nil))
    }

    func testReconnectQuotaFrameCarriesUsage() {
        let usage = RelayLimitPrompt.offlineUsage(#"{"t":"offline","reason":"quota","tier":"free","bytes":500000000,"limit":500000000}"#)
        XCTAssertEqual(usage?.isOver, true)
        XCTAssertNil(RelayLimitPrompt.offlineUsage(#"{"t":"offline","reason":"quota"}"#))
    }

    func testProviderQuotaAndNetworkErrorsAreNotTheRelayLimit() {
        for state: Connection.State in [.failed("quota"), .failed("429"), .failed("network"), .machineOffline, .connecting] {
            XCTAssertFalse(RelayLimitPrompt.isExhausted(state: state, usage: nil))
        }
        XCTAssertNil(RelayLimitPrompt.offlineState(#"{"t":"error","reason":"quota","message":"offline"}"#))
        XCTAssertNil(RelayLimitPrompt.offlineState("offline quota"))
        XCTAssertEqual(RelayLimitPrompt.offlineState(#"{"t":"offline","reason":"quota"}"#), .quotaExhausted)
        XCTAssertEqual(RelayLimitPrompt.offlineState(#"{"t":"offline","message":"quota"}"#), .machineOffline)
    }
}
