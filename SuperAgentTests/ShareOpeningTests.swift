import XCTest
@testable import SuperAgent

@MainActor
final class ShareOpeningTests: XCTestCase {
    private func list(_ id: String, conductors: Int) -> Connection {
        let c = Connection(machine: PairedMachine(id: "opening-" + id, name: id, relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        c.tree = [WireGroup(id: "g", name: "Projects", color: "", workspaces: (0..<max(1, conductors)).map {
            WireWorkspace(id: "w\($0)", name: "Project \($0)", path: "/project\($0)", kind: "code", status: .idle, spaceId: "s\($0)")
        })]
        c.chats = (0..<conductors).map {
            var chat = WireChat(id: "main\($0)", workspaceId: "w\($0)", title: "Main", updatedAt: Double($0), live: false)
            chat.conductor = "main"
            return chat
        }
        c.chats.append(WireChat(id: "chat", workspaceId: "w0", title: "Notes", updatedAt: 50, live: false))
        return c
    }

    func testTwoConductorsAcrossWorkspacesStartUnselectedDespiteLastUsed() {
        let c = list("a", conductors: 2)
        let opening = ShareOpening(lists: [c], last: c.machine.id + "|main0")
        XCTAssertTrue(opening.listFirst)
        XCTAssertNil(opening.target)
        XCTAssertTrue(opening.connection === c)
    }

    func testOneConductorKeepsLastUsedChatAndStartsOnForm() {
        let c = list("a", conductors: 1)
        let opening = ShareOpening(lists: [c], last: c.machine.id + "|chat")
        XCTAssertFalse(opening.listFirst)
        XCTAssertEqual(opening.target?.chatId, "chat")
    }

    func testNoConductorKeepsExistingFallbackAndNoListHasNoTarget() {
        let c = list("a", conductors: 0)
        let opening = ShareOpening(lists: [c], last: nil)
        XCTAssertFalse(opening.listFirst)
        XCTAssertEqual(opening.target?.chatId, "chat")
        let empty = ShareOpening(lists: [], last: nil)
        XCTAssertFalse(empty.listFirst)
        XCTAssertNil(empty.target)
        XCTAssertNil(empty.connection)
    }

    func testTwoMacsCountTogetherAndKeepLastMacForBrowsingOnly() {
        let a = list("a", conductors: 1), b = list("b", conductors: 1)
        let opening = ShareOpening(lists: [a, b], last: b.machine.id + "|main0")
        XCTAssertTrue(opening.listFirst)
        XCTAssertNil(opening.target)
        XCTAssertTrue(opening.connection === b)
    }

    func testDeletedLastPlaceFallsBackAndOrphanConductorDoesNotCount() {
        let c = list("a", conductors: 2)
        c.tree[0].workspaces.removeLast()
        let opening = ShareOpening(lists: [c], last: c.machine.id + "|deleted")
        XCTAssertFalse(opening.listFirst)
        XCTAssertEqual(opening.target?.chatId, "main0")
    }

    func testArchivedProjectDoesNotAddAnUnavailableConductor() {
        let c = list("a", conductors: 2)
        c.tree[0].workspaces[1].archived = true
        XCTAssertFalse(ShareOpening(lists: [c], last: nil).listFirst)
    }

    func testFreshListCannotChangeOpeningDecisionOrSavedSelection() {
        let c = list("a", conductors: 1)
        let opening = ShareOpening(lists: [c], last: c.machine.id + "|chat")
        c.chats = list("fresh", conductors: 2).chats
        c.tree = list("fresh", conductors: 2).tree
        XCTAssertFalse(opening.listFirst)
        XCTAssertEqual(opening.target?.chatId, "chat")
        let multiple = ShareOpening(lists: [c], last: nil)
        c.chats = []
        XCTAssertTrue(multiple.listFirst)
        XCTAssertNil(multiple.target)
    }
}
