import XCTest
@testable import SuperAgent

@MainActor
final class ShareSheetModelTests: XCTestCase {
    private func model(_ count: Int) async throws -> ShareModel {
        let machine = PairedMachine(id: "share-model-" + UUID().uuidString, name: "Studio Mac", relay: "wss://example.invalid",
                                    deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let tree = [WireGroup(id: "g", name: "Projects", color: "", workspaces: (0..<max(1, count)).map {
            WireWorkspace(id: "w\($0)", name: "Project \($0)", path: "/demo", kind: "code", status: .idle)
        })]
        let chats = (0..<count).map { n in
            var c = WireChat(id: "main\(n)", workspaceId: "w\(n)", title: "Main", updatedAt: Double(n), live: false)
            c.conductor = "main"
            return c
        }
        OfflineCache.save(machine.id, "tree", tree)
        OfflineCache.save(machine.id, "chats", chats)
        for _ in 0..<100 {
            if OfflineCache.load(machine.id, "chats", as: [WireChat].self)?.count == count,
               OfflineCache.load(machine.id, "tree", as: [WireGroup].self) != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let model = ShareModel(items: [], machines: [machine], close: {})
        model.connection?.disconnect()
        try await Task.sleep(for: .milliseconds(20))
        model.content.text = "Workshop notes"
        model.content.images = [Data([1, 2, 3])]
        model.note = "Please review"
        model.loaded = true
        addTeardownBlock { @MainActor in model.cancel(); OfflineCache.remove(machine.id) }
        return model
    }

    func testListFirstRequiresAChoiceAndKeepsSharedContent() async throws {
        let model = try await model(2)
        XCTAssertTrue(model.listFirst)
        XCTAssertNil(model.target)
        XCTAssertFalse(model.canSend)
        let c = try XCTUnwrap(model.connection)
        model.choose(c.place(of: c.chats[0]))
        XCTAssertTrue(model.canSend)
        model.settle()
        XCTAssertEqual(model.target?.chatId, "main0")
        XCTAssertEqual(model.content.text, "Workshop notes")
        XCTAssertEqual(model.content.images, [Data([1, 2, 3])])
        XCTAssertEqual(model.note, "Please review")
    }

    func testOneAndNoConductorStillStartOnForm() async throws {
        let one = try await model(1)
        XCTAssertFalse(one.listFirst)
        XCTAssertNotNil(one.target)
        let none = try await model(0)
        XCTAssertFalse(none.listFirst)
        XCTAssertNil(none.target)
        XCTAssertTrue(none.hasList)
        let unknown = ShareModel(items: [], machines: [], close: {})
        XCTAssertFalse(unknown.listFirst)
        XCTAssertFalse(unknown.hasList)
        unknown.cancel()
    }

    func testOtherMacCanBeBrowsedChosenAndRestored() async throws {
        let a = try await model(1), b = try await model(1)
        let first = try XCTUnwrap(a.machine), second = try XCTUnwrap(b.machine)
        let combined = ShareModel(items: [], machines: [first, second], close: {})
        defer { combined.cancel() }
        XCTAssertTrue(combined.listFirst)
        XCTAssertNil(combined.target)
        combined.show(second)
        let connection = try XCTUnwrap(combined.connection)
        combined.choose(connection.place(of: try XCTUnwrap(connection.chats.first)))
        combined.show(first)
        combined.settle()
        XCTAssertEqual(combined.machine?.id, second.id)
        XCTAssertEqual(combined.target?.machineId, second.id)
    }

    /// Deliver the same list RPCs a paired Mac returns, through the existing test transport.
    private func refresh(_ model: ShareModel, chats: String) async throws {
        let c = try XCTUnwrap(model.connection)
        let made = DirectLinkTests.Made()
        c._makeTransport = { emit in let f = DirectLinkTests.Fake(host: nil, keys: nil, emit: emit); made.add(f); return f }
        c.connect()
        let socket = try XCTUnwrap(made.relay.first)
        let mac = DirectLinkTests.Mac(socket, c.machine)
        socket.emit(.opened)
        try await Task.sleep(for: .milliseconds(40))
        let refreshing = Task { await model.refreshList() }
        defer { refreshing.cancel() }
        let tree = String(data: try JSONEncoder().encode(c.tree), encoding: .utf8)!
        let results = ["tree.list": tree, "chat.list": chats, "spaces.list": "{\"spaces\":[],\"active\":\"\"}", "worktrees.list": "[]"]
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(20))
            for frame in mac.heard() {
                guard let method = frame["method"] as? String, let id = frame["id"] as? String else { continue }
                socket.emit(.text(try mac.sealer.seal("{\"t\":\"res\",\"id\":\"\(id)\",\"ok\":true,\"result\":\(results[method] ?? "{}")}")))
            }
            if model.listIsFresh { break }
        }
        XCTAssertTrue(model.listIsFresh)
    }

    func testFreshListNeitherChoosesNorChangesOpeningScreen() async throws {
        let model = try await model(2)
        try await refresh(model, chats: "[{\"id\":\"main0\",\"workspaceId\":\"w0\",\"title\":\"Main\",\"conductor\":\"main\",\"updatedAt\":1,\"live\":false}]")
        XCTAssertTrue(model.listFirst)
        XCTAssertNil(model.target)
        XCTAssertEqual(model.content.text, "Workshop notes")
    }

    func testFreshListPreservesExplicitChoiceAndDeletedPlaceStillAsksAgain() async throws {
        let model = try await model(2)
        let c = try XCTUnwrap(model.connection)
        model.choose(c.place(of: c.chats[0]))
        let selected = try XCTUnwrap(model.target)
        let kept = String(data: try JSONEncoder().encode(c.chats), encoding: .utf8)!
        try await refresh(model, chats: kept)
        XCTAssertEqual(model.target, selected)
        XCTAssertTrue(model.listFirst)
        // A send reporting deletion keeps preview and note while another place is chosen.
        model.phase = .ended(.gone)
        model.chooseAgain()
        XCTAssertNil(model.target)
        XCTAssertEqual(model.goneName, selected.words)
        XCTAssertEqual(model.content.images, [Data([1, 2, 3])])
        XCTAssertEqual(model.note, "Please review")
    }

    func testFreshListReportsDeletedSelectionWithoutChoosingReplacement() async throws {
        let model = try await model(1)
        let previous = try XCTUnwrap(model.target)
        try await refresh(model, chats: "[]")
        XCTAssertFalse(model.listFirst)
        XCTAssertNil(model.target)
        XCTAssertEqual(model.goneName, previous.words)
        XCTAssertFalse(model.canSend)
    }
}
