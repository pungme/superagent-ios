import Foundation

/// The transcript, regrouped the way the desktop shows it: each user message
/// starts a turn; inside a turn, runs of tool activity collapse into one
/// "steps" row between the assistant's messages.
struct Turn: Identifiable, Equatable {
    var id: String
    var items: [TurnItem]
    var cost: Double?
    var tokens: Int?
    var startedAt: Double?
    var endedAt: Double?
    /// Roughly how much this turn has to lay out: the characters it says, and a
    /// little for each step. `utf8.count` is constant time on a native string.
    var weight: Int { items.reduce(0) { $0 + $1.weight } }

    var duration: TimeInterval? {
        guard let s = startedAt, let e = endedAt, e >= s else { return nil }
        return (e - s) / 1000
    }
}

enum TurnItem: Identifiable, Equatable {
    case event(WireEvent)
    case steps(StepGroup)

    /// A table cell is a view of its own with a few characters in it, and laid
    /// out nested inside stacks that measure it more than once: measured on a
    /// simulator a table costs several times a paragraph of the same length. A
    /// pipe is one cell edge, so it counts for extra.
    static func textWeight(_ text: String) -> Int {
        var pipes = 0
        for b in text.utf8 where b == UInt8(ascii: "|") { pipes += 1 }
        return text.utf8.count + 3 * pipes
    }

    /// Roughly how much this row has to lay out (see `Turn.weight`).
    var weight: Int {
        switch self {
        case .steps(let g): return 120 * min(g.events.count, 20)
        case .event(let e):
            switch e.data {
            case .user(_, let t, _, _, _), .assistant(_, let t), .thinking(_, let t), .notice(let t), .secureAsk(_, let t):
                return Self.textWeight(t)
            case .toolResult(_, _, let summary, _): return min(summary.utf8.count, 400)
            case .diff(_, _, let hunks):
                return min(hunks.reduce(0) { $0 + $1.added.count + $1.removed.count } * 80, 6_000)
            default: return 120
            }
        }
    }

    var id: String {
        switch self {
        case .event(let e): e.id
        case .steps(let g): g.id
        }
    }

    /// The number of its (first) event.
    var seq: Int {
        switch self {
        case .event(let e): e.seq
        case .steps(let g): g.events.first?.seq ?? 0
        }
    }
}

/// Consecutive tool calls, edits, results and thoughts.
struct StepGroup: Identifiable, Equatable {
    let id: String
    var events: [WireEvent]

    var toolCount: Int { events.filter { if case .tool = $0.data { return true }; return false }.count }
    var editCount: Int { events.filter { if case .diff = $0.data { return true }; return false }.count }
    var failed: Int {
        events.filter { if case let .toolResult(_, ok, _, _) = $0.data { return !ok }; return false }.count
    }
    /// "Running ×3 · Reading ×2" — distinct verbs in first-seen order, like the desktop.
    var summary: String {
        var counts: [(String, Int)] = []
        for e in events {
            let verb: String?
            switch e.data {
            case .tool(_, let name, _, _, _, _): verb = StepGroup.verb(for: name)
            case .diff: verb = "Editing"
            default: verb = nil
            }
            guard let v = verb else { continue }
            if let i = counts.firstIndex(where: { $0.0 == v }) { counts[i].1 += 1 } else { counts.append((v, 1)) }
        }
        let parts = counts.prefix(3).map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }
        return parts.joined(separator: " · ") + (counts.count > 3 ? " · …" : "")
    }

    static func verb(for tool: String) -> String {
        switch tool {
        case "Bash": return "Running"
        case "Read", "Glob", "Grep", "LS": return "Reading"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "Editing"
        case "WebFetch", "WebSearch": return "Browsing"
        case "Task", "Agent": return "Delegating"
        case "TaskCreate", "TaskUpdate", "TodoWrite": return "Planning"
        default:
            if tool.hasPrefix("mcp__cove-browser__browser") { return "Browsing" }
            if tool.hasPrefix("mcp__cove-browser__sim") { return "Simulating" }
            if tool.hasPrefix("mcp__cove-browser__board") { return "Board" }
            return "Using tools"
        }
    }
}

enum TurnBuilder {
    /// `breaks`: the numbers of the events a list that grew upwards once began with, oldest first (ReadBack). A turn
    /// begun before one of them already had a name on screen, given when its beginning was not here yet, and keeps it:
    /// named after its first message instead, all its rows would be new ones and the reader's place gone with them.
    static func build(_ events: [WireEvent], breaks: [Int] = []) -> [Turn] {
        var turns: [Turn] = []
        var current = Turn(id: breaks.count > 1 ? "t\(breaks[0])" : "t0", items: [])
        var seen = breaks.first ?? 0
        let last = breaks.last
        var group: StepGroup?

        func closeGroup() {
            // Only results, no calls: nothing to show.
            if let g = group, g.events.contains(where: { $0.toolIdIfCall != nil || $0.isThinking }) { current.items.append(.steps(g)) }
            group = nil
        }
        func closeTurn() {
            closeGroup()
            if !current.items.isEmpty || current.tokens != nil { turns.append(current) }
        }

        // A tool's result can arrive after an approval settled in between; it
        // belongs with the call, not in a group of its own.
        func attachResult(_ e: WireEvent, toolId: String) -> Bool {
            if var g = group, g.events.contains(where: { $0.toolIdIfCall == toolId }) { g.events.append(e); group = g; return true }
            for (i, item) in current.items.enumerated().reversed() {
                if case var .steps(g) = item, g.events.contains(where: { $0.toolIdIfCall == toolId }) {
                    g.events.append(e); current.items[i] = .steps(g); return true
                }
            }
            return false
        }

        for e in events {
            if e.seq > seen {
                if let b = breaks.last(where: { $0 > seen && $0 <= e.seq }) {
                    if case .user = e.data {} else { current.id = b == last ? "t0" : "t\(b)" }
                }
                seen = e.seq
            }
            switch e.data {
            case .user:
                closeTurn()
                current = Turn(id: e.id, items: [.event(e)], startedAt: e.ts)
            case .toolResult(let toolId, _, _, _):
                if !attachResult(e, toolId: toolId) {
                    if group == nil { group = StepGroup(id: "g-\(e.id)", events: []) }
                    group!.events.append(e)
                }
            // Main's routing (a session started, a message sent to one) is what its turn did, so
            // it stands as a receipt of its own instead of folding into "3 steps".
            case let .tool(_, name, _, _, _, _) where ConductorReceipt.of(name) != nil:
                closeGroup()
                current.items.append(.event(e))
            case .tool, .diff, .thinking:
                if group == nil { group = StepGroup(id: "g-\(e.id)", events: []) }
                group!.events.append(e)
            // A file the agent handed over is a thing you came back for, not a
            // step it took: it gets its own row rather than folding into a
            // "3 steps" group you would have to open to find it again.
            case .assistant, .approval, .secureAsk, .approvalEnd, .notice, .file:
                closeGroup()
                current.items.append(.event(e))
            case let .turnEnd(_, _, cost, tokens, _):
                closeGroup()
                current.cost = cost
                current.tokens = tokens
                current.endedAt = e.ts
            case .session, .cut, .unknown:
                break
            }
        }
        closeTurn()
        return turns
    }
}


extension WireEvent {
    /// The id of a tool call or edit, for pairing it with its result.
    var toolIdIfCall: String? {
        switch data {
        case .tool(let id, _, _, _, _, _), .diff(let id, _, _): id
        default: nil
        }
    }
    var isThinking: Bool { if case .thinking = data { return true }; return false }
}


/// Which rows of a conversation are laid out.
///
/// The transcript is a non-lazy stack (see ChatView.transcript), so every row
/// in it is measured on every layout pass, and iOS makes several of those when
/// the app is put away (one per snapshot, in each appearance). The window is
/// cut by how much the rows SAY, newest first, and the cut can fall inside a
/// turn: a turn is everything the agent did for one message, and in a real
/// working session that is most of the conversation (110 000 characters in two
/// turns), so cutting only between turns cut nothing.
enum TurnWindow {
    struct Result {
        var turns: [Turn]
        /// Rows left out, for the "Show earlier" button.
        var hidden: Int
        /// The oldest row shown, nil when there is nothing.
        var firstItemId: String?
        /// Rows newer than the last one shown (the reader is far up, see `between`).
        var below = 0
    }

    /// - maxTurns: never more turns than this are touched.
    /// - budget: stop once the rows taken weigh more than this...
    /// - leastItems: ...but always take at least this many, newest first.
    /// - floor: a row that stays shown even if the budget would cut it (what
    ///   the reader was looking at, see ChatView.windowFloor).
    /// How much the reader's place may keep in the window: twice the budget (which grows with what they
    /// asked to see) and this much of what has arrived below since. It was three budgets, a few long
    /// replies: the agent writing two more while you read further up threw away the rows you were reading,
    /// and the page with them (2026-12-28). 40 000 characters in all to begin with, still far from the
    /// 110 000 that froze it.
    static let floorAllowance = 30_000

    /// Where the row `id` is now. A group of steps is named after its first event, and events change groups
    /// (a message sent mid-turn finds its place, the oldest events leave the phone): then the row holding
    /// that event's number stands in, or the oldest row there is.
    private static func place(of id: String, in turns: [Turn]) -> (turn: Int, item: Int)? {
        for (t, turn) in turns.enumerated() { for (i, item) in turn.items.enumerated() where item.id == id { return (t, i) } }
        guard let seq = id.split(separator: "#").last.flatMap({ Int($0) }) else { return nil }
        var best: (turn: Int, item: Int)? = turns.first.map { _ in (0, 0) }
        for (t, turn) in turns.enumerated() { for (i, item) in turn.items.enumerated() where item.seq <= seq { best = (t, i) } }
        return best
    }

    /// The most that is laid out while someone reads further up. Past it the NEWEST rows go: they are many screens
    /// below, where nothing moves by it, and come back as the reader does. The whole of a long chat laid out at once
    /// is what froze the app.
    static let readingCap = 40_000

    /// The rows from `floor` to `end` (nil: to the newest).
    static func between(_ turns: [Turn], floor: String, end: String?) -> Result {
        guard let f = place(of: floor, in: turns) else { return Result(turns: turns, hidden: 0, firstItemId: turns.first?.items.first?.id) }
        var e = (turn: turns.count - 1, item: max(0, turns[turns.count - 1].items.count - 1))
        if let p = end.flatMap({ place(of: $0, in: turns) }), (p.turn, p.item) >= (f.turn, f.item) { e = p }
        var out = Array(turns[f.turn...e.turn])
        let below = max(0, turns[e.turn].items.count - 1 - e.item) + turns[(e.turn + 1)...].reduce(0) { $0 + $1.items.count }
        if below > 0 { out[out.count - 1].items = Array(out[out.count - 1].items.prefix(e.item + 1)) }
        if f.item > 0 { out[0].items = Array(out[0].items.dropFirst(f.item)) }
        return Result(turns: out, hidden: turns[..<f.turn].reduce(0) { $0 + $1.items.count } + f.item,
                      firstItemId: out.first?.items.first?.id, below: below)
    }

    /// The last row to lay out from `floor` on: `cap` worth of them, and always up to `keep` (what is on screen) and
    /// a few rows. Nil when that reaches the newest.
    static func end(_ turns: [Turn], from floor: String, keep: String?, cap: Int = readingCap) -> String? {
        let items = turns.flatMap(\.items)
        guard let f = index(of: floor, in: turns) else { return nil }
        let least = max(f + 5, keep.flatMap { index(of: $0, in: turns) }.map { $0 + 3 } ?? 0)
        var used = 0
        for i in f..<items.count {
            used += items[i].weight
            if used > cap, i >= least { return i == items.count - 1 ? nil : items[i].id }
        }
        return nil
    }

    /// One batch of newer rows below `end`, and the floor that then keeps the whole within the cap: never past
    /// `top`, the first row on screen, less a few.
    static func later(_ turns: [Turn], floor: String, end: String, top: String?, weight: Int, cap: Int = readingCap) -> (floor: String, end: String?) {
        let items = turns.flatMap(\.items)
        guard let f = index(of: floor, in: turns), let e = index(of: end, in: turns) else { return (floor, nil) }
        var last = e, used = 0
        while last < items.count - 1, used <= weight { last += 1; used += items[last].weight }
        var first = last, all = items[last].weight
        while first > f, all + items[first - 1].weight <= cap { first -= 1; all += items[first].weight }
        let most = max(f, (top.flatMap { index(of: $0, in: turns) } ?? f) - 4)
        return (items[min(first, most)].id, last == items.count - 1 ? nil : items[last].id)
    }

    /// The row's place among all of them.
    static func index(of id: String, in turns: [Turn]) -> Int? {
        place(of: id, in: turns).map { p in turns[..<p.turn].reduce(0) { $0 + $1.items.count } + p.item }
    }

    /// The row that holds the event with this number.
    static func row(ofSeq seq: Int, in turns: [Turn]) -> String? {
        for turn in turns {
            for item in turn.items {
                switch item {
                case .event(let e): if e.seq == seq { return item.id }
                case .steps(let g): if g.events.contains(where: { $0.seq == seq }) { return item.id }
                }
            }
        }
        return nil
    }

    /// The floor for one more batch of earlier rows: `weight` worth of them above `id`.
    static func earlier(_ turns: [Turn], than id: String?, weight: Int) -> String? {
        let items = turns.flatMap(\.items)
        guard let id, let p = place(of: id, in: turns) else { return id }
        let at = turns[..<p.turn].reduce(0) { $0 + $1.items.count } + p.item
        var i = at, used = 0
        while i > 0, used <= weight { i -= 1; used += items[i].weight }
        return items[i].id
    }

    static func visible(_ turns: [Turn], maxTurns: Int, budget: Int, leastItems: Int,
                        floor: String? = nil) -> Result {
        var used = 0
        var taken = 0
        var touched = 0
        var start: (turn: Int, item: Int)?
        outer: for ti in turns.indices.reversed() {
            if touched >= maxTurns { break }
            touched += 1
            let items = turns[ti].items
            for ii in items.indices.reversed() {
                if used > budget, taken >= leastItems { break outer }
                used += items[ii].weight
                taken += 1
                start = (ti, ii)
            }
        }
        // What the reader was looking at stays, wherever the budget would cut —
        // up to a point. Every row that arrives while they read adds to what
        // is kept, and the stack is not lazy: a long working turn streaming in
        // under someone reading higher up grew the window to the whole
        // conversation, and the app-switcher snapshot of it ran past the ten
        // seconds iOS allows (0x8BADF00D, build 201, 2026-11-24). Past
        // `floorAllowance` the page may jump instead.
        if let s = start, let f = floor.flatMap({ place(of: $0, in: turns) }), (f.turn, f.item) < (s.turn, s.item) {
            var kept = 0
            for t in f.turn..<turns.count {
                for (i, item) in turns[t].items.enumerated() where t > f.turn || i >= f.item { kept += item.weight }
            }
            if kept <= 2 * budget + floorAllowance { start = f }
        }
        guard let start else { return Result(turns: [], hidden: turns.reduce(0) { $0 + $1.items.count }, firstItemId: nil) }
        var out = Array(turns[start.turn...])
        if start.item > 0 {
            out[0].items = Array(out[0].items[start.item...])
        }
        let hidden = turns[..<start.turn].reduce(0) { $0 + $1.items.count } + start.item
        return Result(turns: out, hidden: hidden, firstItemId: out.first?.items.first?.id)
    }
}


/// The Conductor's routing calls, said the way the Mac says them ("✦ New session").
enum ConductorReceipt {
    struct Look { let mark: String; let word: String; let green: Bool }
    static func of(_ tool: String) -> Look? {
        guard tool.hasPrefix("mcp__"), let r = tool.range(of: "__conductor_") else { return nil }
        switch String(tool[r.upperBound...]) {
        case "spawn_session": return Look(mark: "✦", word: "New agent", green: true)
        case "send_to_session": return Look(mark: "↳", word: "Sent to an agent", green: false)
        case "merge_session": return Look(mark: "⇡", word: "Merged", green: false)
        case "close_session": return Look(mark: "✕", word: "Closed an agent", green: false)
        case "adopt_session": return Look(mark: "↪", word: "Connected a chat", green: false)
        default: return nil
        }
    }
}

extension ConductorReceipt {
    /// The receipt's words with the agent it names: ("Sent to", "Fix the header #107"). Without a
    /// target (an older Mac) the plain word stands and the detail follows, as before.
    static func said(tool: String, route: ToolRoute?, detail: String, chats: [WireChat], workspaceId: String) -> (head: String, tail: String)? {
        guard let look = of(tool), let r = tool.range(of: "__conductor_") else { return nil }
        let kind = String(tool[r.upperBound...])
        let match = route.flatMap { route in
            chats.first { $0.workspaceId == workspaceId && $0.conductor == "session"
                && ((route.chatId != nil && $0.id == route.chatId) || (route.ticket != nil && $0.ticket == route.ticket)) }
        }
        let title = (match?.title ?? route?.title).map { WireConductorSession.cleanTitle($0) }
        let number = (route?.ticket ?? match?.ticket).map { "#\($0)" }
        let who = [title, number].compactMap { $0 }.joined(separator: " ")
        switch kind {
        case "send_to_session": return who.isEmpty ? (look.word, detail) : ("Sent to", who)
        case "spawn_session": return (look.word, title ?? detail)
        case "merge_session": return who.isEmpty ? (look.word, detail) : ("Merged", who)
        case "close_session": return who.isEmpty ? (look.word, detail) : ("Closed", who)
        default: return (look.word, detail)
        }
    }
}

extension ConductorReceipt {
    /// The agent a receipt names, when it can be found among this project's chats.
    struct Target { var title: String?; var number: Int?; var chatId: String? }
    static func target(route: ToolRoute?, chats: [WireChat], workspaceId: String) -> Target? {
        guard let route else { return nil }
        let match = chats.first { $0.workspaceId == workspaceId && $0.conductor == "session"
            && ((route.chatId != nil && $0.id == route.chatId) || (route.ticket != nil && $0.ticket == route.ticket)) }
        let t = Target(title: (match?.title ?? route.title).map { WireConductorSession.cleanTitle($0) },
                       number: route.ticket ?? match?.ticket, chatId: match?.id ?? route.chatId)
        return t.title == nil && t.number == nil ? nil : t
    }
}

/// The conversation in the order it was had, not the order the Mac logged it, in the one case where
/// the two differ.
///
/// A message sent while the agent is still writing an answer is logged the moment it is sent, but
/// the rest of that answer is logged after it, with the turn's end right behind (real Conductor
/// log: your message seq 2410, the end of the previous answer 2411, its turn_end 2412). Shown by
/// number, your message jumped above the reply you had watched being written. It belongs after it.
///
/// ONLY that case. Claude Code reads a mid-turn message at its next step, so when the agent goes on
/// to act (a tool, a result, an edit, an approval) the message was taken in right there and what
/// follows is the answer to it: it stays where the Mac logged it. An earlier version held every
/// message sent mid-turn until the turn ended. A working chat is one turn that runs for an hour,
/// so every message you sent in it sank to the bottom under all of the agent's answers (real log,
/// General in HOBBY, 20:33 to 20:53: nine messages, no turn_end between them).
///
/// Numbers only, never times: the phone's clock can be minutes off the Mac's.
enum ConversationOrder {
    struct Result: Equatable {
        /// Everything settled, in conversation order.
        var events: [WireEvent]
        /// Messages waiting for the turn still running to end: shown under its streaming reply.
        var queued: [WireEvent]
        var all: [WireEvent] { events + queued }
    }

    /// Whether the message at `i` is only followed by the tail of the answer being written and then
    /// the turn's end (or by nothing yet): the agent has not acted on it, so it waits for the end.
    private static func waitsForTurnEnd(_ events: [WireEvent], after i: Int) -> Bool {
        var j = i + 1
        while j < events.count {
            switch events[j].data {
            case .user, .notice, .assistant, .thinking: j += 1
            case .turnEnd: return true
            default: return false
            }
        }
        return true
    }

    static func arrange(_ events: [WireEvent]) -> Result {
        var out: [WireEvent] = []
        out.reserveCapacity(events.count)
        var held: [WireEvent] = []
        // Whether the agent has done anything since the last turn ended: a message arriving
        // then may be waiting for this turn. A quiet chat, or one whose agent stopped, holds nothing.
        var answering = false
        for (i, e) in events.enumerated() {
            switch e.data {
            // A notice too: "[Superagent] … just finished a turn" is a message to the agent. One
            // about it (stopped, model fallback) held to the turn's end still lands at the end.
            case .user where answering && waitsForTurnEnd(events, after: i),
                 .notice where answering && waitsForTurnEnd(events, after: i):
                held.append(e)
                continue
            case .turnEnd:
                out.append(e)
                out += held
                held.removeAll()
                answering = false
                continue
            case .session:
                // A new run starts: whatever was waiting is what it was started for.
                out += held
                held.removeAll()
                answering = false
            case .assistant, .thinking, .tool, .toolResult, .diff, .approval, .secureAsk, .approvalEnd, .file:
                answering = true
            case .user, .notice, .cut, .unknown:
                break
            }
            out.append(e)
        }
        return Result(events: out, queued: held)
    }
}
