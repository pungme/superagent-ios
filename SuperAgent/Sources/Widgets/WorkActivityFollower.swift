import ActivityKit
import Foundation
import UIKit

/// The Live Activity: one card, about one Mac. The app starts it and keeps it right while it is open;
/// the Mac (`workActivity` in its welcome) does so afterwards. An older Mac cannot, and the card then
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
    /// What still shows work. One the Mac ended stays in `activities` while it is on the Lock Screen.
    private static var live: [Card] { Card.activities.filter { $0.activityState != .ended && $0.activityState != .dismissed } }

    /// The Macs that hold a card's key and address, until they heard that the card is gone.
    private static let followedKey = "widgets.followedBy"
    static var followed: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: followedKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: followedKey) }
    }
    static func gone(card machineId: String?) -> Set<String> { followed.filter { $0 != machineId } }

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
        guard followed.remove(machineId) != nil else { return nil }
        return .req(id: UUID().uuidString, method: "activity.forget", params: .object([:]))
    }

    /// What an older Mac's lists say: its agents, and every other chat with a turn running.
    static func count(_ machine: CompanionSummary.Machine, chats: [WireChat], was: WorkFacts?, now: Date) -> WorkFacts {
        let needs = machine.items.filter { $0.state == .needsYou }
        let working = machine.items.filter { $0.state == .working }
        let known = Set(machine.items.map(\.id))
        let others = chats.filter { $0.live && $0.conductor != "session" && !$0.isArchived && !known.contains($0.id) }
        let ms = now.timeIntervalSince1970 * 1000
        var f = WorkFacts(needsYou: needs.count, working: working.count + others.count,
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
        let now = Date()
        guard !Task.isCancelled else { return }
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
        guard live.isEmpty, UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        // A card that is over but still lies on the Lock Screen makes room.
        for old in Card.activities.map(\.id) { await finish(old, with: nil, .immediate) }
        // Ending an old card yields. Another refresh may have started one or the setting changed.
        guard live.isEmpty, !Task.isCancelled, CompanionSummaryPublisher.activityEnabled,
              c.state == .connected, UIApplication.shared.applicationState == .active else { return }
        let run = run(facts, machineId: machineId)
        guard last?.run != run else { return }
        let card = WorkActivityAttributes(machineId: machineId, key: WorkActivityAttributes.newKey(), startedAt: Date())
        let first = content(bounded(facts, macFollows: false), card.key)
        let made = follows ? try? Card.request(attributes: card, content: first, pushType: .token) : nil
        guard let id = (made ?? (try? Card.request(attributes: card, content: first, pushType: nil)))?.id else { return }
        last = LastCard(id: id, run: run, startedAt: card.startedAt)
        tokens?.cancel()
        // The address to push to comes a moment later, often just before the phone is put away.
        tokens = Task {
            guard let made = Card.activities.first(where: { $0.id == id }) else { return }
            for await token in made.pushTokenUpdates {
                if let now = await follow(token, card, c) { await put(content(now, card.key), on: id) }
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

    /// Tells the Mac where this card is and the key it opens. Repeated at every sync; the Mac keeps one.
    private static func register(_ token: Data?, _ card: WorkActivityAttributes, _ c: Connection) async -> Bool {
        guard c.workActivityOn, let token else { return false }
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        let params: [String: JSONValue] = ["token": .string(token.map { String(format: "%02x", $0) }.joined()),
                                           "env": .string(env), "key": .string(card.key.base64EncodedString()),
                                           "startedAt": .number((card.startedAt.timeIntervalSince1970 * 1000).rounded()),
                                           // The Mac sends no title without this.
                                           "titles": .bool(titles)]
        guard (try? await c.rpcData("activity.register", .object(params))) != nil else { return false }
        followed.insert(c.machine.id)
        return true
    }

    static func end(_ app: AppState?, immediate: Bool) async {
        tokens?.cancel()
        for id in Card.activities.map(\.id) { await finish(id, with: nil, immediate ? .immediate : .default) }
        if let app { await tellGone(app, card: nil) }
    }
    /// Titles were turned off: they leave the card now, also when no Mac answers. The Mac hears it at the next sync.
    static func hideTitles() async {
        titles = false
        for card in live {
            guard let f = card.content.state.opened(with: card.attributes.key), f.more?.rows != nil else { continue }
            await put(content(f.untitled, card.attributes.key), on: card.id)
        }
    }
    static func forgetRun() { last = nil }
}
