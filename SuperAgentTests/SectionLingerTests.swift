import XCTest
@testable import SuperAgent

/// A card that changes section lingers in the old one for 1 s, then is released with an arrival highlight
/// (the Mac's shared/section-linger.test.ts, same cases).
final class SectionLingerTests: XCTestCase {
    private func s(_ id: String, _ status: String, state: String? = nil) -> WireConductorSession {
        var x = WireConductorSession(chatId: id, title: id, ticket: nil, summary: "", status: status, updatedAt: 1)
        x.state = state
        return x
    }
    private let t0 = Date(timeIntervalSince1970: 1000)
    private func at(_ ms: Int) -> Date { t0.addingTimeInterval(Double(ms) / 1000) }

    func testFirstListShowsAsItIs() {
        var l = SectionLinger()
        l.step([s("a", "needs-you")], now: t0, first: true)
        XCTAssertTrue(l.lingers.isEmpty)
    }

    func testHoldsForOneSecondThenReleasesWithAnArrival() {
        var l = SectionLinger()
        l.step([s("a", "needs-you")], now: t0, first: true)
        l.step([s("a", "working")], now: at(100))
        XCTAssertEqual(l.lingers["a"]?.to, .working)
        XCTAssertEqual(l.placed([s("a", "working")]).first?.status, "needs-you")
        l.step([s("a", "working")], now: at(1099))
        XCTAssertEqual(l.lingers.count, 1)
        l.step([s("a", "working")], now: at(1100))
        XCTAssertTrue(l.lingers.isEmpty)
        XCTAssertNotNil(l.arrived["a"])
        l.step([s("a", "working")], now: at(1100 + SectionLinger.arriveMs))
        XCTAssertTrue(l.arrived.isEmpty)
    }

    func testCardsChangingTogetherAreReleasedTogether() {
        var l = SectionLinger()
        l.step([s("a", "needs-you"), s("b", "working")], now: t0, first: true)
        l.step([s("a", "working"), s("b", "working")], now: at(1000))
        l.step([s("a", "working"), s("b", "idle", state: "done")], now: at(1120))
        l.step([s("a", "working"), s("b", "idle", state: "done")], now: at(2000))
        XCTAssertTrue(l.lingers.isEmpty)
        XCTAssertEqual(Set(l.arrived.keys), ["a", "b"])
    }

    func testKeepsTheFirstPlaceWhenItMovesAgainAndDropsItOnReturn() {
        var l = SectionLinger()
        l.step([s("a", "needs-you")], now: t0, first: true)
        l.step([s("a", "working")], now: at(10))
        l.step([s("a", "idle", state: "waiting")], now: at(20))
        XCTAssertEqual(l.lingers["a"]?.fromGroup, .needsYou)
        XCTAssertEqual(l.lingers["a"]?.to, .idle)
        l.step([s("a", "needs-you")], now: at(30))
        XCTAssertTrue(l.lingers.isEmpty)
    }

    func testReducedMotionClosedAndGoneNeverLinger() {
        var l = SectionLinger()
        l.step([s("a", "needs-you")], now: t0, first: true)
        l.step([s("a", "working")], now: at(10), reduced: true)
        XCTAssertTrue(l.lingers.isEmpty)
        l = SectionLinger()
        l.step([s("a", "needs-you")], now: t0, first: true)
        l.step([s("a", "closed")], now: at(10))
        XCTAssertTrue(l.lingers.isEmpty)
        l = SectionLinger()
        l.step([s("a", "needs-you")], now: t0, first: true)
        l.step([s("a", "working")], now: at(10))
        l.step([], now: at(20))
        XCTAssertTrue(l.lingers.isEmpty)
    }
}
