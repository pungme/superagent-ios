import Foundation
import Observation

/// Phone work package C. Lists and branches: tidy projects and chats from the phone (rows 6, 9, 28 to 31).
/// The Mac's side is desktop `main/companion/lists-rpc.ts`.

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.listsState` holds the one copy.
@MainActor
@Observable
final class ListsState {
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.lists`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var listsLevel: Int { info?.packages?.lists ?? 0 }
}
