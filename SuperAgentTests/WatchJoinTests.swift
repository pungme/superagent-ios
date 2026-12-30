import XCTest
@testable import SuperAgent

/// Real publisher, shared file, and phone handler; only the Mac and WC radio are substitutes.
@MainActor
final class WatchJoinTests: XCTestCase {
    func testPublisherToWatchAndSafetyBoundaries() async throws {
        let app = AppState()
        XCTAssertTrue(app.machines.isEmpty, "Run on an unpaired simulator only")
        guard app.machines.isEmpty else { return }
        app.useHarness()
        let machine = try XCTUnwrap(app.selected)
        let c = app.connection(for: machine)
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let fixture = documents.appendingPathComponent("watch-fake-agents.json")
        let now = Date()
        let sessions: [WireConductorSession] = (0..<17).map { i in
            let states = ["needs-you", "working", "ready", "done", "waiting"]
            var s = WireConductorSession(chatId: "garden-\(i)", title: i == 0 ? "Bewässerungszeit für den Gemeinschaftsgarten abstimmen" : "Gartenaufgabe \(i)",
                ticket: i + 1, summary: "PRIVATE REPORT", status: states[i % 5] == "working" ? "working" : "idle", updatedAt: now.timeIntervalSince1970 * 1000)
            s.state = states[i % 5]
            if i % 5 == 0 { s.ask = .init(question: "PRIVATE QUESTION", multiple: false, options: [.init(label: "Morgens"), .init(label: "Abends")]) }
            return s
        }
        try JSONEncoder().encode(["w-site": sessions]).write(to: fixture)
        setenv("CONDUCTOR_STATES", fixture.path, 1)
        defer { unsetenv("CONDUCTOR_STATES"); CompanionSummaryPublisher.shared.stop(); c.disconnect() }
        c.chats = [.init(id: "cm", workspaceId: "w-site", title: "Conductor", updatedAt: now.timeIntervalSince1970 * 1000, live: false, preview: nil, conductor: "main")]
        c._connectForTests()
        let previousActivity = UserDefaults.standard.object(forKey: CompanionSummaryPublisher.activityKey)
        defer { UserDefaults.standard.set(previousActivity, forKey: CompanionSummaryPublisher.activityKey) }
        UserDefaults.standard.set(false, forKey: CompanionSummaryPublisher.activityKey)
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
        try data.write(to: documents.appendingPathComponent("watch-joined.json"))
        var sentFrames = 0
        c.frameHook = { frame in if case .req(_, "chat.send", _) = frame { sentFrames += 1 } }
        let request = WatchRequest(operation: .message, id: UUID(), machineId: machine.id, projectId: "w-site", chatId: "$conductor", text: "Morgens", createdAt: Date())
        let blocked = await bridge.handle(request)
        XCTAssertEqual(blocked.outcome, .openOnPhone)
        XCTAssertEqual(sentFrames, 0, "An open plain question must block Watch sending before dispatch")
        XCTAssertTrue(c.harnessConductorSent.isEmpty)
        // Old publisher data retains its observation time through the phone boundary.
        produced.machines[0].observedAt = now.addingTimeInterval(-7200)
        try CompanionSummaryStore.save(produced)
        let old = await bridge.handle(.init(operation: .refresh, id: UUID(), createdAt: Date()))
        XCTAssertFalse(try XCTUnwrap(old.summary).watchFresh)
        XCTAssertEqual(old.summary?.watchObservedAt, produced.watchObservedAt)
        try JSONEncoder().encode(old).write(to: documents.appendingPathComponent("watch-joined-old.json"))
        // Removal through both real cleanup hooks; an old file cannot resurrect the Mac.
        app.remove(machine)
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
}
