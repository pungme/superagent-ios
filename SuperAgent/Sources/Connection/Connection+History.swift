import Foundation
import Observation

/// Phone work package B. Chat: nothing in a chat needs the Mac (rows 2, 7, 10, 25).
/// The Mac's side is desktop `main/companion/history-rpc.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.historyState` holds the one copy.
@MainActor
@Observable
final class HistoryState {
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.history`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var historyLevel: Int { info?.packages?.history ?? 0 }
}
