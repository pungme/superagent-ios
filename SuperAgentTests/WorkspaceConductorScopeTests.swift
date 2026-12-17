import XCTest
@testable import SuperAgent

/// "The workspace still shows the Conductor of another workspace": three workspaces, each project with its own
/// Conductor. A workspace shows its projects' Conductors and agents, and nobody else's.
@MainActor
final class WorkspaceConductorScopeTests: XCTestCase {
    private let owner = ["r-wepush": "wepush", "r-site": "default", "r-film": "default", "r-garden": "hobby"]

    private func main(_ ws: String) -> WireChat {
        WireChat(id: "m-\(ws)", workspaceId: ws, title: "Conductor", updatedAt: 1, live: false, preview: nil, conductor: "main")
    }
    private func agent(_ n: Int, _ ws: String) -> WireChat {
        WireChat(id: "a\(n)", workspaceId: ws, title: "Agent \(n)", updatedAt: 1, live: false, preview: nil, conductor: "session", ticket: n)
    }
    private func ids(_ space: String, _ chats: [WireChat]) -> Set<String> {
        Set(Connection.scoped(chats, owner: owner, space: space, first: "default").map(\.id))
    }

    func testEachWorkspaceShowsOnlyItsOwnConductors() {
        let chats = owner.keys.map(main) + [agent(1, "r-wepush"), agent(2, "r-site"), agent(3, "r-garden")]
        XCTAssertEqual(ids("wepush", chats), ["m-r-wepush", "a1"])
        XCTAssertEqual(ids("default", chats), ["m-r-site", "m-r-film", "a2"])
        XCTAssertEqual(ids("hobby", chats), ["m-r-garden", "a3"])
    }

    func testAConductorOfAProjectThePhoneDoesNotKnowShowsInNoWorkspace() {
        let chats = [main("r-site"), main("w-gone"), agent(9, "w-gone")]
        for space in ["default", "wepush", "hobby"] {
            XCTAssertFalse(ids(space, chats).contains("m-w-gone"), "\(space) must not show a Conductor of an unknown project")
            XCTAssertFalse(ids(space, chats).contains("a9"))
        }
    }

    func testAPlainChatOfAnUnknownProjectStaysVisible() {
        let plain = WireChat(id: "p1", workspaceId: "w-gone", title: "Hi", updatedAt: 1, live: false, preview: nil)
        XCTAssertEqual(ids("wepush", [plain]), ["p1"], "only Conductor chats are held back; an older Mac's chats still list")
    }

    func testLooseChatsFollowTheirOwnWorkspace() {
        var loose = WireChat(id: "l1", workspaceId: "__desktop_chat__", title: "Loose", updatedAt: 1, live: false, preview: nil)
        loose.spaceId = "hobby"
        XCTAssertEqual(ids("hobby", [loose]), ["l1"])
        XCTAssertEqual(ids("wepush", [loose]), [])
    }
}
