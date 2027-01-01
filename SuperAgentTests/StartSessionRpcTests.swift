import Foundation
import Testing
@testable import SuperAgent

@MainActor
@Suite(.serialized)
struct StartSessionRpcTests {
    private func settle() async { try? await Task.sleep(for: .milliseconds(60)) }

    @Test func addNamesThePhonesSpaceAndRejectsAnAnswerWithoutAProjectID() async throws {
        let saved = Connection.directEnabled
        Connection.directEnabled = false
        defer { Connection.directEnabled = saved }
        let machine = PairedMachine(id: "start-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                    deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let c = Connection(machine: machine)
        let made = DirectLinkTests.Made()
        c._makeTransport = { emit in
            let f = DirectLinkTests.Fake(host: nil, keys: nil, emit: emit)
            made.add(f)
            return f
        }
        c.connect()
        defer { c.disconnect() }
        let mac = DirectLinkTests.Mac(try #require(made.relay.first), machine)
        made.relay[0].emit(.opened)
        try mac.welcome()
        await settle()
        c.seedHarnessSpaces(now: 1)
        c.selectSpace("default")
        _ = mac.heard()
        for returnedID in [nil, "", "returned-project"] as [String?] {
            let adding = Task { try await c.addWorkspace(groupId: "hobby-group", name: "Test repo", path: "/made-up/repo") }
            await settle()
            let requests = mac.heard().filter { $0["method"] as? String == "workspace.add" }
            #expect(requests.count == 1)
            let request = try #require(requests.first)
            let params = try #require(request["params"] as? [String: Any])
            #expect(params["spaceId"] as? String == "default")
            #expect(params["groupId"] as? String == "hobby-group")
            var result: [String: Any] = ["tree": []]
            if let returnedID { result["workspaceId"] = returnedID }
            try mac.say(["t": "res", "id": request["id"]!, "ok": true, "result": result])
            if returnedID == "returned-project" { #expect(try await adding.value == returnedID) }
            else { await #expect(throws: RpcError.self) { try await adding.value } }
        }
    }
}
