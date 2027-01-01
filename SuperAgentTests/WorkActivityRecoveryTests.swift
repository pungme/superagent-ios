import XCTest
import ActivityKit
@testable import SuperAgent

@MainActor
final class WorkActivityRecoveryTests: XCTestCase {
    func testAbsentCardAfterAnUpdateIsNotASwipe() {
        let now = Date()
        let card = WorkActivityFollower.LastCard(id: "before-update", run: "all-day-work", startedAt: now)
        XCTAssertNil(WorkActivityFollower.remembered(card, state: nil, now: now.addingTimeInterval(60)))
    }

    func testObservedSwipeSurvivesRefreshButExpiresAfterTwoHours() {
        let now = Date()
        let card = WorkActivityFollower.LastCard(id: "swiped", run: "all-day-work", startedAt: now)
        let swiped = WorkActivityFollower.remembered(card, state: .dismissed, now: now)
        XCTAssertEqual(swiped?.dismissed, true)
        XCTAssertEqual(WorkActivityFollower.remembered(swiped, state: nil, now: now.addingTimeInterval(60)), swiped)
        XCTAssertEqual(WorkActivityFollower.remembered(swiped, state: .dismissed, now: now.addingTimeInterval(7199)), swiped)
        XCTAssertNil(WorkActivityFollower.remembered(swiped, state: nil, now: now.addingTimeInterval(7200)))
        XCTAssertNil(WorkActivityFollower.remembered(swiped, state: .dismissed, now: now.addingTimeInterval(7201)))
    }

    func testSavedVersion119DismissalIsIgnoredWithoutChangingTheSetting() throws {
        let saved = WorkActivityFollower.last
        defer { WorkActivityFollower.last = saved }
        // Exact old Codable shape: no timestamp proving an observed dismissal.
        let data = Data(#"{"id":"old","run":"all-day-work","startedAt":0,"dismissed":true}"#.utf8)
        let old = try JSONDecoder().decode(WorkActivityFollower.LastCard.self, from: data)
        WorkActivityFollower.last = old
        WorkActivityFollower.last = WorkActivityFollower.remembered(WorkActivityFollower.last, state: nil, now: .now)
        XCTAssertNil(WorkActivityFollower.last)
        // Once migrated, a newly observed swipe must still be respected across launches.
        let fresh = WorkActivityFollower.LastCard(id: "new", run: "all-day-work", startedAt: .now)
        WorkActivityFollower.last = WorkActivityFollower.remembered(fresh, state: .dismissed, now: .now)
        XCTAssertEqual(WorkActivityFollower.remembered(WorkActivityFollower.last, state: nil, now: .now)?.dismissed, true)
    }

    func testAutomaticRecoveryCreatesOneCardAndAlwaysRespectsSettingOff() async throws {
        let machine = PairedMachine(id: "recovery-card-test", name: "Test Mac", relay: "wss://example.invalid",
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
        CompanionSummaryPublisher.shared.stop()
        UserDefaults.standard.set(true, forKey: CompanionSummaryPublisher.activityKey)
        WorkActivityFollower.followed = []
        WorkActivityFollower.last = nil
        let began = Date().addingTimeInterval(-4 * 3600)
        let since = (began.timeIntervalSince1970 * 1000).rounded()
        await WorkActivityFollower.end(app, immediate: true)
        WorkActivityFollower.last = .init(id: "prior-card", run: "\(machine.id)|\(Int(since))", startedAt: began, dismissed: true)
        c.frameHook = { [weak c] frame in
            guard case let .req(id, method, _) = frame else { return }
            let at = Date().timeIntervalSince1970 * 1000
            var f = WorkFacts(needsYou: 5, working: 17, ready: 0, at: at, until: at + 600_000)
            f.since = since
            let data = method == "activity.facts" ? try! JSONEncoder().encode(f) : Data("{}".utf8)
            Task { @MainActor in c?._applyForTests(.res(id: id, result: .success(data))) }
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.38", protocolVersion: 1,
                                                       remoteControl: nil, conductor: 17, workActivity: 1), tree: [], chats: []))
        try await Task.sleep(for: .milliseconds(50))
        let failed = CompanionSummary.Machine(id: machine.id, observedAt: .distantPast, connection: .unknown,
                                               projects: [], items: [])
        await WorkActivityFollower.update(app, snapshot: .init(generatedAt: .now, machines: [failed]))
        func cards() -> [Activity<WorkActivityAttributes>] {
            Activity<WorkActivityAttributes>.activities.filter {
                $0.activityState != .ended && $0.activityState != .dismissed
            }
        }
        func refresh() async {
            await WorkActivityFollower.update(app, snapshot: .init(generatedAt: .now, machines: [failed]))
        }
        XCTAssertEqual(cards().count, 1, "A legacy flag must recover automatically, without toggling settings")
        let first = cards().first
        XCTAssertEqual(first?.content.state.opened(with: first!.attributes.key)?.working, 17)
        async let one: Void = refresh()
        async let two: Void = refresh()
        _ = await (one, two)
        XCTAssertEqual(cards().count, 1)
        XCTAssertEqual(cards().first?.id, first?.id, "Overlapping refreshes preserve the existing card")

        await WorkActivityFollower.end(app, immediate: true)
        WorkActivityFollower.last = .init(id: "absent-after-update", run: "\(machine.id)|\(Int(since))", startedAt: .now)
        async let missingOne: Void = refresh()
        async let missingTwo: Void = refresh()
        _ = await (missingOne, missingTwo)
        XCTAssertEqual(cards().count, 1, "Overlapping recovery of an absent card creates exactly one")

        await WorkActivityFollower.end(app, immediate: true)
        let remembered = WorkActivityFollower.LastCard(id: "observed-swipe", run: "\(machine.id)|\(Int(since))", startedAt: .now)
        WorkActivityFollower.last = WorkActivityFollower.remembered(remembered, state: .dismissed, now: .now)
        await refresh()
        XCTAssertTrue(cards().isEmpty, "A just-observed swipe must survive refresh")
        WorkActivityFollower.last = WorkActivityFollower.remembered(remembered, state: .dismissed,
                                                                   now: Date().addingTimeInterval(-7201))
        await refresh()
        XCTAssertEqual(cards().count, 1, "The same all-day run gets a new card after the pause")

        UserDefaults.standard.set(false, forKey: CompanionSummaryPublisher.activityKey)
        await refresh()
        XCTAssertTrue(cards().isEmpty, "Off ends the recovered card")
        WorkActivityFollower.last = .init(id: "legacy-off", run: "\(machine.id)|\(Int(since))", startedAt: began, dismissed: true)
        await refresh()
        XCTAssertTrue(cards().isEmpty, "Even legacy recovery must not create a card while off")
        await WorkActivityFollower.end(app, immediate: true)
        c.disconnect()
    }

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
