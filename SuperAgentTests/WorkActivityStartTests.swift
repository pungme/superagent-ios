import XCTest
import ActivityKit
@testable import SuperAgent

/// A card that the Mac starts while the app is closed (ActivityKit's push-to-start).
@MainActor
final class WorkActivityStartTests: XCTestCase {
    private typealias Follower = WorkActivityFollower
    private typealias Card = Activity<WorkActivityAttributes>
    private var saved: (enabled: Any?, followed: Set<String>, waiting: Set<String>, last: WorkActivityFollower.LastCard?)!

    override func setUp() async throws {
        saved = (UserDefaults.standard.object(forKey: CompanionSummaryPublisher.activityKey), Follower.followed, Follower.waiting, Follower.last)
        CompanionSummaryPublisher.shared.stop()
        UserDefaults.standard.set(true, forKey: CompanionSummaryPublisher.activityKey)
        Follower.followed = []; Follower.waiting = []; Follower.last = nil
        await Follower.end(nil, immediate: true)
    }
    override func tearDown() async throws {
        await Follower.end(nil, immediate: true)
        Follower.startToken = nil
        UserDefaults.standard.set(saved.enabled, forKey: CompanionSummaryPublisher.activityKey)
        (Follower.followed, Follower.waiting, Follower.last) = (saved.followed, saved.waiting, saved.last)
    }

    /// A made-up Mac that notes what it is told.
    private final class Mac {
        var told: [(method: String, params: [String: JSONValue])] = []
        var facts = WorkFacts(needsYou: 0, working: 0, ready: 0, at: 0, until: 0)
        var ahead: Double = 0
        func last(_ method: String) -> [String: JSONValue]? { told.last { $0.method == method }?.params }
    }
    private func pair(_ id: String) -> PairedMachine {
        PairedMachine(id: id, name: "Test Mac", relay: "wss://example.invalid", deviceId: "d",
                      secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
    }
    private func connect(_ app: AppState, _ machine: PairedMachine, _ mac: Mac, level: Int = 2) async -> Connection {
        let c = app.connection(for: machine)
        c.frameHook = { [weak c] frame in
            guard case let .req(id, method, params) = frame else { return }
            if case let .object(o)? = params { mac.told.append((method, o)) } else { mac.told.append((method, [:])) }
            var f = mac.facts
            f.at = (Date().timeIntervalSince1970 + mac.ahead) * 1000; f.until = f.at + 600_000
            let data = method == "activity.facts" ? try! JSONEncoder().encode(f) : Data("{}".utf8)
            Task { @MainActor in c?._applyForTests(.res(id: id, result: .success(data))) }
        }
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.39", protocolVersion: 1, remoteControl: nil,
                                                       conductor: 17, workActivity: level), tree: [], chats: []))
        try? await Task.sleep(for: .milliseconds(40))
        mac.told = []
        return c
    }
    private var live: [Card] { Card.activities.filter { $0.activityState != .ended && $0.activityState != .dismissed } }

    /// The attributes exactly as the Mac's push carries them: no key, no Mac.
    func testAPushedCardFindsItsKeyOnThePhone() throws {
        let entry = try XCTUnwrap(CardKeys.entry(for: "mac-a"))
        defer { CardKeys.forgetAll() }
        XCTAssertEqual(CardKeys.entry(for: "mac-a"), entry, "One key for a Mac: a push on its way must still find it")
        XCTAssertEqual(entry.key.count, 32)
        let json = Data(#"{"ready":"\#(entry.id)","startedAt":800000000}"#.utf8)
        let card = try JSONDecoder().decode(WorkActivityAttributes.self, from: json)
        XCTAssertEqual([card.machineId, card.key.base64EncodedString()], ["mac-a", entry.key.base64EncodedString()])
        XCTAssertEqual(card.startedAt, Date(timeIntervalSinceReferenceDate: 800_000_000))
        // Nor does it come back out into what iOS keeps.
        let kept = String(decoding: try JSONEncoder().encode(card), as: UTF8.self)
        XCTAssertFalse(kept.contains(entry.key.base64EncodedString()))
        XCTAssertFalse(kept.contains("mac-a"))
        var f = WorkFacts(needsYou: 0, working: 2, ready: 0, at: Date.now.timeIntervalSince1970 * 1000, until: Date.now.timeIntervalSince1970 * 1000 + 600_000)
        f.chat = "c"
        let state = WorkActivityAttributes.ContentState(f, key: entry.key)
        XCTAssertEqual(WorkGlance(state, card, stale: false).headline, "2 agents working")
        // The key is forgotten: nothing can be read any more, and nothing breaks.
        CardKeys.forgetAll()
        XCTAssertEqual(WorkGlance(state, card, stale: false).headline, "Open to check")
    }
    /// The Mac's own push (superagent-desktop fixtures/companion/work-activity-start.json), as iOS decodes it.
    func testOpensTheStartTheMacSends() throws {
        struct Push: Decodable {
            struct Aps: Decodable {
                var type: String, attributes: WorkActivityAttributes, state: WorkActivityAttributes.ContentState
                enum CodingKeys: String, CodingKey { case type = "attributes-type", attributes, state = "content-state" }
            }
            var machineId: String, key: Data, facts: WorkFacts, aps: Aps
        }
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "work-activity-start", withExtension: "json"))
        let raw = try Data(contentsOf: url)
        let push = try JSONDecoder().decode(Push.self, from: raw)
        XCTAssertEqual(push.aps.type, String(describing: WorkActivityAttributes.self))
        let card = push.aps.attributes
        XCTAssertEqual(card.startedAt.timeIntervalSince1970 * 1000, push.facts.at, accuracy: 1000)
        XCTAssertNil(push.aps.state.opened(with: card.key), "Without the phone's own key nothing opens")
        XCTAssertTrue(CardKeys.save([.init(id: "start-key-1", machineId: push.machineId, key: push.key)]))
        defer { CardKeys.forgetAll() }
        XCTAssertEqual(push.aps.state.opened(with: card.key), push.facts)
        XCTAssertEqual(card.machineId, push.machineId)
    }
    /// What the relay could send with the start token it sees: a key of its own, and the Mac's id.
    private func forged(_ machineId: String, _ key: Data, ready: String? = nil) throws -> WorkActivityAttributes {
        let named = ready.map { #""ready":"\#($0)","# } ?? ""
        // Started later than any real card.
        let json = #"{\#(named)"machineId":"\#(machineId)","key":"\#(key.base64EncodedString())","startedAt":900000000}"#
        return try JSONDecoder().decode(WorkActivityAttributes.self, from: Data(json.utf8))
    }
    func testAKeyOrAMacInAPushIsNeverTaken() throws {
        let theirs = WorkActivityAttributes.newKey()
        let entry = try XCTUnwrap(CardKeys.entry(for: "mac-b"))
        defer { CardKeys.forgetAll() }
        let ms = Date.now.timeIntervalSince1970 * 1000
        let state = WorkActivityAttributes.ContentState(.init(needsYou: 3, working: 0, ready: 0, at: ms, until: ms + 600_000), key: theirs)
        // Also beside a name that is right: what came with it is a reason to trust none of it.
        for card in [try forged("mac-b", theirs), try forged("mac-b", theirs, ready: entry.id), try forged("mac-b", entry.key)] {
            XCTAssertTrue(card.key.isEmpty)
            XCTAssertEqual(card.machineId, "")
            XCTAssertNil(card.ready)
            XCTAssertEqual(WorkGlance(state, card, stale: false).headline, "Open to check")
        }
        // A sample's key is for previews and does not get out of them.
        let sample = WorkActivityAttributes(machineId: "mac-b", key: theirs, startedAt: .now)
        XCTAssertEqual(sample.key, theirs)
        let sent = try JSONEncoder().encode(sample)
        XCTAssertFalse(String(decoding: sent, as: UTF8.self).contains(theirs.base64EncodedString()))
        XCTAssertTrue(try JSONDecoder().decode(WorkActivityAttributes.self, from: sent).key.isEmpty)
    }
    /// The whole way of the review's case (#906): the card goes, and nothing is registered or sealed with its key.
    func testAForgedStartIsEndedAndItsKeyNeverReachesTheMac() async throws {
        let machine = pair("start-x"), mac = Mac(), app = AppState(machines: [machine])
        mac.facts.working = 2; mac.facts.since = 5
        let c = await connect(app, machine, mac)
        defer { c.disconnect() }
        let theirs = WorkActivityAttributes.newKey()
        Follower.startToken = Data([1])
        let unknown = WorkActivityAttributes(ready: "made-up-name", startedAt: .now.addingTimeInterval(99))
        for attributes in [try forged(machine.id, theirs), unknown] {
            let state = WorkActivityAttributes.ContentState(mac.facts, key: theirs)
            func forgedCard() throws -> Card {
                try Card.request(attributes: attributes, content: .init(state: state, staleDate: nil), pushType: nil)
            }
            // iOS wakes the app for it.
            let woken = try forgedCard()
            await Follower.adopt(woken.id, app)
            XCTAssertFalse(live.contains { $0.id == woken.id })
            // Or the app is opened and finds it there, beside its own.
            let found = try forgedCard()
            await Follower.update(app, snapshot: .empty, useSnapshot: false)
            XCTAssertFalse(live.contains { $0.id == found.id })
            XCTAssertEqual(live.count, 1)
            // Its address comes: nobody is told.
            mac.told = []
            let f = await Follower.follow(Data([5, 6]), attributes, c)
            XCTAssertNil(f)
            XCTAssertNil(mac.last("activity.register"))
        }
        let own = try XCTUnwrap(live.first), key = try XCTUnwrap(CardKeys.entry(for: machine.id)?.key)
        XCTAssertEqual(own.content.state.opened(with: key)?.working, 2)
        XCTAssertNil(own.content.state.opened(with: theirs))
        XCTAssertFalse(mac.told.contains { $0.params["key"] == .string(theirs.base64EncodedString()) })
    }
    /// Another Mac's key is not this one's either.
    func testACardIsOnlyRegisteredWithItsOwnMac() async throws {
        let machine = pair("start-y"), mac = Mac(), app = AppState(machines: [machine])
        let c = await connect(app, machine, mac)
        defer { c.disconnect(); CardKeys.forgetAll() }
        let other = try XCTUnwrap(CardKeys.entry(for: "another-mac"))
        let f = await Follower.follow(Data([5]), .init(ready: other.id, startedAt: .now), c)
        XCTAssertNil(f)
        XCTAssertNil(mac.last("activity.register"))
    }
    /// A card 1.0.20 started is still there after the update: it is replaced at the first look, for the same work.
    func testACardOfAnOlderVersionIsReplacedAtOnce() async throws {
        let machine = pair("start-z"), mac = Mac(), app = AppState(machines: [machine])
        mac.facts.working = 1; mac.facts.since = 5
        let c = await connect(app, machine, mac)
        defer { c.disconnect() }
        let old = try Card.request(attributes: try forged(machine.id, WorkActivityAttributes.newKey()),
                                   content: .init(state: .init(mac.facts, key: WorkActivityAttributes.newKey()), staleDate: nil), pushType: nil)
        Follower.last = .init(id: old.id, run: "\(machine.id)|5", startedAt: .now)
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertEqual(live.count, 1, "Ending the old one is not a swipe")
        XCTAssertNotEqual(live.first?.id, old.id)
        XCTAssertNotNil(live.first?.attributes.ready)
        XCTAssertEqual(Follower.last?.dismissed, false)
    }

    /// Finding 3 (#906): a Mac that never answers, and iOS that wants its time back.
    func testTheBackgroundTimeIsGivenBackInTime() async {
        let c = Connection(machine: pair("start-w"))
        defer { c.disconnect() }
        var began = 0, ended = 0
        var expire: (@MainActor @Sendable () -> Void)?
        let time = Follower.BackgroundTime(begin: { expire = $0; began += 1; return .init(rawValue: 7) },
                                           end: { XCTAssertEqual($0.rawValue, 7); ended += 1 })
        // Not connected: it waits for the link, but not longer than the limit.
        var t = ContinuousClock.now
        await Follower.within(c, limit: .milliseconds(200), time: time) { _ in XCTFail("no link") }
        XCTAssertLessThan(ContinuousClock.now - t, .seconds(3))
        XCTAssertEqual([began, ended], [1, 1])
        // Connected, and a request that is never answered (30 s each).
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.39", protocolVersion: 1, remoteControl: nil,
                                                       conductor: 17, workActivity: 2), tree: [], chats: []))
        t = .now
        await Follower.within(c, limit: .milliseconds(200), time: time) { c in _ = await Follower.ask(c) }
        XCTAssertLessThan(ContinuousClock.now - t, .seconds(3))
        XCTAssertEqual([began, ended], [2, 2])
        // iOS says stop long before the limit.
        t = .now
        Task { try? await Task.sleep(for: .milliseconds(100)); expire?() }
        await Follower.within(c, limit: .seconds(60), time: time) { c in _ = await Follower.ask(c) }
        XCTAssertLessThan(ContinuousClock.now - t, .seconds(3))
        XCTAssertEqual([began, ended], [3, 3])
        // Done in time: given back once.
        await Follower.within(c, time: time) { _ in }
        XCTAssertEqual([began, ended], [4, 4])
    }

    /// The re-check's notes A to C: called off means over, at once and for good.
    func testAVisitThatIsCalledOffStops() async {
        let c = Connection(machine: pair("start-v"))
        defer { c.disconnect() }
        // A: the wait for the link does not go on in a cancelled task.
        let wait = Task { await c.waitUntilConnected(timeout: 20) }
        try? await Task.sleep(for: .milliseconds(50))
        var t = ContinuousClock.now
        wait.cancel()
        let linked = await wait.value
        XCTAssertFalse(linked)
        XCTAssertLessThan(ContinuousClock.now - t, .seconds(3))
        // B: cancelled from outside (a new card took over), the work hears it.
        c._applyForTests(.welcome(machine: WireMachine(name: "Mac", appVersion: "2.1.39", protocolVersion: 1, remoteControl: nil,
                                                       conductor: 17, workActivity: 2), tree: [], chats: []))
        var ended = 0, heard = false
        let time = Follower.BackgroundTime(begin: { _ in .init(rawValue: 7) }, end: { _ in ended += 1 })
        let visit = Task {
            await Follower.within(c, limit: .seconds(60), time: time) { _ in
                try? await Task.sleep(for: .seconds(60))
                heard = Task.isCancelled
            }
        }
        try? await Task.sleep(for: .milliseconds(50))
        t = .now
        visit.cancel()
        await visit.value
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertLessThan(ContinuousClock.now - t, .seconds(3))
        XCTAssertTrue(heard)
        XCTAssertEqual(ended, 1)
        // C: iOS has no time to give at all: nothing starts, and what it gave goes back.
        ended = 0
        await Follower.within(c, time: .init(begin: { $0(); return .init(rawValue: 7) }, end: { _ in ended += 1 })) { _ in
            XCTFail("over before it began")
        }
        XCTAssertEqual(ended, 1)
    }
    private nonisolated static func macEnds(_ id: String) async {
        for card in Card.activities where card.id == id {
            await card.end(nil, dismissalPolicy: .after(.now.addingTimeInterval(1800)))
        }
    }
    /// Note E: the Mac ended it, the person may still read it.
    func testAFinishedCardStaysWhenTheAppIsStartedAnew() async throws {
        let machine = pair("start-u"), app = AppState(machines: [machine])
        let entry = try XCTUnwrap(CardKeys.entry(for: machine.id))
        let card = try pushed(entry, working: 1, since: 5)
        await Follower.adopt(card.id, app)
        await Self.macEnds(card.id)
        Follower.adopted = []
        await Follower.adopt(card.id, app)
        XCTAssertTrue(Card.activities.contains { $0.id == card.id && $0.activityState == .ended })
    }

    func testTheMacIsGivenTheStartTokenAndTheKey() async throws {
        let machine = pair("start-a"), mac = Mac(), app = AppState(machines: [machine])
        let c = await connect(app, machine, mac)
        defer { c.disconnect() }
        Follower.startToken = Data([0xab, 0xcd])
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        let p = try XCTUnwrap(mac.last("activity.standby"))
        let entry = try XCTUnwrap(CardKeys.entry(for: machine.id))
        XCTAssertEqual(p["token"], .string("abcd"))
        XCTAssertEqual(p["id"], .string(entry.id))
        XCTAssertEqual(p["key"], .string(entry.key.base64EncodedString()))
        XCTAssertNil(p["card"]); XCTAssertNil(p["hold"])
        XCTAssertEqual(Follower.waiting, [machine.id])
    }
    func testTheMacHearsOfACardThatIsThereAndOfASwipe() async throws {
        let machine = pair("start-b"), mac = Mac(), app = AppState(machines: [machine])
        let c = await connect(app, machine, mac)
        defer { c.disconnect() }
        Follower.startToken = Data([1])
        mac.facts.working = 2; mac.facts.since = 1_900_000_000_000
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertEqual(live.count, 1)
        XCTAssertNotNil(mac.last("activity.standby")?["card"], "Its address may come only after the app was left")
        // Swiped away: the same work is named, so no push brings it back.
        await Follower.end(nil, immediate: true)
        XCTAssertEqual(Follower.last?.since, 1_900_000_000_000)
        Follower.last = Follower.remembered(Follower.last, state: .dismissed, now: .now)
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertTrue(live.isEmpty)
        let p = try XCTUnwrap(mac.last("activity.standby"))
        XCTAssertEqual(p["hold"], .number(1_900_000_000_000))
        XCTAssertNil(p["card"])
    }
    func testOffAndUnpairedForgetTheTokenAndTheKey() async {
        let machine = pair("start-c"), mac = Mac(), app = AppState(machines: [machine])
        let c = await connect(app, machine, mac)
        defer { c.disconnect() }
        Follower.startToken = Data([1])
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        let id = CardKeys.entry(for: machine.id)?.id
        mac.told = []
        UserDefaults.standard.set(false, forKey: CompanionSummaryPublisher.activityKey)
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertEqual(mac.last("activity.forget")?["all"], .bool(true))
        XCTAssertNil(mac.last("activity.standby"))
        XCTAssertTrue(Follower.waiting.isEmpty)
        XCTAssertNil(CardKeys.find(id ?? ""))
        // Not reached: it stays on the list and is told at the next sync.
        Follower.waiting = [machine.id]
        c.disconnect()
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertEqual(Follower.waiting, [machine.id])
        // Removed on the phone: said on the way out.
        guard case let .req(_, "activity.forget", .object(p)?)? = Follower.farewell(to: machine.id) else { return XCTFail("nothing said") }
        XCTAssertEqual(p["all"], .bool(true))
        XCTAssertNil(Follower.farewell(to: machine.id))
    }
    func testAnOlderMacAndAMacWithAWrongClockGetNoToken() async {
        for (level, ahead) in [(1, 0.0), (2, 3600)] {
            let machine = pair("start-d\(level)"), mac = Mac(), app = AppState(machines: [machine])
            mac.ahead = ahead
            let c = await connect(app, machine, mac, level: level)
            Follower.startToken = Data([1])
            await Follower.update(app, snapshot: .empty, useSnapshot: false)
            XCTAssertNil(mac.last("activity.standby"), "level \(level)")
            XCTAssertNotNil(mac.last("activity.facts"))
            c.disconnect()
        }
    }
    func testOnlyOneMacMayStartACard() async {
        let a = pair("start-e"), b = pair("start-f"), macA = Mac(), macB = Mac()
        let app = AppState(machines: [a, b])
        let ca = await connect(app, a, macA), cb = await connect(app, b, macB)
        defer { ca.disconnect(); cb.disconnect() }
        Follower.startToken = Data([1])
        Follower.waiting = [b.id]
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertNotNil(macA.last("activity.standby"))
        XCTAssertNil(macB.last("activity.standby"))
        XCTAssertEqual(macB.last("activity.forget")?["all"], .bool(true), "Two Macs would start two cards")
        XCTAssertEqual(Follower.waiting, [a.id])
    }

    /// What a push leaves on the phone, made here by the app: iOS starts it, the app is woken and takes it over.
    private func pushed(_ entry: CardKeys.Entry, working: Int, since: Double, started: Date = .now) throws -> Card {
        let ms = Date.now.timeIntervalSince1970 * 1000
        var f = WorkFacts(needsYou: 0, working: working, ready: 0, at: ms, until: ms + 600_000)
        f.since = since
        return try Card.request(attributes: .init(ready: entry.id, startedAt: started),
                                content: .init(state: .init(f, key: entry.key), staleDate: nil), pushType: nil)
    }
    func testAPushedCardIsTakenOverAndIsTheOnlyOne() async throws {
        let machine = pair("start-g"), mac = Mac(), app = AppState(machines: [machine])
        mac.facts.working = 3; mac.facts.since = 77
        let c = await connect(app, machine, mac)
        defer { c.disconnect() }
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        let own = try XCTUnwrap(live.first)
        let entry = try XCTUnwrap(CardKeys.entry(for: machine.id))
        let card = try pushed(entry, working: 3, since: 77, started: .now.addingTimeInterval(1))
        await Follower.adopt(card.id, app)
        XCTAssertEqual(live.map(\.id), [card.id], "The newest stays, \(own.id) goes")
        XCTAssertEqual(Follower.last?.id, card.id)
        XCTAssertEqual(Follower.last?.since, 77)
        // The app is opened: the same card goes on, no second one.
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertEqual(live.map(\.id), [card.id])
        XCTAssertEqual(live.first?.content.state.opened(with: entry.key)?.working, 3)
        // Its address goes to the Mac with the key it has already.
        let f = await Follower.follow(Data([5, 6]), card.attributes, c)
        XCTAssertEqual(f?.working, 3)
        XCTAssertEqual(mac.last("activity.register")?["token"], .string("0506"))
        XCTAssertEqual(mac.last("activity.register")?["key"], .string(entry.key.base64EncodedString()))
    }
    func testAPushedCardGoesAgainWhenItMayNotBeThere() async throws {
        let machine = pair("start-h"), app = AppState(machines: [machine])
        let entry = try XCTUnwrap(CardKeys.entry(for: machine.id))
        // Turned off while the Mac could not be reached.
        UserDefaults.standard.set(false, forKey: CompanionSummaryPublisher.activityKey)
        await Follower.adopt(try pushed(entry, working: 1, since: 5).id, app)
        XCTAssertTrue(live.isEmpty)
        // The person swiped the card of this very work away, and the Mac has not heard it.
        UserDefaults.standard.set(true, forKey: CompanionSummaryPublisher.activityKey)
        var swiped = Follower.LastCard(id: "x", run: "\(machine.id)|5", startedAt: .now)
        (swiped.dismissed, swiped.dismissedAt, swiped.since) = (true, .now, 5)
        Follower.last = swiped
        await Follower.adopt(try pushed(entry, working: 1, since: 5).id, app)
        XCTAssertTrue(live.isEmpty)
        XCTAssertEqual(Follower.last, swiped, "And it is still remembered")
        // Other work is welcome.
        await Follower.adopt(try pushed(entry, working: 1, since: 9).id, app)
        XCTAssertEqual(live.count, 1)
        // A Mac that is no longer paired.
        await Follower.end(nil, immediate: true)
        let gone = try XCTUnwrap(CardKeys.entry(for: "not-paired"))
        await Follower.adopt(try pushed(gone, working: 1, since: 5).id, app)
        XCTAssertTrue(live.isEmpty)
    }
    /// Case (a): work that began since the last look, and the app is left.
    func testLeavingTheAppStartsTheCardThatShouldBeThere() async {
        let machine = pair("start-i"), mac = Mac(), app = AppState(machines: [machine])
        let c = await connect(app, machine, mac)
        defer { c.disconnect() }
        await Follower.update(app, snapshot: .empty, useSnapshot: false)
        XCTAssertTrue(live.isEmpty)
        mac.facts.working = 1; mac.facts.since = 5
        await app.leaving()?.value
        XCTAssertEqual(live.count, 1)
    }
}
