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

}
