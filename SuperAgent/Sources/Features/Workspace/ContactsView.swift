import SwiftUI

/// A project's contacts (package D). Nothing opens it while the Mac's `packages.panels` is absent.
struct ContactsView: View {
    let connection: Connection
    let workspace: WireWorkspace

    var body: some View {
        ContentUnavailableView("No contacts yet", systemImage: "person.2")
            .background(Theme.panel)
            .navigationTitle("Contacts")
    }
}
