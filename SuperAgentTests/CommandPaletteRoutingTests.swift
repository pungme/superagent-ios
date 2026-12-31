import XCTest
@testable import SuperAgent

@MainActor
final class CommandPaletteRoutingTests: XCTestCase {
    private func fixture() -> Connection {
        let c = Connection.sidebarHarness()
        c.seedHarnessSpaces(now: 1)
        return c
    }

    func testEveryWorkspaceChatRoutesByID() {
        let c = fixture()
        let projects = c.tree.flatMap(\.workspaces)
        for chat in c.chats {
            let start = c.spaces.first!.id
            c.selectSpace(start)
            let result = c.selectDestination(chatId: chat.id)
            XCTAssertEqual(result?.id, chat.id)
            let expected = chat.workspaceId == "__desktop_chat__"
                ? (chat.spaceId ?? start) : projects.first { $0.id == chat.workspaceId }?.spaceId
            if let expected { XCTAssertEqual(c.currentSpaceId, expected) }
        }
        let before = c.currentSpaceId
        XCTAssertNil(c.selectDestination(chatId: "removed-chat"))
        XCTAssertEqual(c.currentSpaceId, before)
    }

    func testNoMatchPrefillsExactWordsWithoutSendingAndWhitespaceDoesNot() {
        let c = fixture()
        let ws = c.tree.flatMap(\.workspaces).first!
        for query in ["", " \n\t "] {
            let rows = CommandPaletteModel.items(query: query, chats: [], workspaces: [ws], current: ws)
            XCTAssertFalse(rows.contains { if case .newDraft = $0.action { return true }; return false })
        }
        let query = "  plan a violet submarine\n"
        let rows = CommandPaletteModel.items(query: query, chats: [], workspaces: [ws], current: ws)
        guard case let .newDraft(project, text) = rows.first?.action else { return XCTFail("New chat first") }
        XCTAssertEqual(project.id, ws.id)
        XCTAssertEqual(text, query)
    }

    func testMatchingChatStaysFirstAndAsyncRowsKeepSelectionByID() {
        let c = fixture()
        let ws = c.tree.flatMap(\.workspaces).first!
        let chat = WireChat(id: "target", workspaceId: ws.id, title: "Violet submarine", updatedAt: 1, live: false)
        let rows = CommandPaletteModel.items(query: "violet", chats: [chat], workspaces: [ws], current: ws)
        guard case let .chat(found) = rows.first?.action else { return XCTFail("matching chat first") }
        XCTAssertEqual(found.id, chat.id)
        XCTAssertFalse(rows.contains { if case .newDraft = $0.action { return true }; return false })
        let other = CommandPaletteModel.items(query: "", chats: [], workspaces: [ws], current: ws)
        XCTAssertEqual(CommandPaletteModel.selectedIndex(rows[0].id, in: other + rows), other.count)
        XCTAssertEqual(CommandPaletteModel.selectedIndex(rows[0].id, in: other), -1)
    }
    func testGlobalFallbackOverviewIncludesOtherWorkspaceMains() async {
        let c = fixture()
        let rows = c.conductorRowsFromChats(allSpaces: true)
        let projectIDs = Set(c.tree.flatMap(\.workspaces).map(\.id))
        let expected = Set(c.chats.filter { $0.isConductorMain && projectIDs.contains($0.workspaceId) }.map(\.id))
        XCTAssertEqual(Set(rows.map(\.mainChatId)), expected)
        c.selectSpace(c.spaces.last!.id)
        XCTAssertEqual(Set(c.conductorRowsFromChats(allSpaces: true).map(\.mainChatId)), expected)
    }

    func testNoMatchNewChatWinsOverAskAndUnknownConductorsAreNotListed() {
        let c = fixture()
        let ws = c.tree.flatMap(\.workspaces).first!
        let main = WireChat(id: "main", workspaceId: ws.id, title: "Conductor", updatedAt: 1, live: false, conductor: "main")
        let orphan = WireChat(id: "orphan", workspaceId: "removed", title: "Conductor", updatedAt: 2, live: false, conductor: "main")
        let overview = WireConductorOverview(workspaceId: ws.id, name: ws.name, mainChatId: main.id, total: 0, needsYou: 0, working: 0)
        let rows = CommandPaletteModel.items(query: "violet submarine", chats: [main, orphan], workspaces: [ws], current: ws,
                                             conductors: [overview], allChats: [main, orphan])
        guard case .newDraft = rows.first?.action else { return XCTFail("Return must create a draft, never send an Ask") }
        let recent = CommandPaletteModel.items(query: "", chats: [main, orphan], workspaces: [ws], current: ws)
        XCTAssertFalse(recent.contains { $0.id == "chat:orphan" })
    }

    func testWhatWasSaidComesLastAndNeverTakesTheFirstRow() {
        let c = fixture()
        let ws = c.tree.flatMap(\.workspaces).first!
        let hit = WireSearchHit(chatId: "x", workspaceId: ws.id, title: nil, ts: 1, role: "user", snippet: "a violet submarine")
        let named = CommandPaletteModel.items(query: "violet submarine", chats: [], workspaces: [ws], current: ws)
        let rows = named + CommandPaletteModel.said([hit])
        guard case .newDraft = rows.first?.action else { return XCTFail("Return still starts the new chat") }
        guard case let .said(found) = rows.last?.action else { return XCTFail("what was said is listed") }
        XCTAssertEqual(found.chatId, "x")
        XCTAssertEqual(rows.last?.subtitle, "a violet submarine")
        XCTAssertEqual(rows.last?.section.rawValue, "What was said")
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

}
