import XCTest
@testable import SuperAgent

/// Every gate that decides what the sidebar says about the Conductor. A missing section was reported once
/// (build 224); each test here is one way it could have gone missing, and what must show instead.
final class ConductorGateTests: XCTestCase {
    private func mac(_ version: String, level: Int? = nil) -> WireMachine {
        WireMachine(name: "Mac", appVersion: version, protocolVersion: 1, conductor: level)
    }
    private func main(_ ws: String = "w1") -> WireChat {
        WireChat(id: "m-\(ws)", workspaceId: ws, title: nil, updatedAt: 1, live: false, preview: nil, conductor: "main")
    }
    private func agent(_ n: Int, ws: String = "w1", live: Bool = false, closed: Bool = false) -> WireChat {
        WireChat(id: "a\(n)", workspaceId: ws, title: "Agent \(n)", updatedAt: 1, live: live, preview: nil, conductor: "session", ticket: n, closed: closed ? true : nil)
    }

    // Gate: what version the Mac runs.
    func testVersionsParseAndASortBetaIsBelowItsRelease() {
        XCTAssertEqual(MacVersion("2.1.3-beta.78")?.beta, 78)
        XCTAssertEqual(MacVersion("2.2.0")?.beta, nil)
        XCTAssertNil(MacVersion("2.1"))
        XCTAssertNil(MacVersion("2.1.3-rc1"))
        XCTAssertTrue(MacVersion("2.1.3-beta.9")! < MacVersion("2.1.3-beta.10")!)
        XCTAssertTrue(MacVersion("2.1.3-beta.99")! < MacVersion("2.1.3")!)
        XCTAssertTrue(MacVersion("2.1.3")! < MacVersion("2.1.4-beta.1")!)
    }

    // Gate: the level the Mac reports, or the one read from its version (a Mac before beta.79 reports none).
    func testTheLevelIsReportedOrReadFromTheVersion() {
        XCTAssertNil(ConductorGate.support(nil), "never heard from the Mac")
        XCTAssertEqual(ConductorGate.support(mac("2.1.3-beta.79", level: 3)), .init(level: 3, source: .reported))
        XCTAssertEqual(ConductorGate.support(mac("2.1.3-beta.79", level: 2))?.level, 2)
        // beta.78 and 77 can run one but say nothing; 74 is the first that can start one; 73 cannot.
        XCTAssertEqual(ConductorGate.support(mac("2.1.3-beta.78")), .init(level: 1, source: .inferred))
        XCTAssertEqual(ConductorGate.support(mac("2.1.3-beta.74"))?.level, 1)
        XCTAssertEqual(ConductorGate.support(mac("2.1.3-beta.73"))?.level, 0)
        XCTAssertEqual(ConductorGate.support(mac("2.0.9"))?.level, 0)
        XCTAssertEqual(ConductorGate.support(mac("2.2.0"))?.level, 1)
        XCTAssertEqual(ConductorGate.support(mac("not a version"))?.level, 0)
    }

    // Gate: a project has a Conductor. Then the section shows, whatever the level (the section was missing for a Mac
    // that does not report one, and for a Mac the phone could not ask for an overview).
    func testAMacWithAConductorAlwaysShowsItsProjects() {
        let rows = ConductorGate.rows(fromChats: [main(), agent(1), agent(2, live: true)], names: ["w1": "landing-page"])
        XCTAssertEqual(rows.count, 1)
        for m in [mac("2.1.3-beta.60"), mac("2.1.3-beta.78"), mac("2.1.3-beta.79", level: 2), mac("2.1.3-beta.79", level: 3)] {
            XCTAssertEqual(ConductorGate.entry(machine: m, rows: rows), .projects(rows), m.appVersion)
        }
        // Even before the phone has heard from the Mac at all, if its chat list (cached) says so.
        XCTAssertEqual(ConductorGate.entry(machine: nil, rows: rows), .projects(rows))
    }

    // Gate: no project has a Conductor yet.
    func testAMacWithNoneInvitesYouToStartOneIfItCanAndSaysUpdateIfItCannot() {
        XCTAssertEqual(ConductorGate.entry(machine: mac("2.1.3-beta.79", level: 3), rows: []), .start)
        XCTAssertEqual(ConductorGate.entry(machine: mac("2.1.3-beta.78"), rows: []), .start)
        XCTAssertEqual(ConductorGate.entry(machine: mac("2.1.3-beta.70"), rows: []), .update("2.1.3-beta.70"))
        XCTAssertEqual(ConductorGate.entry(machine: mac("2.0.1"), rows: []), .update("2.0.1"))
        XCTAssertEqual(ConductorGate.entry(machine: nil, rows: []), .waiting)
    }

    // Gate: the empty state says one clear line (never nothing).
    func testEveryStateHasAVisibleLine() {
        XCTAssertNil(ConductorGate.line(for: .projects([])))
        XCTAssertEqual(ConductorGate.line(for: .start)?.title, "Start Conductor on a project")
        XCTAssertEqual(ConductorGate.line(for: .update("2.1.3-beta.70"))?.title, "Update Superagent on your Mac to use Conductor")
        XCTAssertEqual(ConductorGate.line(for: .update("2.1.3-beta.70"))?.detail, "This Mac runs 2.1.3-beta.70")
        XCTAssertFalse(ConductorGate.line(for: .waiting)!.detail.isEmpty)
    }

    // Gate: reading the rows from the chat list alone.
    func testRowsFromTheChatListCountOpenAgentsAndNeedNoAnswerFromTheMac() {
        let chats = [main("w1"), agent(1), agent(2, live: true), agent(3, closed: true), main("w2"),
                     WireChat(id: "plain", workspaceId: "w3", title: "Plain", updatedAt: 1, live: false, preview: nil)]
        let rows = ConductorGate.rows(fromChats: chats, names: ["w1": "landing-page"])
        XCTAssertEqual(rows.map(\.workspaceId), ["w1", "w2"])
        XCTAssertEqual(rows[0].total, 2, "a closed agent is not counted")
        XCTAssertEqual(rows[0].working, 1)
        XCTAssertEqual(rows[0].name, "landing-page")
        XCTAssertEqual(rows[1].name, "Project", "a project the tree has not named yet")
        XCTAssertEqual(ConductorGate.rows(fromChats: [agent(1)], names: [:]), [], "agents without a Main are not a Conductor")
    }

    // Gate: Settings says what the phone sees.
    func testSettingsFactsExplainWhatTheSidebarShowsAndWhy() {
        func dict(_ f: [(String, String)]) -> [String: String] { Dictionary(uniqueKeysWithValues: f) }
        let old = dict(ConductorGate.facts(machine: mac("2.1.3-beta.70"), rows: [], reachable: true))
        XCTAssertEqual(old["Mac runs"], "Superagent 2.1.3-beta.70")
        XCTAssertTrue(old["Conductor level"]!.hasPrefix("0 of 3"))
        XCTAssertTrue(old["Conductor level"]!.contains("read from the version"))
        XCTAssertEqual(old["Projects with a Conductor"], "none")
        XCTAssertEqual(old["The sidebar shows"], "Update Superagent on your Mac")
        XCTAssertNotNil(old["Needs"])
        let current = dict(ConductorGate.facts(machine: mac("2.1.3-beta.79", level: 3), rows: ConductorGate.rows(fromChats: [main()], names: ["w1": "api"]), reachable: true))
        XCTAssertTrue(current["Conductor level"]!.contains("reported by the Mac"))
        XCTAssertEqual(current["Projects with a Conductor"], "api")
        XCTAssertEqual(current["The sidebar shows"], "Its projects")
        XCTAssertNil(current["Needs"])
        XCTAssertEqual(dict(ConductorGate.facts(machine: nil, rows: [], reachable: false))["Mac"], "Not heard from yet")
    }

    // Gate: the connection itself (the welcome, the cache) feeds the same decision.
    @MainActor func testAConnectionReadsItsLevelFromTheWelcomeAndItsRowsFromTheChatList() {
        let m = PairedMachine(id: "gate-test", name: "Mac", relay: "wss://example.invalid", deviceId: "d",
                              secret: Data(repeating: 1, count: 32), token: "t", pairedAt: .now)
        let c = Connection(machine: m)
        let project = WireWorkspace(id: "w1", name: "Project", path: "/project", kind: "app", status: .idle)
        let tree = [WireGroup(id: "g1", name: "Projects", color: "", workspaces: [project])]
        // Only a known project's Conductor contributes to the entry; stale unknown rows stay hidden.
        c._applyForTests(.welcome(machine: mac("2.1.3-beta.78"), tree: tree,
                                 chats: [main(), agent(1), main("unknown-project")]))
        XCTAssertEqual(c.conductorLevel, 1)
        XCTAssertEqual(c.conductorRowsFromChats().count, 1)
        XCTAssertEqual(ConductorGate.entry(machine: c.info, rows: c.conductorRowsFromChats()), .projects(c.conductorRowsFromChats()))
        // The Mac updated and restarted: a new welcome says its level, and the entry follows it.
        c._applyForTests(.welcome(machine: mac("2.1.3-beta.79", level: 3), tree: [], chats: []))
        XCTAssertEqual(c.conductorLevel, 3)
        XCTAssertEqual(ConductorGate.entry(machine: c.info, rows: c.conductorRowsFromChats()), .start)
        c._applyForTests(.welcome(machine: mac("2.1.3-beta.70"), tree: [], chats: []))
        XCTAssertEqual(ConductorGate.entry(machine: c.info, rows: c.conductorRowsFromChats()), .update("2.1.3-beta.70"))
    }
}
