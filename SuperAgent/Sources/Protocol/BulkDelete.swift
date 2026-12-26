import Foundation

/// "Delete 31 closed agents?" on the phone (2026-12-26, "why cant i approve from ipad"; the Mac's `conductor: 15`).
///
/// The Mac owns the question (desktop `main/conductor-bulk-asks.ts`): it is shown in the Mac's window and on every
/// phone at once, the first answer counts, and it closes everywhere. What may be deleted is decided on the Mac; the
/// phone only says which of the listed agents the person kept. Rules and words mirror the Mac's dialog
/// (desktop `components/BulkDelete.tsx`, `shared/conductor-triage.ts`, `shared/conductor-bulk-delete.ts`).
struct WireBulkItem: Codable, Hashable, Sendable, Identifiable {
    var chatId: String
    var ticket: Int?
    var title: String
    var closedAt: Double?
    /// `go`: nothing to lose. `tick`: its work is checked and saved first. `refuse`: working now, never deleted.
    var outcome: String
    var flag: String?
    var id: String { chatId }
}

/// What the check found for one agent, after saving its work.
struct WireBulkFound: Codable, Hashable, Sendable {
    var chatId: String
    /// `clear`, `ask` (a quick yes or no) or `keep` (stays, whatever the answer).
    var verdict: String
    var words: String
    var details: [String]
    var recommend: String?
}

struct WireBulkAsk: Codable, Hashable, Sendable, Identifiable {
    struct Progress: Codable, Hashable, Sendable { var done: Int; var total: Int }
    struct Edits: Codable, Hashable, Sendable { var count: Int; var files: [String]; var beforeAgents: Bool }
    var requestId: String
    var workspaceId: String
    var filter: String
    var by: String?
    var items: [WireBulkItem]
    var missing: [Int]
    var projectEdits: Edits?
    var progress: Progress?
    var sorted: [WireBulkFound]?
    var failed: Bool?
    var id: String { requestId }
}

struct WireBulkUndo: Codable, Hashable, Sendable {
    var batchId: String
    var workspaceId: String
    var ids: [String]
    var ms: Double
    var label: String?
}

enum BulkDeleteEvent: Sendable, Equatable {
    case state(asks: [WireBulkAsk], undo: [WireBulkUndo])
    case ask(WireBulkAsk)
    case progress(requestId: String, WireBulkAsk.Progress)
    case sorted(requestId: String, items: [WireBulkFound], failed: Bool)
    case settled(requestId: String, how: String)
    case pending(WireBulkUndo)
    case done(batchId: String, undone: Bool, removed: Int, kept: Int, label: String?)
    /// From a newer Mac.
    case unknown
}

extension BulkDeleteEvent: Decodable {
    private enum K: String, CodingKey { case type, asks, undo, ask, requestId, done, total, items, failed, how, batchId, undone, removed, kept, label }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .type) {
        case "state":
            self = .state(asks: try c.decode([WireBulkAsk].self, forKey: .asks), undo: try c.decode([WireBulkUndo].self, forKey: .undo))
        case "ask":
            self = .ask(try c.decode(WireBulkAsk.self, forKey: .ask))
        case "progress":
            self = .progress(requestId: try c.decode(String.self, forKey: .requestId),
                             .init(done: try c.decode(Int.self, forKey: .done), total: try c.decode(Int.self, forKey: .total)))
        case "sorted":
            self = .sorted(requestId: try c.decode(String.self, forKey: .requestId), items: try c.decode([WireBulkFound].self, forKey: .items),
                           failed: try c.decodeIfPresent(Bool.self, forKey: .failed) ?? false)
        case "settled":
            self = .settled(requestId: try c.decode(String.self, forKey: .requestId), how: try c.decode(String.self, forKey: .how))
        case "pending":
            self = .pending(try c.decode(WireBulkUndo.self, forKey: .undo))
        case "done":
            self = .done(batchId: try c.decode(String.self, forKey: .batchId), undone: try c.decode(Bool.self, forKey: .undone),
                         removed: try c.decode(Int.self, forKey: .removed), kept: try c.decode(Int.self, forKey: .kept),
                         label: try c.decodeIfPresent(String.self, forKey: .label))
        default:
            self = .unknown
        }
    }
}

/// What this phone shows of it: the open questions, and one line at the bottom for what became of the last.
struct BulkDeleteState: Equatable, Sendable {
    struct Note: Equatable, Sendable, Identifiable {
        var id: String
        var text: String
        /// The batch Undo cancels; nil once it is over.
        var undo: String?
        var until: Date
    }

    private(set) var asks: [WireBulkAsk] = []
    var note: Note?
    /// Agents waiting out their Undo: gone from the lists already, nothing deleted yet.
    private(set) var hidden: [String: Set<String>] = [:]
    /// Questions answered here: their end is no news.
    private var mine: Set<String> = []

    var hiddenIds: Set<String> { hidden.values.reduce(into: []) { $0.formUnion($1) } }

    mutating func answering(_ requestId: String) { mine.insert(requestId) }
    mutating func notAnswered(_ requestId: String) { mine.remove(requestId) }
    /// Answered or run out while this phone was away: the Mac says it is gone.
    mutating func drop(_ requestId: String, now: Date = .now) {
        guard asks.contains(where: { $0.requestId == requestId }) else { return }
        asks.removeAll { $0.requestId == requestId }
        note = Note(id: "gone-\(requestId)", text: "Already answered on your Mac or another device", until: now.addingTimeInterval(4))
    }

    mutating func apply(_ e: BulkDeleteEvent, now: Date = .now) {
        switch e {
        case let .state(open, undo):
            asks = open
            hidden = Dictionary(undo.map { ($0.batchId, Set($0.ids)) }, uniquingKeysWith: { a, _ in a })
            if let u = undo.last { show(u, now) } else if note?.undo != nil { note = nil }
        case .ask(let a):
            if let i = index(a.requestId) { asks[i] = a } else { asks.append(a) }
        case let .progress(id, p):
            if let i = index(id) { asks[i].progress = p }
        case let .sorted(id, items, failed):
            if let i = index(id) { asks[i].sorted = items; asks[i].failed = failed }
        case let .settled(id, how):
            let here = mine.remove(id) != nil
            guard let i = index(id) else { return }
            asks.remove(at: i)
            if how == "expired" {
                note = Note(id: id, text: "Nobody answered in time. Nothing was deleted.", until: now.addingTimeInterval(6))
            } else if how == "cancelled", !here {
                note = Note(id: id, text: "Cancelled on another device. Nothing was deleted.", until: now.addingTimeInterval(4))
            }
        case .pending(let u):
            hidden[u.batchId] = Set(u.ids)
            show(u, now)
        case let .done(batchId, undone, removed, kept, label):
            hidden[batchId] = nil
            note = Note(id: batchId + "-done", text: BulkDeleteWords.done(undone: undone, removed: removed, kept: kept, label: label),
                        until: now.addingTimeInterval(4))
        case .unknown:
            break
        }
    }

    private func index(_ id: String) -> Int? { asks.firstIndex { $0.requestId == id } }
    private mutating func show(_ u: WireBulkUndo, _ now: Date) {
        note = Note(id: u.batchId, text: BulkDeleteWords.deleting(count: u.ids.count, label: u.label), undo: u.batchId,
                    until: now.addingTimeInterval(u.ms / 1000))
    }
}

/// The question as it stands with the person's answers so far.
struct BulkDecision: Equatable {
    let ask: WireBulkAsk
    /// Per agent: true = delete, false = keep. A question left open counts as yes (its work was saved first).
    var answers: [String: Bool] = [:]

    private func rows(_ o: String) -> [WireBulkItem] { ask.items.filter { $0.outcome == o } }
    private func found(_ v: String) -> [WireBulkFound] { (ask.sorted ?? []).filter { $0.verdict == v } }

    var needsCheck: Bool { ask.items.contains { $0.outcome == "tick" } }
    var checking: Bool { needsCheck && ask.sorted == nil }
    var failed: Bool { ask.failed ?? false }
    var asks: [WireBulkFound] { found("ask") }
    var next: WireBulkFound? { asks.first { answers[$0.chatId] == nil } }
    var one: WireBulkItem? { ask.items.count == 1 ? ask.items[0] : nil }

    /// The ids the answer carries: what needed a look and may go.
    var yes: [String] { (ask.sorted ?? []).filter { $0.verdict == "clear" || ($0.verdict == "ask" && answers[$0.chatId] != false) }.map(\.chatId) }
    var count: Int { rows("go").count + yes.count }
    var stay: Int { ask.items.count - count }

    mutating func answerAll(_ delete: Bool) { for a in asks where answers[a.chatId] == nil { answers[a.chatId] = delete } }

    var title: String {
        if let one { return "Delete \(BulkDeleteWords.name(one))?" }
        return BulkDeleteWords.title(count: ask.items.count - rows("refuse").count, filter: ask.filter)
    }
    var intro: String {
        one == nil ? "Their chats and leftover folders go. Anything worth keeping is saved first."
            : "Its chat and its folder go. Anything worth keeping is saved first."
    }
    var checkingLine: String {
        guard let p = ask.progress, p.total > 0 else {
            let n = rows("tick").count
            return n == 1 ? "Checking it…" : "Checking \(n) agents…"
        }
        return "Checking \(min(p.done + 1, p.total)) of \(p.total)…"
    }
    var headline: String? {
        if failed { return "Some could not be checked, so nothing was saved from them. Delete still deletes them." }
        if one != nil { return next == nil ? (found("keep").first ?? found("clear").first)?.words : nil }
        return BulkDeleteWords.headline(cleared: rows("go").count + found("clear").count, asks: next == nil ? 0 : asks.count,
                                        kept: found("keep").count + rows("refuse").count)
    }
    var button: String { one != nil || checking ? "Delete" : "Delete \(count) \(count == 1 ? "agent" : "agents")" }
    var tally: String { "\(count) to delete" + (stay > 0 ? " · \(stay) \(stay == 1 ? "stays" : "stay")" : "") }

    /// What happens to one agent, for the Details list.
    func said(_ i: WireBulkItem) -> String {
        if i.outcome == "refuse" { return i.flag.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Still working, so it stays." }
        if i.outcome == "go" { return "Nothing to lose. Deleted." }
        guard let t = ask.sorted?.first(where: { $0.chatId == i.chatId }) else {
            return failed ? "Could not be checked: nothing was saved from it." : "Checking…"
        }
        guard t.verdict == "ask" else { return t.words }
        switch answers[i.chatId] {
        case true?: return "Work saved. Deleted."
        case false?: return "You kept it."
        case nil: return "Goes with Delete; its work is saved first."
        }
    }
    var editsLine: String? {
        guard let e = ask.projectEdits else { return nil }
        let when = e.beforeAgents ? " from before \(ask.items.count == 1 ? "this agent" : "these agents")" : ""
        return "The main folder has \(e.count) uncommitted edit\(e.count == 1 ? "" : "s")\(when); \(e.count == 1 ? "it stays" : "they stay")."
    }
}

enum BulkDeleteWords {
    static func plural(_ n: Int, _ one: String) -> String { "\(n) \(n == 1 ? one : one + "s")" }
    static func name(_ i: WireBulkItem) -> String {
        let t = i.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let n = i.ticket.map { "#\($0)" }
        return t.isEmpty ? (n ?? "this agent") : t + (n.map { " (\($0))" } ?? "")
    }
    static func title(count: Int, filter: String) -> String {
        "Delete \(plural(count, filter == "numbers" || filter == "chats" ? "agent" : "closed agent"))?"
    }
    static func headline(cleared: Int, asks: Int, kept: Int) -> String {
        let head = cleared > 0 ? "Cleared \(plural(cleared, "agent"))." : "Nothing was safe to clear."
        var rest: [String] = []
        if asks > 0 { rest.append("\(asks) \(asks == 1 ? "needs" : "need") a quick yes/no") }
        if kept > 0 { rest.append("\(kept) \(kept == 1 ? "stays" : "stay") for now") }
        return rest.isEmpty ? head : "\(head) \(rest.joined(separator: "; "))."
    }
    static func deleting(count: Int, label: String?) -> String { "Deleting \(label ?? plural(count, "agent"))…" }
    static func done(undone: Bool, removed: Int, kept: Int, label: String?) -> String {
        if undone { return "Nothing was deleted" }
        if let label, removed + kept == 1 { return removed == 1 ? "Deleted \(label)" : "Kept \(label): it could not be deleted safely" }
        return "Deleted \(plural(removed, "agent"))" + (kept > 0 ? " · kept \(kept)" : "")
    }
}
