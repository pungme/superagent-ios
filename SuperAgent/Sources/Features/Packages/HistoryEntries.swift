import SwiftUI

/// Package B's lines in the menu of a chat in the sidebar's lists, which package C owns ("Until done").
/// A menu cannot hold a sheet: keep what one needs in `connection.historyState` and show it from a screen of yours.
struct HistoryChatEntries: View {
    let connection: Connection
    let chat: WireChat

    var body: some View {
        if connection.historyLevel >= 1 {
            // Nothing yet.
        }
    }
}
