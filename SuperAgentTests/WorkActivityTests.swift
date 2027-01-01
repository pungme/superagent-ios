import ActivityKit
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
        XCTAssertEqual([g.headline, g.detail, g.word, g.asOf], ["3 agents working", "4 to check", "3", clock(f.at)])
        // The clock runs by itself, so it has to end where the Mac's word does.
        XCTAssertEqual(g.timer?.lowerBound, Date(timeIntervalSince1970: f.since! / 1000))
        XCTAssertEqual(g.timer?.upperBound, Date(timeIntervalSince1970: f.until / 1000))
        // VoiceOver hears since when, not every second.
        XCTAssertEqual(g.spoken, "Superagent, 3 agents working, since \(clock(f.since!)), 4 to check, as of \(clock(f.at))")
        f.since = nil
        XCTAssertEqual(glance(f).spoken, "Superagent, 3 agents working, 4 to check, as of \(clock(f.at))")
        XCTAssertNil(glance(f).timer, "Not known: no time is invented")
        var one = facts(0, 1, 4)
        one.done = 3; one.total = 7
        XCTAssertEqual([glance(one).headline, glance(one).detail], ["1 agent working", "3/7 steps · 4 to check"])
    }
    func testNeedsYouWinsAndSaysWhetherTheRestGoesOn() {
        XCTAssertEqual(glance(facts(1, 2)).headline, "1 agent needs you")
        XCTAssertEqual(glance(facts(1, 2, 4)).detail, "2 working · 4 to check")
        XCTAssertEqual(glance(facts(1, 2)).note, "Open to answer")
        XCTAssertEqual(glance(facts(2, 0)).headline, "2 agents need you")
        XCTAssertTrue(glance(facts(2, 0)).figures.isEmpty)
        XCTAssertNil(glance(facts(1, 2)).timer)
    }
    func testFinished() {
        var f = facts(0, 0)
        f.finishedAt = ms - 300_000
        XCTAssertEqual(glance(f).phase, .finished)
        XCTAssertEqual(glance(f).headline, "Finished \(clock(ms - 300_000))")
        XCTAssertEqual(glance(f).note, "Nothing is running")
        f.ready = 2
        XCTAssertEqual([glance(f).note, glance(f).detail], ["Open to check", "2 to check"])
        XCTAssertEqual(glance(f).word, "Done")
    }
    func testFinishedOnlyWhenItIs() {
        let all = WorkSamples.rest(now: now).map { glance($0) }
        XCTAssertEqual(all.map(\.headline), ["Finished \(clock(ms - 360_000))", "Nothing running", "Nothing running", "Nothing running", "Finished \(clock(ms - 480_000))"])
        XCTAssertEqual(all.map(\.phase), [.finished, .quiet, .quiet, .quiet, .finished])
        // Compact Island.
        XCTAssertEqual(all.map(\.word), ["Done", "1 waiting", "3 waiting", "Idle", "Done"])
        XCTAssertEqual(all.map(\.detail), ["2 to check", "1 waiting · 2 to check", "3 waiting · 2 to check", "2 to check", "2 to check"])
        // For what, only when the Mac knows it of every one of them.
        XCTAssertEqual(all.map { $0.lines.map(\.text) }, [[], ["Waiting for CI or a review", "Last finished"], ["Last finished"], ["Last finished"], []])
        for g in all {
            // VoiceOver says what the card says, on the Lock Screen and in every Island size.
            XCTAssertTrue(g.spoken.hasPrefix("Superagent, \(g.headline), "))
            XCTAssertTrue(g.figures.allSatisfy { g.spoken.contains($0.text) } && g.lines.allSatisfy { g.spoken.contains($0.text) })
            XCTAssertNil(g.timer); XCTAssertNil(g.strip); XCTAssertFalse(g.old)
        }
        XCTAssertEqual(all[1].spoken, "Superagent, Nothing running, 1 waiting, 2 to check, Waiting for CI or a review, Last finished \(clock(ms - 1_500_000)), as of \(clock(ms - 18_000))")
    }
    func testNothingRunningGivesWayToWorkQuestionsAndOldNews() {
        var f = WorkSamples.rest(now: now)[1]
        XCTAssertEqual(glance(f, stale: true).headline, "Last seen \(clock(f.at))")
        XCTAssertTrue(glance(f, stale: true).lines.isEmpty)
        f.away = true
        XCTAssertEqual(glance(f).headline, "Mac offline")
        XCTAssertTrue(glance(f).lines.isEmpty)
        f.away = nil; f.needsYou = 1
        XCTAssertEqual(glance(f).phase, .needsYou)
        f.needsYou = 0; f.working = 1
        XCTAssertEqual(glance(f).phase, .working)
        // Without the summary the words are the same.
        f.working = 0; f.more = nil
        XCTAssertEqual(glance(f).lines.map(\.text), ["Waiting for CI or a review"])
    }
    /// The app before this change reads the same bytes, without `rest`.
    func testAnOlderAppStillReadsIt() throws {
        struct Older: Decodable { var needsYou, working, ready: Int; var at, until: Double; var finishedAt: Double? }
        let f = WorkSamples.rest(now: now)[1]
        let old = try JSONDecoder().decode(Older.self, from: JSONEncoder().encode(f))
        XCTAssertEqual([old.needsYou, old.working, old.ready], [0, 0, 2])
        XCTAssertEqual(old.finishedAt, f.finishedAt)
    }
    func testOldNewsIsLastSeenNeverWorking() {
        var f = facts(0, 3)
        f.since = ms - 600_000
        // iOS says it is stale, or its time is simply over (a push that came late).
        for g in [glance(f, stale: true), glance(f, at: now.addingTimeInterval(600))] {
            XCTAssertEqual(g.phase, .lastSeen)
            XCTAssertEqual(g.headline, "Last seen \(clock(f.at))")
            XCTAssertEqual([g.note, g.detail], ["Open for the latest", "3 were working"])
            XCTAssertNil(g.timer)
            XCTAssertNil(g.asOf)
            XCTAssertTrue(g.old)
            XCTAssertEqual(g.spoken, "Superagent, Last seen \(clock(f.at)), Open for the latest, 3 were working")
        }
        XCTAssertEqual(glance(nil).headline, "Open to check")
    }
    func testMacAway() {
        var f = facts(0, 1)
        f.away = true
        f.since = ms - 600_000
        let g = glance(f)
        XCTAssertEqual([g.headline, g.note, g.detail, g.word], ["Mac offline", "Last seen \(clock(f.at))", "1 was working", "Offline"])
        XCTAssertNil(g.timer)
        XCTAssertEqual(glance(f, stale: true).phase, .offline)
    }
    func testTapOpensTheRequest() {
        var f = facts(1, 0)
        f.chat = "c 1"; f.request = "r1"
        let route = SummaryRoute(glance(f).url)
        XCTAssertEqual([route?.machineId, route?.chatId, route?.requestId], ["mac", "c 1", "r1"])
        XCTAssertNil(SummaryRoute(glance(facts(0, 0)).url)?.chatId)
    }

    func testSummaryWithoutTitlesNamesNobody() {
        let all = WorkSamples.rich(titles: false, now: now).map { glance($0) }
        XCTAssertEqual(all[0].progress, 3.0 / 7)
        XCTAssertNil(all[0].strip)
        XCTAssertEqual(all[0].lines.map(\.text), ["Last finished"], "The clock at the top says the rest")
        XCTAssertEqual(all[1].strip, .init(asks: 0, working: 5, ready: 2))
        XCTAssertEqual(all[2].lines.map(\.text), ["1 question, 1 permission", "At work in 5 projects", "Last finished"])
        XCTAssertEqual(all[2].lines[0].value, "since \(clock(ms - 540_000))")
        XCTAssertTrue(all[2].spoken.contains("1 question, 1 permission since"))
        XCTAssertTrue(all[3].lines.isEmpty, "Finished is the headline already")
        XCTAssertFalse(all.contains { $0.lines.contains(where: \.title) })
    }
    func testSummaryWithTitles() {
        let all = WorkSamples.rich(titles: true, now: now).map { glance($0) }
        XCTAssertEqual(all[2].lines.map(\.state), [.needsYou, .needsYou, .working])
        XCTAssertEqual(all[2].lines[2].value, "3/7 steps")
        XCTAssertEqual([all[2].unnamed(3), all[2].unnamed(1), all[1].unnamed(3), all[0].unnamed(2)], [16, 18, 2, 0])
        XCTAssertEqual(all[3].lines.map(\.text), ["New ticket page"])
        let bare = WorkSamples.rich(titles: true, now: now)[2].untitled
        XCTAssertFalse(String(decoding: try! JSONEncoder().encode(bare), as: UTF8.self).contains("poster"))
    }
    func testAtWorkCountsWhereSomebodyWorksAndSaysNoTimeItDoesNotKnow() {
        var f = WorkSamples.rich(titles: false, now: now)[4]
        XCTAssertEqual(glance(f).lines.map(\.text), ["2 questions, 1 permission", "At work in 1 project", "Last finished"])
        // After a gap the Mac knows who and how many, not since when.
        f.more?.asked = nil; f.more?.longest = nil; f.more?.last = nil
        XCTAssertEqual(glance(f).lines.map { [$0.text, $0.value] }, [["2 questions, 1 permission", ""], ["At work in 1 project", ""]])
        XCTAssertTrue(glance(f).spoken.contains("2 questions, 1 permission, At work in 1 project, as of"))
        f.more?.projects = 0
        XCTAssertEqual(glance(f).lines.count, 1, "Nothing to add to the figure above")
    }
    /// Off is the phone's word: a push from a Mac that has not heard of it still carries titles.
    func testSwitchedOffTheCardDrawsNoTitleWhateverThePushCarries() throws {
        let was = CardTitles.defaults?.object(forKey: CardTitles.key)
        defer { CardTitles.defaults?.set(was, forKey: CardTitles.key) }
        let card = WorkActivityAttributes(machineId: "mac", key: WorkActivityAttributes.newKey(), startedAt: now)
        for f in WorkSamples.rich(titles: true, now: now) {
            let push = WorkActivityAttributes.ContentState(f, key: card.key)
            let titles = try XCTUnwrap(push.opened(with: card.key)?.more?.rows).map(\.title)
            // As the widget calls it: it reads the switch itself.
            func drawn() -> WorkGlance { WorkGlance(push, card, stale: false, now: now) }
            CardTitles.shown = true
            XCTAssertTrue(drawn().lines.contains { titles.contains($0.text) })
            CardTitles.shown = false
            XCTAssertEqual(drawn(), glance(f.untitled))
            for t in titles { XCTAssertFalse(String(describing: drawn()).contains(t) || drawn().spoken.contains(t), t) }
            CardTitles.defaults?.removeObject(forKey: CardTitles.key)
            XCTAssertEqual(drawn(), glance(f.untitled), "Never chosen is off")
        }
    }
    func testSwitchingOffReachesTheCardBeforeAnyMacAnswers() {
        let was = CardTitles.shown, chosen = UserDefaults.standard.object(forKey: WorkActivityFollower.titlesKey)
        defer { CardTitles.shown = was; UserDefaults.standard.set(chosen, forKey: WorkActivityFollower.titlesKey) }
        CardTitles.shown = true
        UserDefaults.standard.set(false, forKey: WorkActivityFollower.titlesKey)
        CompanionSummaryPublisher.shared.titlesChanged()
        XCTAssertFalse(CardTitles.shown)
    }
    func testOldNewsAndOlderMacsHaveNoSummary() {
        var f = WorkSamples.rich(titles: true, now: now)[2]
        for g in [glance(f, stale: true), glance(f, at: now.addingTimeInterval(600))] {
            XCTAssertTrue(g.lines.isEmpty); XCTAssertNil(g.strip); XCTAssertNil(g.progress)
        }
        f.away = true
        XCTAssertTrue(glance(f).lines.isEmpty)
        f.away = nil; f.more = nil
        XCTAssertTrue(glance(f).lines.isEmpty); XCTAssertNil(glance(f).strip)
    }
    func testTheComputerIsOnlineOnlyWhileItsWordIsFresh() {
        let mac = WorkFacts.Mac(battery: .init(percent: 64, pluggedIn: false))
        for f in [facts(0, 3, 4), facts(1, 2), facts(0, 0)] + WorkSamples.rest(now: now) {
            let f = WorkSamples.with(mac, f), heard = Date(timeIntervalSince1970: f.at / 1000)
            let g = glance(f)
            XCTAssertEqual(g.computer, .init(heard: heard, battery: mac.battery))
            XCTAssertNil(g.asOf, "Said once: in the computer's line, which counts on by itself")
            XCTAssertTrue(g.spoken.hasSuffix("Mac online at \(clock(f.at)), battery 64 percent"), g.spoken)
            // The same card one moment before and after the Mac's word ends, and when iOS says it is stale.
            let end = Date(timeIntervalSince1970: f.until / 1000)
            XCTAssertNotNil(glance(f, at: end.addingTimeInterval(-1)).computer?.heard)
            for old in [glance(f, at: end), glance(f, stale: true)] {
                XCTAssertEqual([old.headline, old.note, old.word], ["Mac offline", "Last seen \(clock(f.at))", "Offline"])
                XCTAssertTrue(old.spoken.hasPrefix("Superagent, Mac offline, Last seen \(clock(f.at))"), old.spoken)
                XCTAssertEqual(old.computer, .init(battery: mac.battery))
                XCTAssertFalse(old.spoken.contains("online"))
                XCTAssertTrue(old.spoken.hasSuffix("when last seen battery 64 percent"), old.spoken)
            }
        }
        var away = WorkSamples.with(mac, facts(0, 3))
        away.away = true
        XCTAssertEqual(glance(away).computer, .init(battery: mac.battery))
        XCTAssertFalse(glance(away).spoken.contains("online"))
        // A Mac whose clock runs a little ahead: never news from the future.
        var ahead = WorkSamples.with(mac, facts(0, 3))
        ahead.at = ms + 30_000
        XCTAssertEqual(glance(ahead).computer?.heard, now)
    }
    func testTheCPUIsSaidOnlyWhileItIsNews() {
        let mac = WorkFacts.Mac(battery: .init(percent: 64, pluggedIn: false), cpu: 42)
        for f in [facts(0, 3, 4), facts(1, 2)] {
            let f = WorkSamples.with(mac, f), g = glance(f), end = Date(timeIntervalSince1970: f.until / 1000)
            XCTAssertEqual(g.computer?.cpu, 42)
            XCTAssertTrue(g.spoken.hasSuffix("Mac online at \(clock(f.at)), Mac CPU 42 percent, battery 64 percent"), g.spoken)
            XCTAssertFalse(g.word.contains("42"), "The small Island keeps its count")
            var away = f
            away.away = true
            for old in [glance(f, at: end), glance(f, stale: true), glance(away), glance(WorkActivityFollower.bounded(f, macFollows: false))] {
                XCTAssertNil(old.computer?.cpu)
                XCTAssertFalse(old.spoken.contains("CPU"), old.spoken)
            }
        }
        // An older Mac, and numbers that cannot be.
        XCTAssertFalse(glance(WorkSamples.with(WorkSamples.macs[0], facts(0, 3))).spoken.contains("CPU"))
        XCTAssertEqual([-3, 250].map { glance(WorkSamples.with(.init(cpu: $0), facts(0, 3))).computer?.cpu }, [0, 100])
    }
    /// "Offline" needs a Mac that was going to speak again. Without that the card only knows when it last heard something.
    func testOfflineIsNotSaidOfAMacThatOnlyStoppedFollowing() {
        let f = WorkSamples.with(WorkSamples.macs[0], facts(0, 3))
        XCTAssertEqual(WorkActivityFollower.bounded(f, macFollows: true), f)
        let alone = WorkActivityFollower.bounded(f, macFollows: false)
        for g in [glance(alone, at: now.addingTimeInterval(300)), glance(facts(0, 3), stale: true)] {
            XCTAssertEqual(g.phase, .lastSeen)
            XCTAssertEqual(g.headline, "Last seen \(clock(f.at))")
            XCTAssertFalse(g.spoken.localizedCaseInsensitiveContains("offline"))
        }
    }
    func testLowIsSaidOnlyNowAndOnlyWithoutTheCharger() {
        func low(_ percent: Int, _ pluggedIn: Bool, stale: Bool = false) -> Bool? {
            glance(WorkSamples.with(.init(battery: .init(percent: percent, pluggedIn: pluggedIn)), facts(0, 1)), stale: stale).computer?.low
        }
        XCTAssertEqual([low(20, false), low(21, false), low(5, true), low(5, false, stale: true)], [true, false, false, false])
    }
    func testNoBatteryAndOlderMac() {
        let desktop = WorkSamples.with(.init(), facts(0, 3))
        XCTAssertEqual(glance(desktop).computer, .init(heard: Date(timeIntervalSince1970: desktop.at / 1000)))
        XCTAssertFalse(glance(desktop).spoken.contains("battery"))
        XCTAssertNil(glance(desktop, stale: true).computer, "Nothing to say of it")
        // An older Mac, or the last word on a card: as before, with the time of the news.
        XCTAssertNil(glance(facts(0, 3)).computer)
        XCTAssertEqual(glance(facts(0, 3)).asOf, clock(facts(0, 3).at))
    }
    /// The app on the phone may be the older one: it reads what it knows (WorkFacts as of 1.0.20).
    func testAnOlderAppReadsANewMac() throws {
        struct Older: Decodable { var needsYou: Int, working: Int, ready: Int, at: Double, until: Double; var more: WorkFacts.More?; var rest: WorkFacts.Rest? }
        let f = WorkSamples.with(WorkSamples.macs[0], WorkSamples.rich(titles: false)[1])
        XCTAssertEqual(try JSONDecoder().decode(Older.self, from: JSONEncoder().encode(f)).working, 5)
    }

    /// The Mac's own bytes (superagent-desktop fixtures/companion/work-activity.json), as Apple delivers them.
    func testOpensWhatTheMacSealed() throws {
        for name in ["work-activity", "work-activity-more", "work-activity-rest", "work-activity-mac", "work-activity-cpu"] { try opens(name) }
    }
    private func opens(_ name: String) throws {
        struct Vector: Decodable { var key: Data; var facts: WorkFacts; var sealed: String }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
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
            XCTAssertEqual([g.headline, g.note, g.word], ["Open to check", "No news from your Mac", "Check"])
            XCTAssertTrue(g.figures.isEmpty)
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
        guard case .req(_, "activity.forget", _)? = WorkActivityFollower.farewell(to: "a") else { return XCTFail("nothing said") }
        XCTAssertNil(WorkActivityFollower.farewell(to: "a"))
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
        // Nothing ran, an agent only waited: the same question stays away, its next one gets a card.
        var waits = facts(1, 0)
        waits.chat = "c"; waits.request = "r1"
        var ready = waits; ready.ready = 3
        XCTAssertEqual(WorkActivityFollower.run(waits, machineId: "m"), WorkActivityFollower.run(ready, machineId: "m"))
        var next = waits; next.request = "r2"
        XCTAssertNotEqual(WorkActivityFollower.run(waits, machineId: "m"), WorkActivityFollower.run(next, machineId: "m"))
    }

    /// The Mac ends a card that iOS is about to end (work-activity.ts `endMs`): over on any clock.
    func testTheMacsLastWordOnALongCardReadsLastSeen() {
        var f = facts(0, 2)
        f.since = ms - 8 * 3_600_000; f.until = 0
        for at in [now, now.addingTimeInterval(-60)] {
            let g = glance(f, at: at)
            XCTAssertEqual([g.headline, g.detail], ["Last seen \(clock(f.at))", "2 were working"])
            XCTAssertNil(g.timer)
        }
    }
    func testOnlyACardThePersonSwipedAwayStaysAway() {
        let card = WorkActivityFollower.LastCard(id: "a", run: "m|5", startedAt: now)
        func after(_ s: ActivityState?, hours: Double) -> WorkActivityFollower.LastCard? {
            WorkActivityFollower.remembered(card, state: s, now: now.addingTimeInterval(hours * 3600))
        }
        XCTAssertEqual(after(.active, hours: 1), card)
        XCTAssertEqual(after(.stale, hours: 1), card)
        // Ended by iOS or the Mac, still on the Lock Screen: the same work gets a new one.
        XCTAssertNil(after(.ended, hours: 1))
        XCTAssertNil(after(.ended, hours: 8.5))
        // Only an observed dismissal counts; mere absence after a launch does not.
        XCTAssertEqual(after(.dismissed, hours: 1)?.dismissed, true)
        XCTAssertNil(after(nil, hours: 1))
        // Ended after its eight hours and taken off the Lock Screen by iOS.
        XCTAssertNil(after(nil, hours: 8))
        XCTAssertNil(after(.dismissed, hours: 12))
        // Even an observed dismissal expires while the same work continues.
        XCTAssertNil(WorkActivityFollower.remembered(after(.dismissed, hours: 1), state: nil, now: now.addingTimeInterval(9 * 3600)))
        XCTAssertNil(WorkActivityFollower.remembered(nil, state: nil, now: now))
    }
    func testTheLastCardIsKeptAcrossLaunches() {
        let was = WorkActivityFollower.last
        defer { WorkActivityFollower.last = was }
        let card = WorkActivityFollower.LastCard(id: "a", run: "m|5", startedAt: now, dismissed: true)
        WorkActivityFollower.last = card
        XCTAssertEqual(WorkActivityFollower.last, card)
        WorkActivityFollower.forgetRun()
        XCTAssertNil(WorkActivityFollower.last)
    }

    /// A Mac played frame by frame: `ahead` is how far its clock runs before this phone's.
    private final class Mac {
        var asked: [String] = []
        var startedAt: Double?
        var working = 1
        var ahead: Double = 0
    }
    private func connection(_ mac: Mac) async -> Connection {
        let c = Connection(machine: PairedMachine(id: "work-\(UUID().uuidString)", name: "Mac", relay: "wss://example.invalid",
                                                  deviceId: "d", secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now))
        c.frameHook = { [weak c] frame in
            guard case let .req(id, method, params) = frame, method.hasPrefix("activity.") else { return }
            mac.asked.append(method)
            if case let .object(o)? = params, case let .number(n)? = o["startedAt"] { mac.startedAt = n }
            // More began to work between the card's start and its registration.
            if method == "activity.register" { mac.working = 4 }
            let at = (Date().timeIntervalSince1970 + mac.ahead) * 1000
            let f = WorkFacts(needsYou: 0, working: mac.working, ready: 0, at: at, until: at + 600_000)
            let data = method == "activity.facts" ? try! JSONEncoder().encode(f) : Data("{}".utf8)
            Task { @MainActor in c?._applyForTests(.res(id: id, result: .success(data))) }
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.38", protocolVersion: 1, remoteControl: nil,
                                                       conductor: 17, workActivity: 1), tree: [], chats: []))
        try? await Task.sleep(for: .milliseconds(40))
        return c
    }
    func testAnAddressBringsTheMacsNewestWordNotTheCardsFirst() async {
        WorkActivityFollower.followed = []
        defer { WorkActivityFollower.followed = [] }
        let mac = Mac(), c = await connection(mac)
        let card = WorkActivityAttributes(ready: CardKeys.entry(for: c.machine.id)!.id, startedAt: now)
        let f = await WorkActivityFollower.follow(Data([1, 2]), card, c)
        XCTAssertEqual(f?.working, 4)
        XCTAssertEqual(mac.asked, ["activity.facts", "activity.register", "activity.facts"])
        XCTAssertEqual(mac.startedAt, ms, "The Mac ends the card before iOS does")
        XCTAssertEqual(WorkActivityFollower.followed, [c.machine.id])
    }
    func testAMacWhoseClockIsOffDoesNotFollow() async {
        WorkActivityFollower.followed = []
        defer { WorkActivityFollower.followed = [] }
        for ahead in [3600.0, -3600] {
            let mac = Mac(), c = await connection(mac)
            mac.ahead = ahead
            let own = await WorkActivityFollower.ask(c)
            XCTAssertNil(own.facts)
            XCTAssertTrue(own.offClock)
            let card = WorkActivityAttributes(ready: CardKeys.entry(for: c.machine.id)!.id, startedAt: now)
            let f = await WorkActivityFollower.follow(Data([1, 2]), card, c)
            XCTAssertNil(f)
            XCTAssertFalse(mac.asked.contains("activity.register"), "It pushes at once when registered, with times that mean nothing here")
            XCTAssertTrue(WorkActivityFollower.followed.isEmpty)
        }
        let answered = now.addingTimeInterval(20)
        XCTAssertTrue(WorkActivityFollower.inStep(ms - 59_000, asked: now, answered: answered))
        XCTAssertTrue(WorkActivityFollower.inStep(ms + 79_000, asked: now, answered: answered), "A slow answer is not a wrong clock")
        XCTAssertFalse(WorkActivityFollower.inStep(ms + 81_000, asked: now, answered: answered))
    }
}
