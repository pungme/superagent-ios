import Foundation
import Testing
@testable import SuperAgent

/// "When new normal chat in a different workspace, it create a new chat in another workspace" (2026-12-26).
/// The phone shows Hobby while the Mac shows Work: a chat with no project made on the phone is Hobby's.
@MainActor
@Suite(.serialized)
struct NewChatWorkspaceTests {
    typealias Fake = DirectLinkTests.Fake
    typealias Made = DirectLinkTests.Made
    typealias Mac = DirectLinkTests.Mac
    private let desk = "__desktop_chat__"

    private func settle(_ ms: Int = 60) async { try? await Task.sleep(for: .milliseconds(ms)) }

    private func connected() async throws -> (Connection, Mac) {
        Connection.directEnabled = false
        let machine = PairedMachine(id: "space-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid", deviceId: "d",
                                    secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let c = Connection(machine: machine)
        let made = Made()
        c._makeTransport = { emit in let f = Fake(host: nil, keys: nil, emit: emit); made.add(f); return f }
        c.connect()
        let mac = Mac(made.relay[0], machine)
        made.relay[0].emit(.opened)
        try mac.welcome()
        await settle()
        // Its own loose chats: cf1 in Hobby, cf2 in Work, cf3 and cf4 in WePush.
        c.seedHarnessSpaces(now: 1)
        c.selectSpace("hobby")
        _ = mac.heard()
        return (c, mac)
    }
    private func asked(_ mac: Mac, _ method: String) -> [(id: String, params: [String: Any])] {
        mac.heard().filter { $0["method"] as? String == method }
            .map { ($0["id"] as! String, $0["params"] as? [String: Any] ?? [:]) }
    }
    private func shown(_ c: Connection, _ space: String) -> [String] {
        c.selectSpace(space)
        return c.visibleChats.map(\.id)
    }

    @Test func theMacIsToldTheWorkspaceOnThePhone() async throws {
        let (c, mac) = try await connected()
        defer { c.disconnect() }
        let making = Task { try await c.createChat(workspaceId: desk) }
        await settle()
        let ask = asked(mac, "chat.create")
        #expect(ask.count == 1)
        #expect(ask[0].params["spaceId"] as? String == "hobby")
        // Another workspace is picked before the Mac answers.
        c.selectSpace("wepush")
        try mac.say(["t": "res", "id": ask[0].id, "ok": true, "result": ["chatId": "n1", "spaceId": "hobby"]])
        #expect(try await making.value == "n1")
        #expect(asked(mac, "chat.moveSpace").isEmpty)
        #expect(shown(c, "hobby") == ["cf1", "n1"])
        #expect(shown(c, "wepush") == ["cf3", "cf4"])
        #expect(shown(c, "default") == ["cf2"])
    }

    /// It answers no workspace: it put the chat in its own, so the phone moves it, once.
    @Test func aMacFromBeforeHasTheChatMoved() async throws {
        let (c, mac) = try await connected()
        defer { c.disconnect() }
        let making = Task { try await c.createChat(workspaceId: desk) }
        await settle()
        let ask = try #require(asked(mac, "chat.create").first)
        try mac.say(["t": "res", "id": ask.id, "ok": true, "result": ["chatId": "n1"]])
        await settle()
        let moves = asked(mac, "chat.moveSpace")
        #expect(moves.count == 1)
        #expect(moves.first?.params["spaceId"] as? String == "hobby")
        try mac.answer(try #require(moves.first).id)
        _ = try await making.value
        #expect(shown(c, "hobby") == ["cf1", "n1"])
        #expect(shown(c, "default") == ["cf2"])
    }

    /// The move fails: an error, and the next try moves that same empty chat instead of making another.
    @Test func aFailedMoveLeavesOneChatHoweverOftenItIsTried() async throws {
        let (c, mac) = try await connected()
        defer { c.disconnect() }
        func answerMove(_ ok: Bool) throws {
            let move = try #require(asked(mac, "chat.moveSpace").first)
            #expect(move.params["chatId"] as? String == "n1")
            if ok { try mac.answer(move.id) }
            else { try mac.say(["t": "res", "id": move.id, "ok": false, "error": ["code": "unavailable", "message": "no"]]) }
        }
        let first = Task { try await c.createChat(workspaceId: desk) }
        await settle()
        try mac.say(["t": "res", "id": try #require(asked(mac, "chat.create").first).id, "ok": true, "result": ["chatId": "n1"]])
        await settle()
        try answerMove(false)
        await #expect(throws: RpcError.self) { try await first.value }
        let second = Task { try await c.createChat(workspaceId: desk) }
        await settle()
        try answerMove(false)
        await #expect(throws: RpcError.self) { try await second.value }
        let third = Task { try await c.createChat(workspaceId: desk) }
        await settle()
        try answerMove(true)
        #expect(try await third.value == "n1")
        #expect(asked(mac, "chat.create").isEmpty)
        #expect(shown(c, "hobby") == ["cf1", "n1"])
        // That one is in use now: the next is a new chat.
        c.selectSpace("hobby")
        let next = Task { try await c.createChat(workspaceId: desk) }
        await settle()
        let ask = try #require(asked(mac, "chat.create").first)
        try mac.say(["t": "res", "id": ask.id, "ok": true, "result": ["chatId": "n2", "spaceId": "hobby"]])
        #expect(try await next.value == "n2")
    }

    /// A project's chat follows its project: no workspace is named and nothing is moved.
    @Test func aProjectChatNamesNoWorkspace() async throws {
        let (c, mac) = try await connected()
        defer { c.disconnect() }
        let making = Task { try await c.createChat(workspaceId: "w1") }
        await settle()
        let ask = try #require(asked(mac, "chat.create").first)
        #expect(ask.params["spaceId"] == nil)
        try mac.say(["t": "res", "id": ask.id, "ok": true, "result": ["chatId": "n1"]])
        _ = try await making.value
        #expect(asked(mac, "chat.moveSpace").isEmpty)
    }
}
