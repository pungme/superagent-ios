import XCTest
@testable import SuperAgent

/// "Plus is on" comes from the relay only; every other combination says what is really happening.
final class PlusStatusTests: XCTestCase {
    private func r(_ tier: String?, reachable: Bool = true, store: Bool?, sent: Bool = false) -> PlusStatus {
        PlusStatus.resolve(relayTier: tier, reachable: reachable, storeHasPlus: store, justSent: sent)
    }

    func testOnlyTheRelayCanSayOn() {
        XCTAssertEqual(r("plus", store: true), .active(until: nil))
        XCTAssertEqual(r("plus", store: nil), .active(until: nil))
        XCTAssertNotEqual(r("free", store: true), .active(until: nil))
        XCTAssertNotEqual(r(nil, store: true), .active(until: nil))
        XCTAssertNotEqual(r(nil, store: true, sent: true), .active(until: nil))
    }

    func testPurchaseJustHandedOverIsSwitchingNotOn() {
        XCTAssertEqual(r("free", store: true, sent: true), .switching)
        XCTAssertEqual(r("free", store: true, sent: false), .notOn)
    }

    func testPaidButMacUnreachableIsAConnectionProblem() {
        XCTAssertEqual(r(nil, reachable: false, store: true), .offline)
        XCTAssertEqual(r(nil, reachable: true, store: true), .checking)
    }

    func testUnknownAppStoreAnswerIsChecking() {
        XCTAssertEqual(r("free", store: nil), .checking)
        XCTAssertEqual(r(nil, reachable: false, store: nil), .checking)
    }

    func testNoSubscriptionOffersPlusEvenOffline() {
        XCTAssertEqual(r("free", store: false), .free)
        XCTAssertEqual(r(nil, reachable: false, store: false), .free)
    }

    func testEndedSubscriptionIsExplainedNotHidden() {
        let text = PlusStore.explain(VerifierError(status: 200, message: "subscription has ended"), what: "switch Plus on")
        XCTAssertTrue(text.contains("has ended"))
    }
}
