import Foundation
import XCTest
#if canImport(SuperAgent)
@testable import SuperAgent
#endif

final class CompanionSummaryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func sample() -> CompanionSummary {
        .init(generatedAt: now, machines: [.init(id: "fake-mac", observedAt: now, connection: .connected,
            projects: [.init(id: "project", name: "Atelier", symbol: nil)],
            items: [.init(id: "chat/&?", projectId: "project", requestId: "request#1", state: .needsYou,
                          updatedAt: now, title: "Review a plan")])])
    }
    func testFreshnessBoundaryAndClockSkew() {
        let m = sample().machines[0]
        XCTAssertTrue(m.isFresh(at: now.addingTimeInterval(119)))
        XCTAssertFalse(m.isFresh(at: now.addingTimeInterval(120)))
        XCTAssertFalse(m.isFresh(at: now.addingTimeInterval(-1)))
    }
    func testStaleNeedsYouHasNoCurrentRows() {
        let p = SummaryPresentation(snapshot: sample(), date: now.addingTimeInterval(121))
        XCTAssertFalse(p.fresh)
        XCTAssertTrue(p.rows(needs: true).isEmpty)
        XCTAssertEqual(p.status, "Open to refresh")
    }
    func testOfflineIsNotTheSameAsDisconnected() {
        var snapshot = sample()
        snapshot.machines[0].connection = .unknown
        XCTAssertEqual(SummaryPresentation(snapshot: snapshot, date: now).status, "Open to refresh")
        snapshot.machines[0].connection = .offline
        XCTAssertEqual(SummaryPresentation(snapshot: snapshot, date: now).status, "Mac offline")
    }
    func testMachineScopedProjectPicker() {
        var s = sample()
        var second = s.machines[0]; second.id = "another-mac"; s.machines.append(second)
        let p = SummaryPresentation(snapshot: s, date: now, projectKey: SummaryPresentation.key("another-mac", "project"))
        XCTAssertEqual(p.count(.needsYou), 1)
        XCTAssertEqual(p.items.first?.machine.id, "another-mac")
    }
    func testUnknownVersionRejectedAndRoundtrip() throws {
        let s = sample()
        XCTAssertEqual(try JSONDecoder().decode(CompanionSummary.self, from: JSONEncoder().encode(s)), s)
        var future = s; future.schemaVersion = 2
        XCTAssertNil(future.validated())
    }
    func testRouteEscapingAndRequestPreserved() {
        let m = sample().machines[0]
        let r = SummaryRoute(CompanionSummary.route(machineId: m.id, item: m.items[0]))
        XCTAssertEqual(r?.machineId, m.id)
        XCTAssertEqual(r?.chatId, "chat/&?")
        XCTAssertEqual(r?.requestId, "request#1")
    }
    func testRoutesRejectAmbiguousInput() {
        XCTAssertNil(SummaryRoute(URL(string: "superagent://summary?machine=a&machine=b")!))
        XCTAssertNil(SummaryRoute(URL(string: "https://summary?machine=a")!))
        XCTAssertNil(SummaryRoute(URL(string: "superagent://summary")!))
    }
    func testMissingProjectDoesNotShowOtherProject() {
        let p = SummaryPresentation(snapshot: sample(), date: now, projectKey: "removed")
        XCTAssertEqual(p.status, "Project unavailable")
        XCTAssertTrue(p.items.isEmpty)
    }
    func testNoPairingAndPartialFailureAreNotAllClear() {
        XCTAssertEqual(SummaryPresentation(snapshot: .empty, date: now).status, "Pair your Mac")
        var s = sample(); var missing = s.machines[0]; missing.id = "offline"; missing.connection = .unknown
        s.machines.append(missing)
        let p = SummaryPresentation(snapshot: s, date: now)
        XCTAssertFalse(p.fresh)
        XCTAssertTrue(p.rows(needs: true).isEmpty)
    }
    func testAgentsWidgetDoesNotOpenUnrelatedDecision() {
        var snapshot = sample()
        var working = snapshot.machines[0].items[0]
        working.id = "working-chat"; working.state = .working; working.requestId = nil
        snapshot.machines[0].items.append(working)
        let p = SummaryPresentation(snapshot: snapshot, date: now)
        XCTAssertEqual(SummaryRoute(p.route(needs: false))?.chatId, "working-chat")
        XCTAssertEqual(SummaryRoute(p.route(needs: true))?.chatId, "chat/&?")
    }

    // MARK: Titles only by choice

    func testTitlesAreGenericUnlessChosen() throws {
        var s = sample()
        s.machines[0].items[0].title = "Run ./deploy.sh with my words"
        s.machines[0].items[0].question = "Private?"
        let hidden = s.titled(false)
        let json = String(decoding: try JSONEncoder().encode(hidden), as: UTF8.self)
        XCTAssertFalse(json.contains("deploy"))
        XCTAssertFalse(json.contains("Private"))
        XCTAssertEqual(hidden.machines[0].items[0].title, "An agent needs you")
        XCTAssertEqual(s.titled(true).machines[0].items[0].title, "Run ./deploy.sh with my words")
        // A summary that does not say is treated as "no".
        XCTAssertFalse(SummaryPresentation(snapshot: s, date: now).titlesShown)
        XCTAssertTrue(SummaryPresentation(snapshot: s.titled(true), date: now).titlesShown)
    }
    func testGroupsCountEachStateAndOpenWhatTheyName() {
        var s = sample().titled(false)
        let first = s.machines[0].items[0]
        for i in 0..<3 {
            var w = first; w.id = "w\(i)"; w.state = .working; w.requestId = nil
            w.updatedAt = now.addingTimeInterval(Double(i)); w.completedSteps = 1; w.totalSteps = 2
            s.machines[0].items.append(w)
        }
        let p = SummaryPresentation(snapshot: s, date: now)
        XCTAssertEqual(p.groups(needs: true).map(\.text), ["An agent needs you", "3 agents are working"])
        XCTAssertEqual(p.groups(needs: false).first?.item.id, "w2")
        XCTAssertNil(p.groups(needs: false).first?.detail, "steps of one agent are not the steps of three")
        XCTAssertEqual(SummaryRoute(p.route(needs: false))?.chatId, "w2")
        XCTAssertEqual(SummaryRoute(p.route(needs: true))?.requestId, "request#1")
        XCTAssertTrue(SummaryPresentation(snapshot: s, date: now.addingTimeInterval(121)).groups(needs: true).isEmpty)
    }

    func testLargeRowsKeepEveryStateAndCountTheRest() {
        var s = sample().titled(false)
        let first = s.machines[0].items[0]
        for i in 0..<16 {
            var a = first; a.id = "a\(i)"; a.requestId = nil; a.state = i < 12 ? .working : .ready
            a.updatedAt = now.addingTimeInterval(Double(-i)); s.machines[0].items.append(a)
        }
        let p = SummaryPresentation(snapshot: s, date: now)
        let needs = p.agentRows(needs: true, limit: 5)
        XCTAssertEqual(needs.map(\.item.state), [.needsYou, .working, .working, .working, .ready])
        XCTAssertEqual(p.more(than: needs), "9 more working · 3 more ready")
        let agents = p.agentRows(needs: false, limit: 3)
        XCTAssertEqual(agents.map(\.item.state), [.working, .ready, .needsYou])
        XCTAssertTrue(SummaryPresentation(snapshot: s, date: now.addingTimeInterval(121)).agentRows(needs: true, limit: 5).isEmpty)
    }
    func testFinishedAgentsOnlyFillFreeRows() {
        var s = sample()
        var done = s.machines[0].items[0]; done.id = "done"; done.state = .done; done.requestId = nil
        done.updatedAt = now.addingTimeInterval(-3 * 86400)
        s.machines[0].items.append(done)
        let p = SummaryPresentation(snapshot: s, date: now)
        XCTAssertEqual(p.agentRows(needs: true, limit: 1).map(\.item.id), ["chat/&?"])
        XCTAssertEqual(p.agentRows(needs: true, limit: 5).map(\.item.id), ["chat/&?", "done"])
        XCTAssertNil(p.more(than: p.agentRows(needs: true, limit: 5)))
        XCTAssertNotEqual(p.detail(done), "Finished \(done.updatedAt.formatted(date: .omitted, time: .shortened))", "an old finish names its day")
    }

    // MARK: What stays on disk, and for how long

    private func temporaryFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("summary-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
    func testOldDetailsLeaveTheFile() throws {
        let file = temporaryFile()
        try CompanionSummaryStore.save(sample().titled(true), to: file, now: now)
        let before = now.addingTimeInterval(CompanionSummary.keepDetails - 1)
        CompanionSummaryStore.cleanUp(file, now: before)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("Review a plan"))
        let after = now.addingTimeInterval(CompanionSummary.keepDetails)
        XCTAssertTrue(CompanionSummaryStore.load(from: file, now: after).machines[0].items.isEmpty)
        CompanionSummaryStore.cleanUp(file, now: after)
        let text = try String(contentsOf: file, encoding: .utf8)
        for gone in ["Review a plan", "Atelier", "request#1", "chat"] { XCTAssertFalse(text.contains(gone), gone) }
        XCTAssertTrue(text.contains("fake-mac"))
    }
    func testClockSetBackDoesNotKeepDetailsForever() {
        XCTAssertTrue(sample().dropExpired(at: now.addingTimeInterval(-3600)).machines[0].items.isEmpty)
        XCTAssertFalse(sample().dropExpired(at: now.addingTimeInterval(-5)).machines[0].items.isEmpty)
    }
    func testUnpairingRemovesThatMacAndThenTheFile() throws {
        let file = temporaryFile()
        var s = sample(); s.machines[0].observedAt = Date()
        var other = s.machines[0]; other.id = "other-mac"; other.items[0].title = "Other plan"; s.machines.append(other)
        try CompanionSummaryStore.save(s, to: file)
        try CompanionSummaryStore.remove(machineId: "fake-mac", from: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("Review a plan"))
        XCTAssertTrue(text.contains("Other plan"))
        try CompanionSummaryStore.remove(machineId: "other-mac", from: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
    func testChosenProjectSurvivesTheCleanUp() {
        let later = now.addingTimeInterval(CompanionSummary.keepDetails)
        let old = sample().dropExpired(at: later)
        let key = SummaryPresentation.key("fake-mac", "project")
        XCTAssertEqual(SummaryPresentation(snapshot: old, date: later, projectKey: key).status, "Open to refresh")
        let foreign = SummaryPresentation.key("another", "project")
        XCTAssertEqual(SummaryPresentation(snapshot: old, date: later, projectKey: foreign).status, "Project unavailable")
    }
}
