import Foundation
import Observation

/// Phone work package E. This Mac and your day: settings, statistics, calendar, routines (rows 8, 13, 19, 21, 22, 23, 26, 27).
/// The Mac's side is desktop `main/companion/mac-settings-rpc.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.macSettingsState` holds the one copy.
@MainActor
@Observable
final class MacSettingsState {
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.macSettings`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var macSettingsLevel: Int { info?.packages?.macSettings ?? 0 }
}
