import SwiftUI

/// Package D's lines in a project's hold menu (package C's) and an open chat's ⋯ menu (package B's): Contacts, and Builds.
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
        // Only a project that ships has builds; the Mac says which.
        if connection.hasBuilds(workspace) {
            Button { open(WorkspacePanel(kind: .builds, workspace: workspace)) } label: {
                Label("Builds", systemImage: "shippingbox")
            }
        }
    }
}
