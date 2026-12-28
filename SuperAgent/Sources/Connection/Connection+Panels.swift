import Foundation
import Observation

/// Phone work package D. Project panels: files, board, contacts, browser and simulator (rows 14, 15, 16, 20, 24).
/// The Mac's side is desktop `main/companion/panels-rpc.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.panelsState` holds the one copy.
@MainActor
@Observable
final class PanelsState {
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.panels`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var panelsLevel: Int { info?.packages?.panels ?? 0 }
}
