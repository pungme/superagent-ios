import SwiftUI

/// Package D's lines in a project's hold menu (package C's) and an open chat's ⋯ menu (package B's): Contacts.
struct PanelsProjectEntries: View {
    let connection: Connection
    let workspace: WireWorkspace
    let open: (WorkspacePanel) -> Void

    var body: some View {
        if connection.panelsLevel >= 1, !workspace.isBrowser, !workspace.isComputer {
            Button { open(WorkspacePanel(kind: .contacts, workspace: workspace)) } label: {
                Label("Contacts", systemImage: "person.2")
            }
        }
    }
}
