import Foundation

/// One thing the person has to decide in a Conductor's project: an agent's permission, key, sign-in or question.
/// The Mac's rules (shared/decisions.ts), for the sheet that goes through them one after another (RequestSheet).
struct Decision: Identifiable, Hashable {
    enum Kind: Int { case still = 0, question = 1, go = 2 }
    let session: WireConductorSession
    let id: String
    let kind: Kind
    /// The Conductor's own, not an agent's.
    var main = false
    /// Where it belongs, in a list over several projects (a tap on the Live Activity).
    var project: WireWorkspace?
    /// An ordinary chat's permission: only its request is known, the rest comes with the chat.
    var plain = false
    /// It waits, and what it is cannot be shown here: a row that opens its chat.
    var chatOnly = false

    init(chat: String, title: String, project: WireWorkspace?) {
        session = WireConductorSession(chatId: chat, title: title, ticket: nil, key: nil, summary: "", status: "needs-you", updatedAt: 0, icon: "chat")
        (id, kind, chatOnly, self.project) = ("c:" + chat, .still, true, project)
    }
    init(chat: String, title: String, request: String, project: WireWorkspace?) {
        session = WireConductorSession(chatId: chat, title: title, ticket: nil, key: nil, summary: "", status: "needs-you",
                                       updatedAt: 0, approval: .init(requestId: request, preview: "", line: title), icon: "chat")
        (id, kind, plain, self.project) = ("a:" + request, .still, true, project)
    }

    /// nil when nothing of this agent can be answered.
    init?(_ s: WireConductorSession) {
        guard s.status == "needs-you" else { return nil }
        session = s
        if let a = s.approval { (id, kind) = ("a:" + a.requestId, .still) }
        else if let c = s.ask?.choices {
            id = "q:\(s.chatId)@\(Int64(s.askAt ?? 0))#\(c.question)|" + c.options.map(\.label).joined(separator: "|")
            kind = Self.letsOut(c) ? .go : .question
        } else { return nil }
    }

    /// One of the Mac's own list, with what the phone knows of its agent.
    init?(_ x: WireDecisions.Item, in sessions: [WireConductorSession]) {
        var s = sessions.first { $0.chatId == x.chatId }
            ?? WireConductorSession(chatId: x.chatId, title: x.title, ticket: x.ticket, key: x.key, summary: "", status: "needs-you",
                                    updatedAt: x.updatedAt, icon: x.main == true ? "chat" : x.icon)
        (s.status, s.approval, s.ask, s.askImages, s.askAt, s.updatedAt) = ("needs-you", x.approval, x.ask, x.askImages, x.askAt, x.updatedAt)
        session = s
        id = x.id
        main = x.main == true
        if x.approval != nil { kind = .still }
        else if let c = x.ask?.choices { kind = Self.letsOut(c) ? .go : .question }
        else { return nil }
    }

    /// A question that lets something out or takes something away: last in line.
    static func letsOut(_ c: AskChoices) -> Bool {
        let words = (c.question + " " + (c.options.first?.label ?? "")).lowercased()
        return words.range(of: #"\b(delete|remove|erase|wipe|force[- ]?push|drop (the |this |that )?(\w+ )?(table|database|db|column|branch|stash|data)|release|deploy|publish|ship|testflight|app store|go live|push (it |this )?live|roll ?(out|back)|production|merge|land|push to main)\b"#,
                           options: .regularExpression) != nil
    }

    /// Agents that stand still first, then questions, then what lets something out; the oldest first in each.
    static func inOrder(_ list: [Decision]) -> [Decision] {
        list.sorted {
            let a = (Double($0.kind.rawValue), $0.session.askAt ?? $0.session.updatedAt), b = (Double($1.kind.rawValue), $1.session.askAt ?? $1.session.updatedAt)
            return a != b ? a < b : $0.id < $1.id
        }
    }
    static func open(_ sessions: [WireConductorSession]) -> [Decision] { inOrder(sessions.compactMap { Decision($0) }) }
    /// From the Mac's own list, and from the cards of agents it leaves out (a sign-in of their account). An older Mac
    /// sends none: then it is one request for each agent, as its card has it.
    static func open(_ state: WireConductorState) -> [Decision] {
        guard let list = state.decisions, list.readable else { return open(state.sessions) }
        let listed = Set(list.open.map(\.chatId))
        return inOrder(list.open.compactMap { Decision($0, in: state.sessions) } + open(state.sessions.filter { !listed.contains($0.chatId) }))
    }
}

/// Where the person is in them. Going on, going back, Later and closing answer nothing.
struct DecisionWalk: Equatable {
    struct Settled: Equatable {
        var text: String
        /// Answered on this phone; else it went away while it was here.
        var here: Bool
        var at = Date.distantPast
    }
    /// Every decision of this round, the settled ones too: "2 of 3" counts these.
    private(set) var round: [String] = []
    private(set) var items: [String: Decision] = [:]
    private(set) var done: [String: Settled] = [:]
    private(set) var later: [String] = []
    private(set) var cur: String?
    var ended: Bool { cur == nil && !round.isEmpty }

    init(_ open: [Decision] = [], at id: String? = nil) {
        round = open.map(\.id)
        items = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        cur = id.flatMap { items[$0] == nil ? nil : $0 } ?? round.first
    }

    var current: Decision? { cur.flatMap { items[$0] } }
    var open: [String] { round.filter { done[$0] == nil } }
    private var waiting: [String] { open.filter { !later.contains($0) } }
    var position: Int { (cur.flatMap(round.firstIndex(of:)) ?? 0) + 1 }
    /// There is another one to go on to.
    var more: Bool { waiting.contains { $0 != cur } }
    var answered: Int { done.values.filter(\.here).count }

    /// The one beside it, 1 for the next and -1 for the one before, answered ones too: what a swipe shows. nil at the ends.
    func beside(_ step: Int) -> String? {
        guard let i = cur.flatMap(round.firstIndex(of:)), round.indices.contains(i + step) else { return nil }
        return round[i + step]
    }

    /// What stands over the sheet. "Waiting for you" only over something that waits. `card`: what the card on it says of
    /// its own request (it ran out of time, it is not on this device).
    func title(card: String) -> String {
        if ended { return open.isEmpty ? "Nothing waiting" : RequestStanding.waiting.title }
        guard let over = cur.flatMap({ done[$0] }) else { return card }
        return (over.here ? RequestStanding.allowed : .gone).title
    }

    /// The Mac's list changed. The one on screen is never replaced: something new that an agent stands still for goes
    /// next, anything else last, and one that went away while on screen stays, settled, until the person goes on.
    mutating func sync(_ now: [Decision]) {
        let live = Dictionary(now.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in round {
            if done[id] == nil, live[id] == nil { done[id] = Settled(text: "No longer open", here: false) }
            else if done[id]?.here == false, live[id] != nil { done[id] = nil }
        }
        round.removeAll { done[$0]?.here == false && $0 != cur }
        let added = Decision.inOrder(now.filter { items[$0.id] == nil || !round.contains($0.id) })
        for d in now { items[d.id] = d }
        var next = cur.flatMap(round.firstIndex(of:)).map { $0 + 1 } ?? 0
        while next < round.count, done[round[next]] == nil, items[round[next]]?.kind == .still { next += 1 }
        for d in added {
            if d.kind == .still { round.insert(d.id, at: next); next += 1 } else { round.append(d.id) }
        }
        items = items.filter { round.contains($0.key) }
        done = done.filter { round.contains($0.key) }
        later.removeAll { !round.contains($0) || done[$0] != nil }
        // "That's all" is over when something new waits.
        if cur == nil, let first = added.first { cur = first.id }
    }

    mutating func show(_ id: String) {
        guard items[id] != nil else { return }
        cur = id
        later.removeAll { $0 == id }
    }
    /// Only looked at, by a swipe: it says nothing about any request, and one put off stays put off. Gone past without an
    /// answer it still waits, and its turn comes round again (`goOn`); one put off waits at the end.
    mutating func look(at id: String) { if items[id] != nil { cur = id } }
    /// On to the next that waits, round to the ones before it, or to the end.
    mutating func goOn() {
        let i = cur.flatMap(round.firstIndex(of:)) ?? -1
        cur = (Array(round.dropFirst(i + 1)) + round.prefix(i + 1)).first { $0 != cur && waiting.contains($0) }
    }
    /// Not now: the agent keeps waiting, nothing is sent.
    mutating func putOff() {
        guard let id = cur, done[id] == nil else { return }
        if !later.contains(id) { later.append(id) }
        goOn()
    }
    mutating func back() { if position > 1 { show(round[position - 2]) } }
    mutating func settle(_ id: String, _ text: String, at: Date = .now) {
        guard round.contains(id), done[id]?.here != true else { return }
        done[id] = Settled(text: text, here: true, at: at)
        later.removeAll { $0 == id }
    }
}
