import XCTest

final class WatchProtocolTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    private func request() -> WatchRequest {
        .init(operation: .message, id: UUID(), machineId: "fake-mac", projectId: "garden", chatId: "fake-agent", text: "Plan the garden", createdAt: date)
    }
    private func summary(_ count: Int) -> CompanionSummary {
        .init(generatedAt: date, machines: [.init(id: "fake-mac", observedAt: date, connection: .connected,
            projects: [.init(id: "garden", name: "Private project name", symbol: nil)],
            items: (0..<count).map { .init(id: "agent-\($0)", projectId: "garden", requestId: "request-\($0)", state: .needsYou,
                                          updatedAt: date, title: "Private title", question: "Private question") })])
    }
    func testReceiptSurvivesPhoneRestartAndBindsExactMessage() throws {
        let first = request()
        let receipt = try WatchReceipt(first)
        let restored = try JSONDecoder().decode(WatchReceipt.self, from: JSONEncoder().encode(receipt))
        XCTAssertEqual(restored.state, .attempted)
        XCTAssertTrue(restored.matches(first))
        var changed = first; changed.text = "Different message"
        XCTAssertFalse(restored.matches(changed))
        changed = first; changed.chatId = "another-agent"
        XCTAssertFalse(restored.matches(changed))
    }
    func testReceiptContainsNoMessageText() throws {
        let receipt = try WatchReceipt(request())
        let encoded = String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
        XCTAssertFalse(encoded.contains("Plan the garden"))
    }
    func testCountsZeroOneSeventeen() {
        for n in [0, 1, 17] { XCTAssertEqual(summary(n).needsYouCount, n) }
    }
    func testBackgroundSnapshotContainsNoPrivateTextOrRequest() throws {
        let reduced = summary(17).watchCountsOnly
        let text = String(decoding: try JSONEncoder().encode(reduced), as: UTF8.self)
        XCTAssertFalse(text.contains("Private"))
        XCTAssertNil(reduced.machines[0].items[0].requestId)
        XCTAssertEqual(reduced.needsYouCount, 17)
    }
    func testFreshnessExpiresAtTwoMinutesAndRejectsFuture() {
        let machine = summary(1).machines[0]
        XCTAssertTrue(machine.isFresh(at: date.addingTimeInterval(119)))
        XCTAssertFalse(machine.isFresh(at: date.addingTimeInterval(120)))
        XCTAssertFalse(machine.isFresh(at: date.addingTimeInterval(-1)))
    }
    func testOfflineAndUnknownAreNeverFresh() {
        for state: CompanionSummary.ConnectionState in [.offline, .unknown] {
            var machine = summary(1).machines[0]; machine.connection = state
            XCTAssertFalse(machine.isFresh(at: date))
        }
    }
    func testNewSchemaRejected() {
        var value = summary(1); value.schemaVersion = 2
        XCTAssertNil(value.validated())
    }
    func testMessageRetryKeepsIdentityAndPayload() throws {
        let first = request()
        let retry = try JSONDecoder().decode(WatchRequest.self, from: JSONEncoder().encode(first))
        XCTAssertEqual(first, retry)
        XCTAssertEqual(first.localId, retry.localId)
        XCTAssertNotEqual(first.localId, request().localId)
    }
    func testMessageExpiryAndFutureRefused() {
        let value = request()
        XCTAssertTrue(value.isTimely(at: date.addingTimeInterval(299)))
        XCTAssertFalse(value.isTimely(at: date.addingTimeInterval(300)))
        XCTAssertFalse(value.isTimely(at: date.addingTimeInterval(-1)))
    }
    func testMessageBoundsAndRequiredRoute() {
        var value = request(); XCTAssertTrue(value.validMessage)
        value.text = "   "; XCTAssertFalse(value.validMessage)
        value.text = String(repeating: "ä", count: 2001); XCTAssertFalse(value.validMessage)
        value.text = "Hello"; value.machineId = nil; XCTAssertFalse(value.validMessage)
    }
    func testApprovalAndAnswerOperationsCannotDecode() {
        for operation in ["approve", "answer", "command", "key", "autoAllow", "remoteControl"] {
            XCTAssertNil(WatchRequest.Operation(rawValue: operation))
        }
    }
    func testClearedSnapshotReplacesAllCounts() {
        XCTAssertTrue(CompanionSummary.empty.watchCountsOnly.machines.isEmpty)
        XCTAssertEqual(CompanionSummary.empty.needsYouCount, 0)
    }
}
