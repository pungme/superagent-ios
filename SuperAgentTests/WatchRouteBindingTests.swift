import XCTest
@testable import SuperAgent

final class WatchRouteBindingTests: XCTestCase {
    func testRequestIdentityIncludesOriginalMachine() {
        var first = RequestToAnswer(chatId: "same-chat", approval: .init(requestId: "same-request", preview: ""))
        first.machineId = "fake-mac-a"
        var second = first
        second.machineId = "fake-mac-b"
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.machineId, "fake-mac-a")
    }
}
