import CryptoKit
import XCTest
@testable import SuperAgent

@MainActor
final class WorkActivityTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_900_000_000)
    private var ms: Double { now.timeIntervalSince1970 * 1000 }
    private func clock(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
    }
    private func facts(_ needs: Int, _ working: Int, _ ready: Int = 0) -> WorkFacts {
        .init(needsYou: needs, working: working, ready: ready, at: ms - 10_000, until: ms + 590_000)
    }
    private func glance(_ f: WorkFacts?, stale: Bool = false, at: Date? = nil) -> WorkGlance {
        WorkGlance(f, machineId: "mac", stale: stale, now: at ?? now)
    }

    func testWorkingSaysSoWithHowManyAndSinceWhen() {
        var f = facts(0, 3, 4)
        f.since = ms - 600_000
        let g = glance(f)
        XCTAssertEqual(g.phase, .working)
        XCTAssertEqual([g.headline, g.detail, g.word, g.count], ["Still working", "3 agents · 4 ready to check", "Working", "3"])
        // The clock runs by itself, so it has to end where the Mac's word does.
        XCTAssertEqual(g.timer?.lowerBound, Date(timeIntervalSince1970: f.since! / 1000))
        XCTAssertEqual(g.timer?.upperBound, Date(timeIntervalSince1970: f.until / 1000))
        f.since = nil
        XCTAssertNil(glance(f).timer, "Not known: no time is invented")
        var one = facts(0, 1, 4)
        one.done = 3; one.total = 7
        XCTAssertEqual(glance(one).detail, "1 agent · 3 of 7 steps")
    }
    func testNeedsYouWinsAndSaysWhetherTheRestGoesOn() {
        XCTAssertEqual(glance(facts(1, 2)).headline, "1 agent needs you")
        XCTAssertEqual(glance(facts(1, 2)).detail, "2 still working")
        XCTAssertEqual(glance(facts(2, 0)).headline, "2 agents need you")
        XCTAssertEqual(glance(facts(2, 0)).detail, "Nothing else is running")
        XCTAssertNil(glance(facts(1, 2)).timer)
    }
    func testFinished() {
        var f = facts(0, 0)
        f.finishedAt = ms - 300_000
        XCTAssertEqual(glance(f).phase, .finished)
        XCTAssertEqual(glance(f).headline, "Finished \(clock(ms - 300_000))")
        XCTAssertEqual(glance(f).detail, "Nothing is running")
        XCTAssertEqual(glance(f).word, "Done")
    }
    func testOldNewsIsLastSeenNeverWorking() {
        var f = facts(0, 3)
        f.since = ms - 600_000
        // iOS says it is stale, or its time is simply over (a push that came late).
        for g in [glance(f, stale: true), glance(f, at: now.addingTimeInterval(600))] {
            XCTAssertEqual(g.phase, .lastSeen)
            XCTAssertEqual(g.headline, "Last seen \(clock(f.at))")
            XCTAssertEqual(g.detail, "3 were working · Open to check")
            XCTAssertNil(g.timer)
            XCTAssertNil(g.count)
        }
        XCTAssertEqual(glance(nil).headline, "Open to check")
    }
    func testMacAway() {
        var f = facts(0, 1)
        f.away = true
        f.since = ms - 600_000
        let g = glance(f)
        XCTAssertEqual([g.headline, g.detail, g.word], ["Mac away", "Last seen \(clock(f.at)) · 1 was working", "Away"])
        XCTAssertNil(g.timer)
        XCTAssertEqual(glance(f, stale: true).phase, .away)
    }
    func testTapOpensTheRequest() {
        var f = facts(1, 0)
        f.chat = "c 1"; f.request = "r1"
        let route = SummaryRoute(glance(f).url)
        XCTAssertEqual([route?.machineId, route?.chatId, route?.requestId], ["mac", "c 1", "r1"])
        XCTAssertNil(SummaryRoute(glance(facts(0, 0)).url)?.chatId)
    }

    /// The Mac's own bytes (superagent-desktop fixtures/companion/work-activity.json), as Apple delivers them.
    func testOpensWhatTheMacSealed() throws {
        struct Vector: Decodable { var key: Data; var facts: WorkFacts; var sealed: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "work-activity", withExtension: "json"))
        let v = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: url))
        let state = try JSONDecoder().decode(WorkActivityAttributes.ContentState.self,
                                             from: JSONEncoder().encode(["sealed": v.sealed]))
        XCTAssertEqual(state.opened(with: v.key), v.facts)
        XCTAssertNil(state.opened(with: WorkActivityAttributes.newKey()), "Another card's key opens nothing")
        XCTAssertNil(WorkFacts.open("AAAA", key: v.key))
        XCTAssertEqual(WorkActivityAttributes.newKey().count, 32)
        XCTAssertNotEqual(WorkActivityAttributes.newKey(), WorkActivityAttributes.newKey())
    }

    /// Without the card's key nothing gets on it: not the relay, not Apple, not a holder of the token.
    func testAnUpdateThatIsNotSealedShowsNothingOfIt() throws {
        let card = WorkActivityAttributes(machineId: "mac", key: WorkActivityAttributes.newKey(), startedAt: now)
        let forged = Data(#"{"facts":{"needsYou":0,"working":9,"ready":0,"at":\#(ms),"until":\#(ms + 9e9),"chat":"CHOSEN","request":"CHOSEN-R"}}"#.utf8)
        let state = try JSONDecoder().decode(WorkActivityAttributes.ContentState.self, from: forged)
        for at in [now, now.addingTimeInterval(86_400)] {
            let g = WorkGlance(state, card, stale: false, now: at)
            XCTAssertEqual([g.headline, g.detail, g.word], ["Open to check", "No news from your Mac", "Check"])
            XCTAssertNil(g.count)
            XCTAssertNil(g.timer)
            XCTAssertEqual(g.url.absoluteString, "superagent://summary?machine=mac")
        }
    }
    /// The app's own updates go the same way, so there is no other door.
    func testTheAppSealsItsOwnUpdates() throws {
        var f = facts(1, 2); f.chat = "chat-1"
        let key = WorkActivityAttributes.newKey()
        let state = WorkActivityAttributes.ContentState(f, key: key)
        XCTAssertEqual(state.opened(with: key), f)
        XCTAssertNil(state.opened(with: WorkActivityAttributes.newKey()))
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(state), as: UTF8.self).contains("chat-1"))
    }
    /// Cards that are gone, or whose Mac was removed, are reported until their Mac heard it.
    func testAMacIsToldOfACardThatIsGone() {
        WorkActivityFollower.followed = []
        defer { WorkActivityFollower.followed = [] }
        WorkActivityFollower.followed = ["a", "b"]
        XCTAssertEqual(WorkActivityFollower.gone(card: "a"), ["b"])
        XCTAssertEqual(WorkActivityFollower.gone(card: nil), ["a", "b"])
        // Removed on the phone: said on the way out, once, and only to a Mac that follows a card.
        let c = Connection(machine: .init(id: "a", name: "Mac", relay: "wss://relay.invalid", deviceId: "d",
                                          secret: Data(count: 32), token: "t", pairedAt: now))
        var said: [String] = []
        c.frameHook = { if case .req(_, let method, _) = $0 { said.append(method) } }
        WorkActivityFollower.leave(c)
        WorkActivityFollower.leave(c)
        XCTAssertEqual(said, ["activity.forget"])
        XCTAssertEqual(WorkActivityFollower.followed, ["b"])
    }

    func testOlderMacCountsAgentsAndOtherRunningChats() {
        func item(_ id: String, _ s: CompanionSummary.WorkState) -> CompanionSummary.Item {
            .init(id: id, projectId: "p", state: s, updatedAt: now, title: "PRIVATE")
        }
        func chat(_ id: String, live: Bool, _ role: String? = nil) -> WireChat {
            .init(id: id, workspaceId: "p", title: "PRIVATE", updatedAt: 0, live: live, preview: nil, conductor: role)
        }
        let mac = CompanionSummary.Machine(id: "mac", observedAt: now, connection: .connected, projects: [],
                                           items: [item("a", .working), item("b", .ready)])
        let chats = [chat("a", live: true, "session"), chat("main", live: true, "main"), chat("solo", live: true), chat("old", live: false)]
        let f = WorkActivityFollower.count(mac, chats: chats, was: nil, now: now)
        XCTAssertEqual([f.needsYou, f.working, f.ready], [0, 3, 1])
        XCTAssertEqual(f.until - f.at, WorkActivityFollower.alone)
        XCTAssertFalse(String(decoding: try! JSONEncoder().encode(f), as: UTF8.self).contains("PRIVATE"))
        // Finished keeps its first time through later looks.
        let none = CompanionSummary.Machine(id: "mac", observedAt: now, connection: .connected, projects: [], items: [])
        let done = WorkActivityFollower.count(none, chats: [], was: nil, now: now)
        XCTAssertEqual(WorkActivityFollower.count(none, chats: [], was: done, now: now.addingTimeInterval(60)).finishedAt, done.finishedAt)
    }
    func testTheMacsWordIsShortUntilItFollowsTheCard() {
        var f = facts(0, 1)
        f.until = f.at + WorkActivityFollower.word
        XCTAssertEqual(WorkActivityFollower.bounded(f, macFollows: false).until, f.at + WorkActivityFollower.alone)
        XCTAssertEqual(WorkActivityFollower.bounded(f, macFollows: true).until, f.until)
    }
    func testDismissedStaysAwayOnlyForTheSameRun() {
        var f = facts(0, 1)
        f.since = 5
        var later = f; later.working = 4; later.chat = "other"
        XCTAssertEqual(WorkActivityFollower.run(f, machineId: "m"), WorkActivityFollower.run(later, machineId: "m"))
        later.since = 9
        XCTAssertNotEqual(WorkActivityFollower.run(f, machineId: "m"), WorkActivityFollower.run(later, machineId: "m"))
    }
}
