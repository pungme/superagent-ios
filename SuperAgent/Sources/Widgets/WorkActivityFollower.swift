import ActivityKit
import Foundation
import UIKit

/// The Live Activity: one card, about one Mac. The app starts it and keeps it right while it is open;
/// the Mac (`workActivity` in its welcome) does so afterwards. An older Mac cannot, and the card then
/// says "Last seen" two minutes after the app was left.
@MainActor
enum WorkActivityFollower {
    typealias Card = Activity<WorkActivityAttributes>
    private static let runKey = "widgets.lastAutomaticRun"
    /// Without the Mac's own updates the app's word is good this long.
    static let alone: Double = 120_000
    static let word: Double = 600_000
    private static var tokens: Task<Void, Never>?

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

    /// The Mac's own word stands only as long as somebody will renew it.
    static func bounded(_ facts: WorkFacts, macFollows: Bool) -> WorkFacts {
        var f = facts
        if !macFollows { f.until = min(f.until, f.at + alone) }
        return f
    }

    /// Dismissed stays dismissed while the same work runs, also across relaunches.
    static func run(_ facts: WorkFacts, machineId: String) -> String {
        "\(machineId)|\(facts.since.map { String(Int($0)) } ?? facts.chat ?? "")"
    }

    static func update(_ app: AppState, snapshot: CompanionSummary) async {
        guard CompanionSummaryPublisher.activityEnabled else { return await end(app, immediate: true) }
        let now = Date()
        // Partial or failed reads never announce anything.
        let fresh = snapshot.machines.filter { $0.isFresh(at: now) }
        let card = Card.activities.first
        for extra in Card.activities.dropFirst().map(\.id) { await finish(extra, with: nil, .immediate) }
        if let card, !snapshot.machines.contains(where: { $0.id == card.attributes.machineId }) {
            await finish(card.id, with: nil, .immediate)
            return
        }
        // The card stays with its Mac; a new one is about the first Mac with something to say.
        for machine in card.map({ c in fresh.filter { $0.id == c.attributes.machineId } }) ?? fresh {
            guard let paired = app.machines.first(where: { $0.id == machine.id }) else { continue }
            let c = app.connection(for: paired)
            let was = card.flatMap { $0.content.state.opened(with: $0.attributes.key) }
            let own = c.workActivityOn ? try? await c.rpc("activity.facts", as: WorkFacts.self) : nil
            let facts = own ?? count(machine, chats: c.chats, was: was, now: now)
            if let card {
                await show(facts, on: card.id, token: card.pushToken, key: card.attributes.key, connection: c)
                return
            }
            if !facts.idle { return await start(facts, machineId: machine.id, connection: c) }
        }
    }

    private static func show(_ facts: WorkFacts, on id: String, token: Data?, key: Data, connection c: Connection) async {
        let follows = await register(token, key: key, c)
        let content = content(bounded(facts, macFollows: follows))
        // A Mac that follows ends the card itself, a while later. Alone, now is the only time.
        if facts.idle && !follows {
            var last = facts
            last.until = facts.at + word
            await finish(id, with: self.content(last), .after(Date().addingTimeInterval(1800)))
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

    private static func content(_ f: WorkFacts) -> ActivityContent<WorkActivityAttributes.ContentState> {
        ActivityContent(state: .init(facts: f), staleDate: Date(timeIntervalSince1970: f.until / 1000))
    }

    private static func start(_ facts: WorkFacts, machineId: String, connection c: Connection) async {
        guard UIApplication.shared.applicationState == .active, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let run = run(facts, machineId: machineId)
        guard UserDefaults.standard.string(forKey: runKey) != run else { return }
        let card = WorkActivityAttributes(machineId: machineId, key: WorkActivityAttributes.newKey(), startedAt: Date())
        let first = content(bounded(facts, macFollows: false))
        let made = c.workActivityOn ? try? Card.request(attributes: card, content: first, pushType: .token) : nil
        guard let id = (made ?? (try? Card.request(attributes: card, content: first, pushType: nil)))?.id else { return }
        UserDefaults.standard.set(run, forKey: runKey)
        tokens?.cancel()
        // The address to push to comes a moment later, often just before the phone is put away.
        tokens = Task {
            guard let made = Card.activities.first(where: { $0.id == id }) else { return }
            for await token in made.pushTokenUpdates {
                if await register(token, key: card.key, c) { await put(content(bounded(facts, macFollows: true)), on: id) }
            }
        }
    }

    /// Tells the Mac where this card is and the key it opens. Repeated at every sync; the Mac keeps one.
    private static func register(_ token: Data?, key: Data, _ c: Connection) async -> Bool {
        guard c.workActivityOn, let token else { return false }
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        let params: [String: JSONValue] = ["token": .string(token.map { String(format: "%02x", $0) }.joined()),
                                           "env": .string(env), "key": .string(key.base64EncodedString())]
        return (try? await c.rpcData("activity.register", .object(params))) != nil
    }

    static func end(_ app: AppState?, immediate: Bool) async {
        tokens?.cancel()
        for card in Card.activities {
            let machineId = card.attributes.machineId
            await finish(card.id, with: nil, immediate ? .immediate : .default)
            guard let paired = app?.machines.first(where: { $0.id == machineId }),
                  let c = app?.connection(for: paired), c.workActivityOn else { continue }
            _ = try? await c.rpcData("activity.forget", .object([:]))
        }
    }
    static func forgetRun() { UserDefaults.standard.removeObject(forKey: runKey) }
}
