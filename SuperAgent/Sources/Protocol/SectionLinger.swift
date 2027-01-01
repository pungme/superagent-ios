import Foundation

/// A card that changes section in the agents list (Needs you → Working, Working → Waiting / Ready / Done…)
/// does not pop. It LINGERS in its old section for `lingerMs`, dimmed with a quiet "→ Working" tag, then the list
/// lets go and the card glides to its new place, where it flashes a soft highlight for `arriveMs`. Only the card's
/// PLACE is held: its status, pill and the Conductor's data are the real, current ones. Cards that change in the
/// same moment are released together. The same rules and numbers as the Mac's list (shared/section-linger.ts).
struct SectionLinger: Equatable {
    static let lingerMs = 1000
    static let arriveMs = 1100
    /// Lingers that end within this of the first one to end are released together.
    static let batchMs = 200

    struct Held: Equatable {
        var chatId: String
        /// The status and state it had where it was listed.
        var fromStatus: String
        var fromState: String?
        var fromGroup: AgentGroup
        /// Where it goes (the tag's word).
        var to: AgentGroup
        var until: Date
    }
    struct Seen: Equatable { var group: AgentGroup; var status: String; var state: String? }

    private(set) var seen: [String: Seen] = [:]
    private(set) var lingers: [String: Held] = [:]
    /// Cards that just arrived: chatId → until.
    private(set) var arrived: [String: Date] = [:]

    /// One step over the sessions as they are now. `first`: the first list (nothing lingers); `reduced`: reduce
    /// motion (nothing lingers; the list's own move is a plain one).
    mutating func step(_ sessions: [WireConductorSession], now: Date, first: Bool = false, reduced: Bool = false) {
        var newSeen: [String: Seen] = [:]
        arrived = arrived.filter { $0.value > now }
        let live = Set(sessions.map(\.chatId))
        for id in lingers.keys where !live.contains(id) { lingers[id] = nil }
        // The lingers that are due go together, with any that end a moment after.
        if let firstEnd = lingers.values.map(\.until).min(), firstEnd <= now {
            let cut = now.addingTimeInterval(Double(Self.batchMs) / 1000)
            for (id, l) in lingers where l.until <= cut {
                lingers[id] = nil
                arrived[id] = now.addingTimeInterval(Double(Self.arriveMs) / 1000)
            }
        }
        for s in sessions {
            let g = s.group
            let was = seen[s.chatId]
            newSeen[s.chatId] = Seen(group: g, status: s.status, state: s.state)
            guard !first, !reduced, let was, was.group != g else { continue }
            // A closed card leaves or returns with its own animation; no linger.
            if s.status == "closed" || was.status == "closed" { lingers[s.chatId] = nil; continue }
            if let held = lingers[s.chatId] {
                // Moved again while lingering: still held where it was first listed.
                if held.fromGroup == g { lingers[s.chatId] = nil } else { lingers[s.chatId]?.to = g }
                continue
            }
            lingers[s.chatId] = Held(chatId: s.chatId, fromStatus: was.status, fromState: was.state, fromGroup: was.group,
                                     to: g, until: now.addingTimeInterval(Double(Self.lingerMs) / 1000))
            arrived[s.chatId] = nil
        }
        seen = newSeen
    }

    /// The sessions to ORDER by: each lingering card as it was (its place only; the card itself shows the real one).
    func placed(_ sessions: [WireConductorSession]) -> [WireConductorSession] {
        if lingers.isEmpty { return sessions }
        return sessions.map { s in
            guard let l = lingers[s.chatId] else { return s }
            var p = s
            p.status = l.fromStatus
            p.state = l.fromState
            return p
        }
    }

    /// When the next linger or arrival ends, or nil.
    var nextEnd: Date? { (lingers.values.map(\.until) + arrived.values).min() }
}
