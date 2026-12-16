import SwiftUI

/// The Mac's workspaces ("Spaces": work, hobby…) on the phone: a switcher at the top of the sidebar, and
/// everything below it — projects, chats, Favorites — is the selected workspace's only, as on the Mac.
/// What it wears (WorkspaceSwitcher.tsx): the picture most of its projects share, else letters on a colour.

struct SpaceBadge: View {
    let icon: WireSpace.Icon
    var size: CGFloat = 22

    var body: some View {
        Group {
            switch icon.kind {
            case "image":
                if let uri = icon.dataUri, let img = decodeDataURI(uri) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else { neutral }
            case "letters":
                ZStack {
                    Color(spaceHex: icon.color ?? "#6f6e77")
                    Text(icon.text ?? "?").font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(.white)
                }
            default:
                neutral
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
        .accessibilityHidden(true)
    }

    private var neutral: some View {
        ZStack {
            Theme.hover
            Image(systemName: "square.grid.2x2").font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(Theme.textSecondary)
        }
    }
}

extension Color {
    init(spaceHex: String) {
        var s = spaceHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0x6f6e77
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// The row at the top of the sidebar: the workspace on screen, and a menu to switch, make, rename or delete.
struct SpaceSwitcherRow: View {
    let connection: Connection
    /// Said when the Mac refuses (the last workspace stays).
    var run: (@escaping () async throws -> Void) -> Void
    @State private var creating = false
    @State private var renaming = false
    @State private var deleting = false
    @State private var name = ""

    var body: some View {
        if let current = connection.currentSpace {
            Menu {
                ForEach(connection.spaces) { sp in
                    Button { connection.selectSpace(sp.id) } label: {
                        if sp.id == current.id { Label(sp.name, systemImage: "checkmark") } else { Text(sp.name) }
                    }
                }
                Divider()
                Button { name = ""; creating = true } label: { Label("New workspace…", systemImage: "plus") }
                Button { name = current.name; renaming = true } label: { Label("Rename “\(current.name)”…", systemImage: "pencil") }
                if connection.spaces.count > 1 {
                    Button(role: .destructive) { deleting = true } label: { Label("Delete “\(current.name)”…", systemImage: "trash") }
                }
            } label: {
                HStack(spacing: 10) {
                    SpaceBadge(icon: current.icon, size: 24)
                    Text(current.name).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").superFont(10, weight: .semibold).foregroundStyle(Theme.textTertiary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .disabled(connection.state != .connected && connection.spaces.count < 2)
            .accessibilityIdentifier("space-switcher")
            .accessibilityLabel("Workspace: \(current.name)")
            .alert("New workspace", isPresented: $creating) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    run { _ = try await connection.createSpace(name: n.isEmpty ? "New workspace" : n) }
                }
            }
            .alert("Rename workspace", isPresented: $renaming) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !n.isEmpty { run { try await connection.renameSpace(id: current.id, name: n) } }
                }
            }
            .alert("Delete “\(current.name)”?", isPresented: $deleting) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) { run { try await connection.deleteSpace(id: current.id) } }
            } message: {
                Text("Its projects move to another workspace. Nothing else is deleted.")
            }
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

extension Connection {
    /// The workspace a conversation is in: its project's, or its own for a Computer-row chat.
    func spaceOf(_ chat: WireChat) -> String? {
        if chat.workspaceId == "__desktop_chat__" { return chat.spaceId ?? spaces.first?.id }
        return tree.flatMap(\.workspaces).first { $0.id == chat.workspaceId }?.spaceId
    }

    /// Favorites of the workspace on screen, newest first, pinned ones left to Pinned (the Mac's list).
    var favoriteChats: [WireChat] {
        visibleChats
            .filter { $0.isFavorite && !$0.isPinned && $0.conductor == nil }
            .sorted { ($0.favoriteAt ?? 0) != ($1.favoriteAt ?? 0) ? ($0.favoriteAt ?? 0) > ($1.favoriteAt ?? 0) : ($0.title ?? "") < ($1.title ?? "") }
    }
}
