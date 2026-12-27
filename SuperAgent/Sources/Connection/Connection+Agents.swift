import Foundation
import Observation

/// Phone work package A. Agents: run a whole Conductor from the phone (rows 3, 4, 5, 11, 12, 17, 18).
/// The Mac's side is desktop `main/companion/agents-rpc.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.agentsState` holds the one copy.
@MainActor
@Observable
final class AgentsState {
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.agents`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var agentsLevel: Int { info?.packages?.agents ?? 0 }
}
