import SwiftUI

/// Package C's lines in an open chat's ⋯ menu, which package B owns (archive, a chat's changes).
/// A menu cannot hold a sheet: what one needs goes in `connection.listsState`, shown from RootView.
struct ListsChatEntries: View {
    let connection: Connection
    let chat: WireChat

    var body: some View {
        if connection.listsLevel >= 1 {
            // Nothing yet.
        }
    }
}
