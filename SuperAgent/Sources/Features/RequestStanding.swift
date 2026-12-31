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
    /// An ordinary permission by its exact id.
    static func plain(_ id: String, in events: [WireEvent]) -> WireEvent? {
        events.last { if case let .approval(a, _, _, _, _, _, _, _) = $0.data { a == id } else { false } }
    }

    /// The id "Show again" gave an ordinary permission: the very same tool and command, newer, still waiting.
    static func plainAgain(_ id: String, in events: [WireEvent]) -> String? {
        guard let old = plain(id, in: events), case let .approval(_, tool, preview, _, _, _, _, _) = old.data else { return nil }
        let open = ApprovalStates(events).open
        for e in events.reversed() where e.seq > old.seq {
            if case let .approval(a, t, p, _, _, _, _, _) = e.data, a != id, t == tool, p == preview, open.contains(a) { return a }
        }
        return nil
    }
}
