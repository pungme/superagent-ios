import XCTest
@testable import SuperAgent

final class AgentTodosTests: XCTestCase {
    func testProgressCarriesTheTodoCount() throws {
        let json = #"{"pct":50,"source":"tasks","detail":"3 of 7 tasks","done":3,"total":7,"items":[{"text":"a","status":"completed"},{"text":"b","status":"in_progress"}]}"#
        let p = try JSONDecoder().decode(WireProgress.self, from: Data(json.utf8))
        XCTAssertEqual(p.todoWords, "3 of 7 done")
        XCTAssertEqual(p.items?.count, 2)
        // An older Mac sends none of it.
        let old = try JSONDecoder().decode(WireProgress.self, from: Data(#"{"pct":50}"#.utf8))
        XCTAssertNil(old.todoWords)
    }

    func testAgentTodosToolFeedsTheChatsTasks() {
        let task = TaskInfo(todos: [.init(text: "Read", status: "completed"), .init(text: "Write", status: "in_progress")])
        let ev = WireEvent(chatId: "c", seq: 1, ts: 0, data: .tool(id: "t1", name: "mcp__cove-browser__agent_todos", detail: "", task: task))
        let list = TaskList.build([ev])
        XCTAssertEqual(list.map(\.text), ["Read", "Write"])
        XCTAssertTrue(list[0].isDone)
        XCTAssertTrue(list[1].isActive)
    }
}
