import XCTest
@testable import SuperAgent

@MainActor
final class WorkActivityRecoveryTests: XCTestCase {
    func testTurningActivityBackOnClearsDismissalBeforeFirstWidgetSync() async {
        let enabled = UserDefaults.standard.object(forKey: CompanionSummaryPublisher.activityKey)
        let last = WorkActivityFollower.last
        let followed = WorkActivityFollower.followed
        let machine = PairedMachine(id: "activity-reset-test", name: "Mac", relay: "wss://example.invalid",
                                    deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let app = AppState(machines: [machine])
        let publisher = CompanionSummaryPublisher()
        defer {
            publisher.stop()
            UserDefaults.standard.set(enabled, forKey: CompanionSummaryPublisher.activityKey)
            WorkActivityFollower.last = last
            WorkActivityFollower.followed = followed
        }
        // The app knows its paired Mac, but has not completed any widget refresh.
        publisher.start(app)
        publisher.stop()
        WorkActivityFollower.followed = []
        WorkActivityFollower.last = .init(id: "old", run: "same-work", startedAt: .now, dismissed: true)
        UserDefaults.standard.set(true, forKey: CompanionSummaryPublisher.activityKey)
        await publisher.settingsChanged()
        XCTAssertNil(WorkActivityFollower.last, "Turning the activity back on must reset dismissal even without lastPayload")
    }

    func testFailedWidgetReadDoesNotBlockIndependentActivityFacts() async {
        let machine = PairedMachine(id: "activity-recovery-test", name: "Mac", relay: "wss://example.invalid",
                                    deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
        let app = AppState(machines: [machine])
        let c = app.connection(for: machine)
        let enabled = UserDefaults.standard.object(forKey: CompanionSummaryPublisher.activityKey)
        let followed = WorkActivityFollower.followed
        let last = WorkActivityFollower.last
        defer {
            UserDefaults.standard.set(enabled, forKey: CompanionSummaryPublisher.activityKey)
            WorkActivityFollower.followed = followed
            WorkActivityFollower.last = last
        }
        UserDefaults.standard.set(true, forKey: CompanionSummaryPublisher.activityKey)
        WorkActivityFollower.followed = []
        WorkActivityFollower.last = nil
        var asked: [String] = []
        c.frameHook = { [weak c] frame in
            guard case let .req(id, method, _) = frame else { return }
            asked.append(method)
            let at = Date().timeIntervalSince1970 * 1000
            // Idle avoids asking ActivityKit to start a real card in this transport test.
            let f = WorkFacts(needsYou: 0, working: 0, ready: 17, at: at, until: at + 600_000)
            let data = try! JSONEncoder().encode(f)
            Task { @MainActor in c?._applyForTests(.res(id: id, result: .success(data))) }
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.38", protocolVersion: 1,
                                                       remoteControl: nil, conductor: 17, workActivity: 1), tree: [], chats: []))
        try? await Task.sleep(for: .milliseconds(40))
        asked.removeAll()
        let failed = CompanionSummary.Machine(id: machine.id, observedAt: .distantPast, connection: .unknown,
                                               projects: [], items: [])
        await WorkActivityFollower.update(app, snapshot: .init(generatedAt: .now, machines: [failed]))
        XCTAssertEqual(asked, ["activity.facts"], "A failed conductor.get must not stop the independent activity read")
        asked.removeAll()
        await WorkActivityFollower.update(app, snapshot: .init(generatedAt: .now, machines: []))
        XCTAssertEqual(asked, ["activity.facts"], "The first foreground read need not wait for a saved widget snapshot")

        // The real foreground publisher must reach that read before a failed project-list response.
        let saved = CompanionSummaryStore.load()
        let publisher = CompanionSummaryPublisher()
        asked.removeAll()
        publisher.start(app)
        for _ in 0..<100 where !asked.contains("conductor.overview") {
            try? await Task.sleep(for: .milliseconds(10))
        }
        publisher.stop()
        try? CompanionSummaryStore.save(saved)
        XCTAssertEqual(asked.first, "activity.facts")
        XCTAssertTrue(asked.contains("conductor.overview"))

        asked.removeAll()
        c.disconnect()
        await WorkActivityFollower.update(app, snapshot: .init(generatedAt: .now, machines: [failed]))
        XCTAssertTrue(asked.isEmpty, "A disconnected Mac is not asked or represented by stale widget counts")
    }
}
