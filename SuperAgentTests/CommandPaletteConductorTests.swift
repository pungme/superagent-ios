import XCTest
@testable import SuperAgent

/// ⌘K knows the Conductors, as on the Mac (shared/palette-conductor.ts): Needs you first, the
/// Conductors with their counts, and an Ask row that sends the query to the right Main.
final class CommandPaletteConductorTests: XCTestCase {
    private func chat(_ id: String, _ ws: String, _ title: String, conductor: String? = nil, ago: Double = 0) -> WireChat {
        var c = WireChat(id: id, workspaceId: ws, title: title, updatedAt: 1_000_000 - ago, live: false, preview: nil)
        c.conductor = conductor
        return c
    }

    private let ws = [WireWorkspace(id: "w1", name: "wepush", path: "/w", kind: "app", status: .idle),
                      WireWorkspace(id: "w2", name: "landing", path: "/l", kind: "app", status: .idle)]

    private var data: ([WireChat], [WireConductorOverview]) {
        let chats = [chat("m1", "w1", "Conductor", conductor: "main"), chat("a1", "w1", "WD-301 Fix rounding", conductor: "session"),
                     chat("m2", "w2", "Conductor", conductor: "main"), chat("c9", "w2", "Plain chat", ago: 5)]
        var o1 = WireConductorOverview(workspaceId: "w1", name: "wepush", mainChatId: "m1", total: 3, needsYou: 1, working: 2)
        o1.agents = [WireOverviewAgent(chatId: "a1", title: "Fix rounding", ticket: 301, key: "WD-301", state: "needs-you", icon: nil)]
        let o2 = WireConductorOverview(workspaceId: "w2", name: "landing", mainChatId: "m2", total: 2, needsYou: 0, working: 1)
        return (chats, [o1, o2])
    }

    func testEmptyBoxLeadsWithNeedsYouAndListsConductors() {
        let (chats, cond) = data
        let items = CommandPaletteModel.items(query: "", chats: chats, workspaces: ws, current: nil, conductors: cond, allChats: chats)
        XCTAssertEqual(items.first?.section, .needs)
        XCTAssertEqual(items.first?.title, "WD-301 Fix rounding")
        let conductors = items.filter { $0.section == .conductors }
        XCTAssertEqual(conductors.map(\.title), ["wepush", "landing"])
        XCTAssertEqual(conductors.first?.subtitle, "Conductor · 1 needs you · 2 working")
        XCTAssertFalse(items.contains { $0.section == .recent && $0.id == "chat:a1" }, "an agent that needs you is not listed twice")
    }

    func testAskGoesToTheConductorTheQueryNames() {
        let (chats, cond) = data
        let items = CommandPaletteModel.items(query: "landing ship the hero", chats: chats, workspaces: ws, current: ws[0], conductors: cond, allChats: chats)
        guard let ask = items.last, case let .ask(main, text) = ask.action else { return XCTFail("an Ask row comes last") }
        XCTAssertEqual(main.id, "m2")
        XCTAssertEqual(text, "landing ship the hero")
        XCTAssertEqual(ask.title, "Ask the landing Conductor")
    }

    func testAskFallsBackToTheConductorYouAreIn() {
        let (chats, cond) = data
        let items = CommandPaletteModel.items(query: "status?", chats: chats, workspaces: ws, current: ws[0], conductors: cond, allChats: chats)
        guard case let .ask(main, _) = items.last?.action else { return XCTFail("an Ask row") }
        XCTAssertEqual(main.id, "m1")
    }
}
