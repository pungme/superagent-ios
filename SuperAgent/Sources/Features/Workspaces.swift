import SwiftUI

/// The Mac's workspaces ("Spaces": work, hobby…) on the phone: a switcher at the top left of the sidebar,
/// like a profile (as on the Mac, 2026-12-22), and
/// everything below it — projects, chats, Favorites — is the selected workspace's only, as on the Mac.
/// What it wears (WorkspaceSwitcher.tsx): the picture most of its projects share, else letters on a colour.

/// The workspace on screen at the top left of the sidebar, like a profile ("top left or something that
/// feels like its a profile view"): its picture, its name and how many projects it holds. A tap opens the
/// menu to switch, make, rename or delete.
struct SpaceSwitcherRow: View {
    let connection: Connection
    /// Said when the Mac refuses (the last workspace stays).
    var run: (@escaping () async throws -> Void) -> Void
    @State private var creating = false
    @State private var renaming: WireSpace?
    @State private var deleting: WireSpace?
    @State private var name = ""

    var body: some View {
        if let current = connection.currentSpace {
            // As wide as its words, so the menu opens under the name and not in the middle of the row.
            HStack(spacing: 0) {
                switcher(current)
                Spacer(minLength: 0)
            }
            .disabled(connection.state != .connected && connection.spaces.count < 2)
            .alert("New workspace", isPresented: $creating) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    run { _ = try await connection.createSpace(name: n.isEmpty ? "New workspace" : n) }
                }
            }
            .alert("Rename workspace", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let sp = renaming, !n.isEmpty { run { try await connection.renameSpace(id: sp.id, name: n) } }
                }
            }
            .alert("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    if let sp = deleting { run { try await connection.deleteSpace(id: sp.id) } }
                }
            } message: {
                Text("Its projects move to another workspace. Nothing else is deleted.")
            }
        }
    }

    private func switcher(_ current: WireSpace) -> some View {
        Menu { menu(current) } label: { SpaceProfileLabel(connection: connection, current: current) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("space-switcher")
            .accessibilityLabel("Workspace: \(current.name)")
            .accessibilityValue(SpaceProfileLabel.count(connection.projectCount))
            .accessibilityHint("Switch, make, rename or delete workspaces")
    }

    @ViewBuilder
    private func menu(_ current: WireSpace) -> some View {
        Picker("Workspaces", selection: Binding(get: { current.id }, set: { id in
            guard id != current.id else { return }
            Haptics.tap()
            connection.selectSpace(id)
        })) {
            ForEach(connection.spaces) { sp in
                Label { Text(sp.name) } icon: { Image(uiImage: SpaceMenuIcon.image(sp)) }.tag(sp.id)
            }
        }
        .pickerStyle(.inline)
        Divider()
        Button { name = ""; creating = true } label: { Label("New workspace…", systemImage: "plus") }
        if connection.spaces.count > 1 {
            // Any of them, not only the one on screen.
            Menu {
                ForEach(connection.spaces) { sp in Button("\(sp.name)…") { name = sp.name; renaming = sp } }
            } label: { Label("Rename", systemImage: "pencil") }
            Menu {
                ForEach(connection.spaces) { sp in Button("\(sp.name)…", role: .destructive) { deleting = sp } }
            } label: { Label("Delete", systemImage: "trash") }
        } else {
            Button { name = current.name; renaming = current } label: { Label("Rename “\(current.name)”…", systemImage: "pencil") }
        }
    }
}

/// "Move to Workspace" for a chat or a project: every workspace but the one it is in.
struct MoveToSpaceMenu: View {
    let connection: Connection
    /// The workspace the thing is in now.
    let from: String?
    var run: (@escaping () async throws -> Void) -> Void
    let move: (String) async throws -> Void

    var body: some View {
        let targets = connection.spaces.filter { $0.id != from }
        if connection.spaces.count > 1, !targets.isEmpty {
            Menu {
                ForEach(targets) { sp in
                    Button { run { try await move(sp.id) } } label: { Text(sp.name) }
                }
            } label: {
                Label("Move to Workspace", systemImage: "square.grid.2x2")
            }
        }
    }
}
