import XCTest
@testable import SuperAgent

final class ConductorPanesTests: XCTestCase {
    func testChatIsFirstAtEveryWidth() {
        for w in stride(from: CGFloat(300), through: 1400, by: 25) {
            XCTAssertEqual(ConductorPanes.first(width: w), .chat, "width \(w)")
            XCTAssertEqual(ConductorPanes.visible(width: w).first, .chat, "width \(w)")
        }
    }

    func testNarrowShowsOnlyTheChat() {
        XCTAssertEqual(ConductorPanes.visible(width: 699), [.chat])
        XCTAssertEqual(ConductorPanes.visible(width: 320), [.chat])
    }

    func testWideShowsChatThenAgents() {
        XCTAssertEqual(ConductorPanes.visible(width: 700), [.chat, .agents])
        XCTAssertEqual(ConductorPanes.visible(width: 1200), [.chat, .agents])
    }

    func testChatWidthKeepsItsRoomAndLeavesTheAgentsTheirs() {
        for w in [CGFloat(700), 834, 1024, 1366] {
            let chat = ConductorPanes.chatWidth(in: w)
            XCTAssertGreaterThanOrEqual(chat, 320)
            XCTAssertGreaterThanOrEqual(w - chat, 320, "agents keep 320 at \(w)")
        }
    }
}
