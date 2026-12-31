import XCTest
@testable import SuperAgent

/// Real publisher, shared file, and phone handler; only the Mac and WC radio are substitutes.
@MainActor
final class WatchJoinTests: XCTestCase {
    func testPublisherToWatchAndSafetyBoundaries() async throws {
        let machine = PairedMachine(id: "fake-watch-mac", name: "Garden Mac", relay: "wss://example.invalid",
            deviceId: "fake-device", secret: Data(repeating: 1, count: 32), token: "fake", pairedAt: Date())
        let app = AppState(machines: [machine])
        let c = app.connection(for: machine)
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let now = Date()
        let sessions: [WireConductorSession] = (0..<17).map { i in
            let states = ["needs-you", "working", "ready", "done", "waiting"]
            var s = WireConductorSession(chatId: "garden-\(i)", title: i == 0 ? "Bewässerungszeit für den Gemeinschaftsgarten abstimmen" : "Gartenaufgabe \(i)",
                ticket: i + 1, summary: "PRIVATE REPORT", status: states[i % 5] == "working" ? "working" : "idle", updatedAt: now.timeIntervalSince1970 * 1000)
            s.state = states[i % 5]
            if i % 5 == 0 { s.ask = .init(question: "PRIVATE QUESTION", multiple: false, options: [.init(label: "Morgens"), .init(label: "Abends")]) }
            return s
        }
        var sentFrames = 0
        c.frameHook = { frame in
            guard case let .req(id, method, _) = frame else { return }
            let data: Data
            switch method {
            case "conductor.overview":
                struct Overview: Encodable { var projects: [WireConductorOverview] }
                data = try! JSONEncoder().encode(Overview(projects: [.init(workspaceId: "w-site", name: "Gemeinschaftsgarten", mainChatId: "cm", total: 17, needsYou: 4, working: 4)]))
            case "conductor.get":
                data = try! JSONEncoder().encode(WireConductorState(chatId: "cm", routing: "confirm", sessions: sessions))
            case "watch.status": data = Data(#"{"version":1,"allowed":false}"#.utf8)
            case "chat.send", "watch.message": sentFrames += 1; data = Data("{}".utf8)
            default: data = Data("{}".utf8)
            }
            c._applyForTests(.res(id: id, result: .success(data)))
        }
        defer { CompanionSummaryPublisher.shared.stop(); c.disconnect() }
        c.chats = [.init(id: "cm", workspaceId: "w-site", title: "Conductor", updatedAt: now.timeIntervalSince1970 * 1000, live: false, preview: nil, conductor: "main")]
        c._connectForTests()
        let previousActivity = UserDefaults.standard.object(forKey: CompanionSummaryPublisher.activityKey)
        defer { UserDefaults.standard.set(previousActivity, forKey: CompanionSummaryPublisher.activityKey) }
        UserDefaults.standard.set(false, forKey: CompanionSummaryPublisher.activityKey)
        // Titles are off unless the person turns them on; the Watch then gets the same general words.
        let previousTitles = UserDefaults.standard.object(forKey: CompanionSummaryPublisher.titlesKey)
        defer { UserDefaults.standard.set(previousTitles, forKey: CompanionSummaryPublisher.titlesKey) }
        UserDefaults.standard.set(false, forKey: CompanionSummaryPublisher.titlesKey)
        let publisher = CompanionSummaryPublisher.shared
        publisher.start(app)
        var produced = CompanionSummary.empty
        for _ in 0..<100 {
            produced = CompanionSummaryStore.load()
            if produced.machines.first?.items.count == 17,
               let observed = produced.machines.first?.observedAt, observed >= now { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        publisher.stop()
        XCTAssertEqual(produced.machines.first?.items.count, 17)
        XCTAssertEqual(produced.needsYouCount, 4)
        XCTAssertTrue(produced.watchFresh)
        let bridge = WatchCompanion()
        bridge.start(app)
        let reply = await bridge.handle(.init(operation: .refresh, id: UUID(), createdAt: Date()))
        let received = try XCTUnwrap(reply.summary)
        XCTAssertEqual(received.machines.flatMap(\.items).map(\.id), produced.machines.flatMap(\.items).map(\.id))
        XCTAssertEqual(received.needsYouCount, 4)
        XCTAssertTrue(received.machines.flatMap(\.items).allSatisfy { $0.question == nil && $0.requestId == nil })
        let data = try JSONEncoder().encode(reply)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("PRIVATE"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Gartenaufgabe"), "An agent's title left the phone unasked")
        XCTAssertTrue(received.machines.flatMap(\.items).allSatisfy { $0.title == CompanionSummary.generic($0.state) || $0.title == "Agent" })
        try data.write(to: documents.appendingPathComponent("watch-joined.json"))
        let request = WatchRequest(operation: .message, id: UUID(), machineId: machine.id, projectId: "w-site", chatId: "$conductor", text: "Morgens", createdAt: Date())
        let blocked = await bridge.handle(request)
        XCTAssertEqual(blocked.outcome, .openOnPhone)
        XCTAssertEqual(sentFrames, 0, "An open plain question must block Watch sending before dispatch")
        // Old publisher data retains its observation time through the phone boundary.
        produced.machines[0].observedAt = now.addingTimeInterval(-7200)
        try CompanionSummaryStore.save(produced)
        let old = await bridge.handle(.init(operation: .refresh, id: UUID(), createdAt: Date()))
        XCTAssertFalse(try XCTUnwrap(old.summary).watchFresh)
        XCTAssertEqual(old.summary?.watchObservedAt, produced.watchObservedAt)
        try JSONEncoder().encode(old).write(to: documents.appendingPathComponent("watch-joined-old.json"))
        // Removal through both real cleanup hooks; an old file cannot resurrect the Mac.
        publisher.remove(machineId: machine.id)
        let unpaired = AppState(machines: [])
        bridge.start(unpaired)
        XCTAssertTrue(CompanionSummaryStore.load().machines.isEmpty)
        try CompanionSummaryStore.save(produced)
        let removed = await bridge.handle(.init(operation: .refresh, id: UUID(), createdAt: Date()))
        XCTAssertTrue(try XCTUnwrap(removed.summary).machines.isEmpty)
        let refused = await bridge.handle(request)
        XCTAssertEqual(refused.outcome, .notSent)
        XCTAssertEqual(sentFrames, 0)
        try JSONEncoder().encode(removed).write(to: documents.appendingPathComponent("watch-joined-removed.json"))
        try CompanionSummaryStore.remove(machineId: machine.id)
    }

    /// The Mac decides: no agent has a question here, so only its answer can block (B1).
    func testMacDecidesWhetherAWatchMessageGoes() async throws {
        let machine = PairedMachine(id: "fake-watch-gate", name: "Garden Mac", relay: "wss://example.invalid",
            deviceId: "fake-device", secret: Data(repeating: 1, count: 32), token: "fake", pairedAt: Date())
        let app = AppState(machines: [machine])
        let c = app.connection(for: machine)
        defer { c.disconnect() }
        var calm = WireConductorSession(chatId: "a1", title: "Agent", summary: "", status: "idle", updatedAt: 0)
        calm.state = "ready"
        var sessions = [calm]
        var status: Result<Data, RpcError> = .success(Data(#"{"version":1,"allowed":true}"#.utf8))
        var answer: Result<Data, RpcError> = .success(Data("{}".utf8))
        var sent: [String] = []
        c.frameHook = { frame in
            guard case let .req(id, method, _) = frame else { return }
            var result: Result<Data, RpcError> = .success(Data("{}".utf8))
            switch method {
            case "conductor.get": result = .success(try! JSONEncoder().encode(WireConductorState(chatId: "cm", routing: "confirm", sessions: sessions)))
            case "watch.status": result = status
            case "chat.send", "watch.message": sent.append(method); result = answer
            default: break
            }
            c._applyForTests(.res(id: id, result: result))
        }
        c._connectForTests()
        let bridge = WatchCompanion()
        bridge.start(app)
        func say() async -> WatchReply.Outcome {
            await bridge.handle(.init(operation: .message, id: UUID(), machineId: machine.id, projectId: "w-site",
                                      chatId: "$conductor", text: "Yes, release it", createdAt: Date())).outcome
        }
        // The Conductor's own question: only the Mac knows of it.
        status = .success(Data(#"{"version":1,"allowed":false}"#.utf8))
        let own = await say(); XCTAssertEqual(own, .openOnPhone)
        // A Mac from before, and one that answers something else.
        status = .failure(RpcError(code: "bad-params", message: "unknown method watch.status"))
        let older = await say(); XCTAssertEqual(older, .openOnPhone)
        status = .success(Data("{}".utf8))
        let odd = await say(); XCTAssertEqual(odd, .openOnPhone)
        status = .success(Data(#"{"version":1,"allowed":true}"#.utf8))
        sessions[0].state = nil
        let stateless = await say(); XCTAssertEqual(stateless, .openOnPhone)
        XCTAssertEqual(sent, [])
        // A question opened between the check and the send: refused, never "sent" or "unconfirmed".
        sessions[0].state = "ready"
        answer = .failure(RpcError(code: "unavailable", message: "Open on iPhone"))
        let late = await say(); XCTAssertEqual(late, .openOnPhone)
        answer = .success(Data("{}".utf8))
        let went = await say(); XCTAssertEqual(went, .sent)
        XCTAssertEqual(sent, ["watch.message", "watch.message"], "Never the ordinary chat.send")
    }
}
