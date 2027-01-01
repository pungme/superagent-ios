import Foundation
import Testing
@testable import SuperAgent

@MainActor
@Suite(.serialized)
struct StartSessionTests {
    @Test func aHalfMadeProjectInAnotherSpaceOpensOneChat() async throws {
        let c = Connection.sidebarHarness()
        c.seedHarnessSpaces(now: 1)
        c.selectSpace("default")
        var project = try #require(c.tree.flatMap(\.workspaces).first)
        project.id = "half-made"
        project.spaceId = "wepush"
        project.archived = false
        c.tree = [WireGroup(id: "g", name: "Projects", color: "#888888", workspaces: [project])]
        c.chats = []
        #expect(c.visibleTree.flatMap(\.workspaces).isEmpty)
        let opened = try await c.firstChat(in: project.id)
        #expect(opened.workspaceId == project.id)
        #expect(c.currentSpaceId == "wepush")
        #expect(c.visibleChats.map(\.id) == [opened.id])
        #expect(try await c.firstChat(in: project.id).id == opened.id)
        #expect(c.chats.count == 1)
    }

    @Test func anExistingChatInAnotherSpaceIsReused() async throws {
        let c = Connection.sidebarHarness()
        c.seedHarnessSpaces(now: 1)
        var project = try #require(c.tree.flatMap(\.workspaces).first)
        project.id = "existing-project"
        project.spaceId = "wepush"
        project.archived = false
        c.tree = [WireGroup(id: "g", name: "Projects", color: "#888888", workspaces: [project])]
        c.chats = []
        let first = try await c.firstChat(in: project.id)
        c.selectSpace("default")
        let again = try await c.firstChat(in: project.id)
        #expect(again.id == first.id)
        #expect(c.currentSpaceId == "wepush")
        #expect(c.chats.count == 1)
    }

    @Test func missingAndArchivedProjectsSayWhyWithoutCreatingAChat() async throws {
        let c = Connection.sidebarHarness()
        c.chats = []
        await #expect(throws: RpcError.self) { try await c.firstChat(in: "missing") }
        await #expect(throws: RpcError.self) { try await c.firstChat(in: "") }
        var project = try #require(c.tree.flatMap(\.workspaces).first)
        project.archived = true
        c.tree = [WireGroup(id: "g", name: "Projects", color: "#888888", workspaces: [project])]
        await #expect(throws: RpcError.self) { try await c.firstChat(in: project.id) }
        #expect(c.chats.isEmpty)
    }

    @Test func aMissingChatIsAnErrorInsteadOfASilentOpen() throws {
        let c = Connection.sidebarHarness()
        #expect(throws: RpcError.self) { try c.chatToOpen("missing") }
    }
}
