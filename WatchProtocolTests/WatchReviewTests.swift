import XCTest
import Foundation

final class WatchReviewTests: XCTestCase {
    func testMissingAndUnknownPermissionCannotSend() throws {
        XCTAssertThrowsError(try JSONDecoder().decode(WatchSendPermission.self, from: Data("{}".utf8)))
        XCTAssertFalse(WatchSendPermission(version: 2, allowed: true).permitsSend)
        XCTAssertFalse(WatchSendPermission(version: 1, allowed: false).permitsSend)
        XCTAssertTrue(WatchSendPermission(version: 1, allowed: true).permitsSend)
        XCTAssertFalse(WatchSendPermission.knownState(nil))
        XCTAssertFalse(WatchSendPermission.knownState("new-state"))
    }
    func testOnlyTheMacsOwnRefusalCountsAsNotSent() {
        for code in ["unavailable", "not-found", "bad-params"] { XCTAssertTrue(WatchSendPermission.refusedBeforeSending(code: code)) }
        for code in ["timeout", "dropped", "internal"] { XCTAssertFalse(WatchSendPermission.refusedBeforeSending(code: code)) }
    }
    func testNavigationNeedsExactRouteAndExpires() {
        var r = WatchRequest(operation: .openOnPhone, id: UUID(), machineId: "fake", projectId: "garden", chatId: "agent", createdAt: Date())
        XCTAssertTrue(r.validNavigation)
        XCTAssertFalse(r.isTimely(at: r.createdAt.addingTimeInterval(301)))
        r.projectId = ""
        XCTAssertFalse(r.validNavigation)
    }
    func testDatesBeforeTodayIncludeCalendarDate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-172800)
        XCTAssertEqual(WatchDates.label(now, now: now), now.formatted(date: .omitted, time: .shortened))
        XCTAssertEqual(WatchDates.label(old, now: now), old.formatted(date: .abbreviated, time: .shortened))
    }
}
