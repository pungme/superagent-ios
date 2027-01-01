import ActivityKit
import Foundation
import UIKit

/// The Live Activity: one card, about one Mac. The app starts it and keeps it right while it is open;
/// the Mac (`workActivity` in its welcome) does so afterwards, and from level 2 it starts one while the app is closed. An older Mac cannot, and the card then
/// says "Last seen" two minutes after the app was left.
@MainActor
enum WorkActivityFollower {
    typealias Card = Activity<WorkActivityAttributes>
    private static let lastKey = "widgets.lastCard"
    /// iOS ends a card after eight hours, a Mac that follows a few minutes before (work-activity.ts `endMs`).
    static let lifetime: TimeInterval = 8 * 3600 - 600
    static let dismissalPause: TimeInterval = 2 * 3600
    /// Without the Mac's own updates the app's word is good this long.
    static let alone: Double = 120_000
    static let word: Double = 600_000
    private static var tokens: Task<Void, Never>?
    /// The person's choice for the card, as the publisher last read it (it also asks iOS about previews).
    /// One value for the app and the card.
    static var titles: Bool {
        get { CardTitles.shown }
        set { CardTitles.shown = newValue }
    }
    static let titlesKey = "widgets.activityTitles"
    /// On unless the person turned it off.
    static let projectsKey = "widgets.activityProjects"
    static var projectsChosen: Bool { UserDefaults.standard.object(forKey: projectsKey) as? Bool ?? true }
    /// What still shows work. One the Mac ended stays in `activities` while it is on the Lock Screen.
    /// The newest first. Never one whose key this phone did not make (`foreign`).
    private static var live: [Card] {
        Card.activities.filter { $0.activityState != .ended && $0.activityState != .dismissed && !foreign($0) }
            .sorted { $0.attributes.startedAt > $1.attributes.startedAt }
    }

    /// Not a card of this phone: started by somebody else with the start token, or by a version up to 1.0.20, whose
    /// cards hold their key themselves and cannot be told from a forged one. Only asked while `CardKeys.readable`.
    private static func foreign(_ card: Card) -> Bool { card.attributes.key.isEmpty }
    /// They go, and the work they were about is free for a card of ours at once: this is not a swipe.
    private static func endForeign() async {
        for card in Card.activities.filter(foreign).map(\.id) {
            if last?.id == card { last = nil }
            await finish(card, with: nil, .immediate)
        }
    }

    /// The Macs that hold a card's key and address, until they heard that the card is gone.
    private static let followedKey = "widgets.followedBy"
    static var followed: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: followedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: followedKey) }
    }
    static func gone(card machineId: String?) -> Set<String> { followed.filter { $0 != machineId } }

    // MARK: A card the Mac starts while the app is closed (ActivityKit's push-to-start)

    /// The Macs that hold the start token and a card's key, until they heard that they may not use them any more.
    private static let waitingKey = "widgets.startsFrom"
    static var waiting: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: waitingKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: waitingKey) }
    }
    /// Where a start push goes. iOS gives it out some time after the launch and may change it.
    static var startToken: Data?
    /// Macs whose times mean nothing here (`ask`).
    private static var offClock: Set<String> = []
    private static weak var app: AppState?
    static var adopted: Set<String> = []

    /// Once, when the process starts, also when iOS starts it in the background because a push began a card.
    static func watch(_ app: AppState) {
        self.app = app
        Task {
            for await token in Card.pushToStartTokenUpdates {
                startToken = token
                guard let app = self.app, let machine = starter(CompanionSummaryPublisher.published(app.machines)) else { continue }
                await within(app.connection(for: machine)) { _ in await standby(app) }
            }
        }
        Task {
            // Every card, also one that names no key: that one goes.
            for id in Card.activities.map(\.id) { await adopt(id, self.app) }
            for await card in Card.activityUpdates { await adopt(card.id, self.app) }
        }
    }

    /// The one Mac that may start a card: two would start two. The card's own, else the last one's, else the first.
    private static func starter(_ machines: [PairedMachine]) -> PairedMachine? {
        let id = live.first?.attributes.machineId ?? last?.run.components(separatedBy: "|").first
        return machines.first { $0.id == id } ?? machines.first
    }

    /// The Mac learns where to start a card, with which key, and whether it should not: a card is there already, or
    /// the person swiped the one of this work away. Said at every sync; the Mac keeps one.
    private static func standby(_ app: AppState) async {
        guard CompanionSummaryPublisher.activityEnabled else { return }
        let machine = starter(CompanionSummaryPublisher.published(app.machines))
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let machine, !offClock.contains(machine.id) else {
            return await tellNoStart(app, except: nil)
        }
        await tellNoStart(app, except: machine.id)
        let c = app.connection(for: machine)
        guard !Task.isCancelled, c.state == .connected, c.startsCards, let token = startToken ?? Card.pushToStartToken,
              let entry = CardKeys.entry(for: machine.id) else { return }
        var params: [String: JSONValue] = ["token": .string(hex(token)), "env": .string(env), "id": .string(entry.id),
                                           "key": .string(entry.key.base64EncodedString())]
        if let card = live.first { params["card"] = .number(ms(card.attributes.startedAt)) }
        if let last, last.dismissed, let since = last.since { params["hold"] = .number(since) }
        // Before the answer: one that did not arrive is told to forget all the same.
        waiting.insert(machine.id)
        _ = try? await c.rpcData("activity.standby", .object(params))
    }
    private static func tellNoStart(_ app: AppState, except keep: String?) async {
        for id in waiting where id != keep {
            if let paired = app.machines.first(where: { $0.id == id }) {
                // Not connected: at the next sync.
                guard (try? await app.connection(for: paired).rpcData("activity.forget", .object(["all": .bool(true)]))) != nil else { continue }
            }
            waiting.remove(id)
        }
    }

    /// A push put this card on the phone and iOS woke the app for it: it becomes the card, its address goes to the
    /// Mac. Or it goes again: not ours, turned off, no longer paired, or the work of a card that was swiped away.
    static func adopt(_ id: String, _ app: AppState?) async {
        guard CardKeys.readable, !adopted.contains(id), let card = Card.activities.first(where: { $0.id == id }) else { return }
        adopted.insert(id)
        guard !foreign(card) else { return await endForeign() }
        // Ours and over: "Finished" stays on the Lock Screen for its half hour, also when the app is started anew.
        guard card.activityState != .ended, card.activityState != .dismissed else { return }
        let attributes = card.attributes
        let machine = CompanionSummaryPublisher.published(app?.machines ?? []).first { $0.id == attributes.machineId }
        let facts = card.content.state.opened(with: attributes.key)
        last = remembered(last, state: Card.activities.first { $0.id == last?.id }?.activityState, now: Date())
        let swiped = last.map { $0.dismissed && $0.since != nil && $0.since == facts?.since } ?? false
        guard CompanionSummaryPublisher.activityEnabled, let app, let machine, !swiped, live.first?.id == id else {
            return await finish(id, with: nil, .immediate)
        }
        if let facts, last?.id != id { last = LastCard(id: id, run: run(facts, machineId: machine.id), startedAt: attributes.startedAt, since: facts.since) }
        for old in Card.activities.map(\.id) where old != id { await finish(old, with: nil, .immediate) }
        carry(id, attributes, app.connection(for: machine))
    }

    /// Runs with the link up, also when iOS woke the app for a few seconds only. One limit for the link and every
    /// request together, and iOS may end it sooner: a Mac that is slow or silent must not cost the app its life.
    static func within(_ c: Connection, limit: Duration = .seconds(20), time: BackgroundTime = .app,
                       _ work: @escaping @MainActor (Connection) async -> Void) async {
        let visit = Visit(time)
        await withTaskCancellationHandler {
            await withCheckedContinuation { visit.run(limit, $0) {
                if !c.canAsk {
                    if UIApplication.shared.applicationState == .background { c.connect() }
                    guard await c.waitUntilConnected(timeout: 20) else { return }
                }
                if !Task.isCancelled { await work(c) }
            } }
        } onCancel: {
            // Another card took its place, or the switch went off.
            Task { @MainActor in visit.over() }
        }
    }
    /// iOS's background time, and a made-up one for the tests.
    struct BackgroundTime {
        var begin: @MainActor (@escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
        var end: @MainActor (UIBackgroundTaskIdentifier) -> Void
        @MainActor static let app = BackgroundTime(
            begin: { UIApplication.shared.beginBackgroundTask(withName: "card", expirationHandler: $0) },
            end: { UIApplication.shared.endBackgroundTask($0) })
    }
    /// Over once: done, out of time, no longer wanted, or iOS says so, which may be before it began. A request still
    /// open then is not waited for.
    @MainActor private final class Visit {
        private let time: BackgroundTime
        private var task = UIBackgroundTaskIdentifier.invalid
        private var job: Task<Void, Never>?
        private var clock: Task<Void, Never>?
        private var done: CheckedContinuation<Void, Never>?
        private var isOver = false
        init(_ time: BackgroundTime) {
            self.time = time
            task = time.begin { self.over() }
            if isOver { giveBack() }
        }
        func run(_ limit: Duration, _ done: CheckedContinuation<Void, Never>, _ work: @escaping @MainActor () async -> Void) {
            guard !isOver else { return done.resume() }
            self.done = done
            job = Task { await work(); over() }
            clock = Task { try? await Task.sleep(for: limit); over() }
        }
        func over() {
            guard !isOver else { return }
            isOver = true
            job?.cancel()
            clock?.cancel()
            giveBack()
            done?.resume()
            done = nil
        }
        private func giveBack() {
            guard task != .invalid else { return }
            time.end(task)
            task = .invalid
        }
    }
    private static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }
    private static func ms(_ date: Date) -> Double { (date.timeIntervalSince1970 * 1000).rounded() }
    private static var env: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    /// The card was swiped away, turned off or is another Mac's now: its Mac stops sending and drops the key.
    private static func tellGone(_ app: AppState, card machineId: String?) async {
        for id in gone(card: machineId) {
            if let paired = app.machines.first(where: { $0.id == id }) {
                // Not connected: at the next sync.
                guard (try? await app.connection(for: paired).rpcData("activity.forget", .object([:]))) != nil else { continue }
            }
            followed.remove(id)
        }
    }
    /// This Mac is being removed from the phone: the last thing to say to it, if it follows a card.
    static func farewell(to machineId: String) -> ClientFrame? {
        let follows = followed.remove(machineId) != nil, starts = waiting.remove(machineId) != nil
        guard follows || starts else { return nil }
        return .req(id: UUID().uuidString, method: "activity.forget", params: .object(starts ? ["all": .bool(true)] : [:]))
    }

    /// What an older Mac's lists say: its agents, and every other chat with a turn running.
    static func count(_ machine: CompanionSummary.Machine, chats: [WireChat], was: WorkFacts?, now: Date) -> WorkFacts {
        let needs = machine.items.filter { $0.state == .needsYou }
        let working = machine.items.filter { $0.state == .working }
        let known = Set(machine.items.map(\.id))
        let others = chats.filter { $0.live && $0.conductor != "session" && !$0.isArchived && !known.contains($0.id) }
        // The Conductor is not one of its agents; alone at work it is the one (the Mac's countWork).
        let plain = others.filter { $0.conductor != "main" }.count
        let count = working.count + plain
        let ms = now.timeIntervalSince1970 * 1000
        var f = WorkFacts(needsYou: needs.count, working: count == 0 ? others.count : count,
                          ready: machine.items.filter { $0.state == .ready }.count, at: ms, until: ms + alone)
        if f.working == 1, let one = working.first { f.done = one.completedSteps; f.total = one.totalSteps }
        f.chat = needs.first?.id ?? working.first?.id ?? others.first?.id
        f.request = needs.first?.requestId
        if f.idle { f.finishedAt = was?.finishedAt ?? ms }
        return f
    }

    /// The Mac's own count. `offClock`: its clock is more than a minute from this phone's, so the times it would
    /// push mean nothing here ("still working" for an hour after a crash). It is then a Mac that cannot follow.
    static func ask(_ c: Connection) async -> (facts: WorkFacts?, offClock: Bool) {
        let asked = Date()
        guard c.workActivityOn, let f = try? await c.rpc("activity.facts", .object(["titles": .bool(titles)]), as: WorkFacts.self) else { return (nil, false) }
        return inStep(f.at, asked: asked, answered: Date()) ? (titles ? f : f.untitled, false) : (nil, true)
    }
    static func inStep(_ at: Double, asked: Date, answered: Date) -> Bool {
        let at = at / 1000
        return at >= asked.timeIntervalSince1970 - 60 && at <= answered.timeIntervalSince1970 + 60
    }

    /// The Mac's own word stands only as long as somebody will renew it.
    static func bounded(_ facts: WorkFacts, macFollows: Bool) -> WorkFacts {
        var f = facts
        if !macFollows {
            f.until = min(f.until, f.at + alone)
            f.mac = nil // it goes quiet because nobody renews it, not because the Mac is offline
        }
        return f
    }

    /// The card this app started last.
    struct LastCard: Codable, Equatable {
        var id: String
        var run: String
        var startedAt: Date
        /// Only an observed ActivityKit dismissal pauses the same work, for two hours.
        var dismissed = false
        var dismissedAt: Date?
        /// The Mac's name for that work (`WorkFacts.since`).
        var since: Double?
    }
    static var last: LastCard? {
        get { UserDefaults.standard.data(forKey: lastKey).flatMap { try? JSONDecoder().decode(LastCard.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: lastKey) }
    }
    /// Absence is not evidence of a swipe: updates, restarts and iOS can remove a card too.
    /// A legacy dismissed flag without an observation time is untrusted and cleared once on reading.
    static func remembered(_ last: LastCard?, state: ActivityState?, now: Date) -> LastCard? {
        guard var last else { return nil }
        if last.dismissed {
            guard let at = last.dismissedAt,
                  now >= at, now.timeIntervalSince(at) < dismissalPause else { return nil }
            return last
        }
        guard let state, state != .ended else { return nil }
        guard state == .dismissed else { return last }
        guard now.timeIntervalSince(last.startedAt) < lifetime else { return nil }
        last.dismissed = true
        last.dismissedAt = now
        return last
    }

    /// During the pause, different work may still start a card. While an agent only waits, its
    /// request is part of the name: the next one is something new.
    static func run(_ facts: WorkFacts, machineId: String) -> String {
        "\(machineId)|\(facts.since.map { String(Int($0)) } ?? [facts.chat, facts.working == 0 ? facts.request : nil].compactMap(\.self).joined(separator: "|"))"
    }

    static func update(_ app: AppState, snapshot: CompanionSummary, useSnapshot: Bool = true) async {
        guard CompanionSummaryPublisher.activityEnabled else { return await end(app, immediate: true) }
        await sync(app, snapshot: snapshot, useSnapshot: useSnapshot)
        // After the card: the Mac hears whether there is one.
        if !Task.isCancelled { await standby(app) }
    }
    private static func sync(_ app: AppState, snapshot: CompanionSummary, useSnapshot: Bool) async {
        let now = Date()
        // Without its keys the phone cannot tell its own cards from others.
        guard !Task.isCancelled, CardKeys.readable else { return }
        await endForeign()
        // Widget reads and activity.facts are independent. Only the fallback needs a complete widget read.
        let machines = CompanionSummaryPublisher.published(app.machines)
        last = remembered(last, state: Card.activities.first { $0.id == last?.id }?.activityState, now: now)
        let cards = live
        let card = cards.first
        for extra in cards.dropFirst().map(\.id) { await finish(extra, with: nil, .immediate) }
        await tellGone(app, card: card?.attributes.machineId)
        if let card, !machines.contains(where: { $0.id == card.attributes.machineId }) {
            await finish(card.id, with: nil, .immediate)
            return
        }
        // The card stays with its Mac; a new one is about the first Mac with something to say.
        for machine in card.map({ c in machines.filter { $0.id == c.attributes.machineId } }) ?? machines {
            let c = app.connection(for: machine)
            guard c.state == .connected else { continue }
            let was = card.flatMap { $0.content.state.opened(with: $0.attributes.key) }
            let own = await ask(c)
            if own.offClock { offClock.insert(machine.id) } else if own.facts != nil { offClock.remove(machine.id) }
            guard !Task.isCancelled, CompanionSummaryPublisher.activityEnabled,
                  app.machines.contains(where: { $0.id == machine.id }), c.state == .connected else { return }
            let fallback = useSnapshot ? snapshot.machines.first { $0.id == machine.id && $0.isFresh(at: Date()) } : nil
            guard let facts = own.facts ?? fallback.map({ count($0, chats: c.chats, was: was, now: Date()) }) else { continue }
            if let card {
                if own.offClock { await forget(c) }
                await show(facts, on: card.id, token: own.offClock ? nil : card.pushToken, card.attributes, connection: c)
                return
            }
            if !facts.idle { return await start(facts, machineId: machine.id, connection: c, follows: c.workActivityOn && !own.offClock) }
        }
    }

    private static func show(_ facts: WorkFacts, on id: String, token: Data?, _ card: WorkActivityAttributes,
                             connection c: Connection) async {
        let follows = await register(token, card, c)
        let content = content(bounded(facts, macFollows: follows), card.key)
        // A Mac that follows ends the card itself, a while later. Alone, now is the only time.
        if facts.idle && !follows {
            var last = facts
            last.until = facts.at + word
            last.mac = nil // nobody corrects it any more: nothing "online"
            self.last = nil
            await finish(id, with: self.content(last, card.key), .after(Date().addingTimeInterval(1800)))
        } else { await put(content, on: id) }
    }

    // An activity cannot cross actors: it is looked up again where it is used.
    private nonisolated static func put(_ content: ActivityContent<WorkActivityAttributes.ContentState>, on id: String) async {
        for card in Card.activities where card.id == id { await card.update(content) }
    }
    private nonisolated static func finish(_ id: String, with last: ActivityContent<WorkActivityAttributes.ContentState>?,
                                           _ policy: ActivityUIDismissalPolicy) async {
        for card in Card.activities where card.id == id { await card.end(last, dismissalPolicy: policy) }
    }

    private static func content(_ f: WorkFacts, _ key: Data) -> ActivityContent<WorkActivityAttributes.ContentState> {
        ActivityContent(state: .init(f, key: key), staleDate: Date(timeIntervalSince1970: f.until / 1000))
    }

    private static func start(_ facts: WorkFacts, machineId: String, connection c: Connection, follows: Bool) async {
        // Also while the app is being left (`AppState.leaving`): iOS refuses only from the background.
        guard live.isEmpty, UIApplication.shared.applicationState != .background,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        // A card that is over but still lies on the Lock Screen makes room.
        for old in Card.activities.map(\.id) { await finish(old, with: nil, .immediate) }
        // Ending an old card yields. Another refresh may have started one or the setting changed.
        guard live.isEmpty, !Task.isCancelled, CompanionSummaryPublisher.activityEnabled,
              c.state == .connected, UIApplication.shared.applicationState != .background else { return }
        let run = run(facts, machineId: machineId)
        guard last?.run != run, let entry = CardKeys.entry(for: machineId) else { return }
        let card = WorkActivityAttributes(ready: entry.id, startedAt: Date())
        let first = content(bounded(facts, macFollows: false), card.key)
        let made = follows ? try? Card.request(attributes: card, content: first, pushType: .token) : nil
        guard let id = (made ?? (try? Card.request(attributes: card, content: first, pushType: nil)))?.id else { return }
        adopted.insert(id)
        last = LastCard(id: id, run: run, startedAt: card.startedAt, since: facts.since)
        carry(id, card, c)
    }

    /// The address to push to comes a moment later, often when the phone is put away already, and may change:
    /// iOS wakes the app for it, and the link is opened again.
    private static func carry(_ id: String, _ card: WorkActivityAttributes, _ c: Connection) {
        tokens?.cancel()
        tokens = Task {
            guard let made = Card.activities.first(where: { $0.id == id }) else { return }
            for await token in made.pushTokenUpdates {
                await within(c) { c in
                    if let now = await follow(token, card, c) { await put(content(now, card.key), on: id) }
                }
            }
        }
    }

    /// A card's address is there: its Mac follows from now on. What it counts now, not what the card began with:
    /// it may have pushed something newer already. The clock comes first: a Mac pushes as soon as it is registered.
    static func follow(_ token: Data, _ card: WorkActivityAttributes, _ c: Connection) async -> WorkFacts? {
        guard await !ask(c).offClock, await register(token, card, c) else { return nil }
        return await ask(c).facts
    }
    private static func forget(_ c: Connection) async {
        guard followed.contains(c.machine.id), (try? await c.rpcData("activity.forget", .object([:]))) != nil else { return }
        followed.remove(c.machine.id)
    }

    /// The card names a key this phone keeps for this very Mac. `card.key` is then that one: a card brings none along.
    private static func keeps(_ card: WorkActivityAttributes, for c: Connection) -> Bool {
        card.ready.flatMap(CardKeys.find)?.machineId == c.machine.id
    }

    /// Tells the Mac where this card is and the key it opens. Repeated at every sync; the Mac keeps one.
    private static func register(_ token: Data?, _ card: WorkActivityAttributes, _ c: Connection) async -> Bool {
        guard c.workActivityOn, let token, !Task.isCancelled, keeps(card, for: c) else { return false }
        let params: [String: JSONValue] = ["token": .string(hex(token)),
                                           "env": .string(env), "key": .string(card.key.base64EncodedString()),
                                           "startedAt": .number((card.startedAt.timeIntervalSince1970 * 1000).rounded()),
                                           // The Mac sends no title without this.
                                           "titles": .bool(titles)]
        guard (try? await c.rpcData("activity.register", .object(params))) != nil else { return false }
        followed.insert(c.machine.id)
        return true
    }

    /// `off`: no Mac may start one either (the switch is off, or nothing is paired).
    static func end(_ app: AppState?, immediate: Bool, off: Bool = true) async {
        tokens?.cancel()
        for id in Card.activities.map(\.id) { await finish(id, with: nil, immediate ? .immediate : .default) }
        guard let app else { return }
        // First the keys: without them a start that is still sent shows nothing.
        if off { CardKeys.forgetAll() }
        await tellGone(app, card: nil)
        if off { await tellNoStart(app, except: nil) }
    }
    /// Titles were turned off: they leave the card now, also when no Mac answers. The Mac hears it at the next sync.
    static func hideTitles() async {
        titles = false
        for card in live {
            guard let f = card.content.state.opened(with: card.attributes.key), f.more?.rows != nil else { continue }
            await put(content(f.untitled, card.attributes.key), on: card.id)
        }
    }
    /// The card reads the switch when it is drawn: shown or hidden, it is drawn again now.
    static func showProjects(_ on: Bool) async {
        guard CardProjects.shown != on else { return }
        CardProjects.shown = on
        for card in live {
            guard let f = card.content.state.opened(with: card.attributes.key), f.by != nil else { continue }
            await put(content(f, card.attributes.key), on: card.id)
        }
    }
    static func forgetRun() { last = nil }
}
