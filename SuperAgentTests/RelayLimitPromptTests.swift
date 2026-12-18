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
        // No usage at all is the cold start, covered by testColdStartAtLimitWithoutPlanOffersUpgrade.
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: nil, lastKnownTier: "plus"))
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

    func testColdStartAtLimitWithoutPlanOffersUpgrade() {
        // What the relay really sends to a phone that connects after the lock: no usage, no plan.
        let frame = #"{"t":"offline","reason":"quota"}"#
        XCTAssertEqual(RelayLimitPrompt.offlineState(frame), .quotaExhausted)
        XCTAssertNil(RelayLimitPrompt.offlineUsage(frame))
        XCTAssertTrue(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: nil, lastKnownTier: nil))
        XCTAssertTrue(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: nil, lastKnownTier: "free"))
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: nil, lastKnownTier: "plus"))
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: nil, lastKnownTier: "future-plan"))
        // Today's usage outranks the remembered plan.
        XCTAssertTrue(RelayLimitPrompt.offersUpgrade(state: .quotaExhausted, usage: free, lastKnownTier: "plus"))
        // Not at the limit, or another kind of outage: nothing to sell.
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .machineOffline, usage: nil, lastKnownTier: nil))
        XCTAssertFalse(RelayLimitPrompt.offersUpgrade(state: .failed("quota"), usage: nil, lastKnownTier: nil))
    }

    func testRememberedTierIsPerMachine() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "RelayLimitPromptTests"))
        defaults.removePersistentDomain(forName: "RelayLimitPromptTests")
        RelayLimitPrompt.rememberTier("plus", machineId: "mac-a", defaults: defaults)
        XCTAssertEqual(RelayLimitPrompt.rememberedTier(machineId: "mac-a", defaults: defaults), "plus")
        XCTAssertNil(RelayLimitPrompt.rememberedTier(machineId: "mac-b", defaults: defaults))
        RelayLimitPrompt.rememberTier("free", machineId: "mac-a", defaults: defaults)
        XCTAssertEqual(RelayLimitPrompt.rememberedTier(machineId: "mac-a", defaults: defaults), "free")
        defaults.removePersistentDomain(forName: "RelayLimitPromptTests")
    }
}
