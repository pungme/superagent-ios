import Foundation
import Testing
@testable import SuperAgent

@MainActor
struct ChatsDeltaTests {
    private func chat(_ id: String, live: Bool = false, preview: String? = nil) throws -> WireChat {
        var o: [String: Any] = ["id": id, "workspaceId": "w", "title": id, "updatedAt": 1, "live": live]
        if let preview { o["preview"] = preview }
        return try JSONDecoder().decode(WireChat.self, from: JSONSerialization.data(withJSONObject: o))
    }

    @Test func helloSaysItTakesDeltas() throws {
        let hello = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ClientFrame.hello(device: "d", token: "t", app: "ios/1", caps: ["chats-delta"]))) as? [String: Any]
        #expect(hello?["caps"] as? [String] == ["chats-delta"])
        let plain = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ClientFrame.hello(device: "d", token: "t", app: "ios/1"))) as? [String: Any]
        #expect(plain?["caps"] == nil)
    }

    @Test func chatsDeltaFrameDecodes() throws {
        let json = #"{"t":"chatsDelta","chats":[{"id":"c2","workspaceId":"w","title":"c2","updatedAt":2,"live":true}]}"#
        let frame = try JSONDecoder().decode(ServerFrame.self, from: Data(json.utf8))
        guard case let .chatsDelta(list) = frame else { Issue.record("not a delta"); return }
        #expect(list.map(\.id) == ["c2"])
        #expect(list[0].live == true)
    }

    @Test func mergeReplacesByIdAndKeepsTheOrder() throws {
        let base = try (0..<5).map { try chat("c\($0)") }
        let changed = [try chat("c3", live: true, preview: "working"), try chat("c1", live: true)]
        let out = Connection.merged(base, with: changed)
        #expect(out.map(\.id) == ["c0", "c1", "c2", "c3", "c4"])
        #expect(out[3].live == true && out[3].preview == "working")
        #expect(out[1].live == true)
        #expect(out[0].live == false && out[2].live == false)
    }

    @Test func aChangeForAChatThePhoneLacksAddsNothing() throws {
        let base = [try chat("c0")]
        #expect(Connection.merged(base, with: [try chat("zzz")]).map(\.id) == ["c0"])
    }
}
