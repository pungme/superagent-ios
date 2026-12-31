import SwiftUI

/// Where one request stands, in the words its sheet uses. A sheet called "Waiting for you" showed a permission that
/// had been answered already, with no buttons and no reason (2026-12-31, "Why cant i approve here?").
enum RequestStanding: Equatable, Sendable {
    case waiting
    case allowed, denied
    /// It went away before its time: the agent was stopped or moved on.
    case withdrawn
    case expired
    /// The Mac took no answer for it any more, and what became of it has not arrived (yet).
    case gone

    /// `clockOver`: this device's clock ran past it. The Mac's word wins over both.
    static func of(_ end: ApprovalStates.End?, clockOver: Bool = false, refused: Bool = false) -> Self {
        switch end?.outcome {
        case .approved: .allowed
        case .denied: .denied
        case .expired: end!.withdrawn ? .withdrawn : .expired
        case nil: clockOver ? .expired : refused ? .gone : .waiting
        }
    }

    var title: String {
        switch self {
        case .waiting: "Waiting for you"
        case .allowed, .denied: "Already answered"
        case .withdrawn: "No longer needed"
        case .expired: "Ran out of time"
        case .gone: "No longer waiting"
        }
    }

    /// Under the card. The card itself says that it ran out or went away.
    func line(handoff: Bool = false) -> String? {
        switch self {
        case .allowed: handoff ? "Already answered: done." : "Already answered: allowed."
        case .denied: handoff ? "Already answered: skipped." : "Already answered: not allowed."
        case .gone: "Your Mac no longer waits for this one. It was answered somewhere else, or the agent moved on. Your tap changed nothing."
        case .waiting, .withdrawn, .expired: nil
        }
    }
}

extension OpenRequest {
    /// An ordinary permission by its exact id: the newest request of that id, unless that one is a key's or a login's.
    static func plain(_ id: String, in events: [WireEvent]) -> WireEvent? {
        for e in events.reversed() {
            if case let .approval(a, _, _, _, _, _, _, _) = e.data, a == id { return e }
            if case let .secureAsk(ask, _) = e.data, ask.id == id { return nil }
        }
        return nil
    }

    /// No later request has got this one's id.
    static func isStillAsked(_ asked: WireEvent, in events: [WireEvent]) -> Bool {
        guard case let .approval(id, _, _, _, _, _, _, _) = asked.data, let now = plain(id, in: events) else { return true }
        return now.seq <= asked.seq
    }

    /// The id "Show again" gave an ordinary permission: the very same tool and command, newer, still waiting.
    static func plainAgain(_ id: String, in events: [WireEvent]) -> String? {
        guard let old = plain(id, in: events), case let .approval(_, tool, preview, _, _, _, _, _) = old.data else { return nil }
        let states = ApprovalStates(events)
        for e in events.reversed() where e.seq > old.seq {
            if case let .approval(a, t, p, _, _, _, _, _) = e.data, a != id, t == tool, p == preview, states.waits(a, e.seq) { return a }
        }
        return nil
    }
}

extension Connection {
    func isStillAsked(_ asked: WireEvent) -> Bool {
        OpenRequest.isStillAsked(asked, in: transcripts[asked.chatId]?.events ?? [])
    }
}

/// How long the sheet looks for a request that this device does not hold. The Mac's own answer by id is about keys and
/// logins only: for anything else its "no longer waiting" means nothing.
struct RequestSearch {
    static let least: TimeInterval = 8, quiet: TimeInterval = 3, most: TimeInterval = 30
    static let notHere = "This request is not in the chat on this device. If it still waits, answer it on your Mac."
    let since: Date
    private var newest: Int?
    private var moved: Date
    init(_ newest: Int?, now: Date = .now) { (since, moved, self.newest) = (now, now, newest) }
    /// `newest`: the last event held. The chat still comes in while that changes.
    mutating func isOver(_ newest: Int?, now: Date = .now) -> Bool {
        if newest != self.newest { (self.newest, moved) = (newest, now) }
        let waited = now.timeIntervalSince(since)
        return waited >= Self.most || (waited >= Self.least && now.timeIntervalSince(moved) >= Self.quiet)
    }
}
