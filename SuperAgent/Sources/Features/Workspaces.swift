import SwiftUI

/// The Mac's workspaces ("Spaces": work, hobby…) on the phone: a switcher at the foot of the sidebar, just
/// above usage (as on the Mac), and
/// everything below it — projects, chats, Favorites — is the selected workspace's only, as on the Mac.
/// What it wears (WorkspaceSwitcher.tsx): the picture most of its projects share, else letters on a colour.

/// A workspace's round picture, like a profile: its projects' shared logo, else letters on a colour;
/// Default is the Superagent app icon (the Mac sends it; an older Mac sends a plain grey circle, drawn
/// here as the same icon from the app's own assets).
struct SpaceBadge: View {
    let icon: WireSpace.Icon
    var name: String = ""
    var size: CGFloat = 22
    /// The Default workspace: the app icon whatever an older Mac sends instead of a picture.
    var isDefault = false

    var body: some View {
        Group {
            switch icon.kind {
            case "image":
                if let uri = icon.dataUri, let img = decodeDataURI(uri) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else { letters(on: Theme.textTertiary) }
            case "letters":
                letters(on: Color(spaceHex: icon.color ?? "#6f6e77"))
            default:
                if isDefault { Image("SuperagentMark").resizable().scaledToFill() } else {
                letters(on: Theme.textTertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var text: String {
        if let t = icon.text, !t.isEmpty { return t }
        return name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
    }

    private func letters(on fill: Color) -> some View {
        ZStack {
            fill
            Text(text).font(.system(size: size * (text.count > 1 ? 0.4 : 0.48), weight: .bold))
                .foregroundStyle(icon.kind == "letters" ? Color.white : Theme.panel)
                .minimumScaleFactor(0.6).lineLimit(1)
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

/// The row at the foot of the sidebar, above usage: every workspace as a circle (one tap switches, the one on screen
/// ringed), then its name, which opens the menu to switch, make, rename or delete. A long press on a
/// circle renames or deletes that one.
struct SpaceSwitcherRow: View {
    let connection: Connection
    /// Said when the Mac refuses (the last workspace stays).
    var run: (@escaping () async throws -> Void) -> Void
    @State private var creating = false
    @State private var renaming: WireSpace?
    @State private var deleting: WireSpace?
    @State private var name = ""

    private static let avatar: CGFloat = 30
    private static let step: CGFloat = 40   // a circle, its ring and the gap

    var body: some View {
        if let current = connection.currentSpace {
            HStack(spacing: 8) {
                avatars(current)
                Menu { menu(current) } label: {
                    HStack(spacing: 6) {
                        Text(current.name).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").superFont(10, weight: .semibold).foregroundStyle(Theme.textTertiary)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .layoutPriority(1)
                .frame(minWidth: 72)
                .accessibilityIdentifier("space-switcher")
                .accessibilityLabel("Workspace: \(current.name)")
                .accessibilityHint("Switch, make, rename or delete workspaces")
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

    /// The circles, in the Mac's order. More than fit scroll sideways, the current one kept in view.
    private func avatars(_ current: WireSpace) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Self.step - Self.avatar - 8) {
                    ForEach(connection.spaces) { sp in avatar(sp, on: sp.id == current.id).id(sp.id) }
                }
                .padding(.horizontal, 2).padding(.vertical, 4)
            }
            .frame(maxWidth: CGFloat(min(connection.spaces.count, 5)) * Self.step + 2)
            // More than fit: the row's ends fade instead of cutting a circle off.
            .mask {
                if connection.spaces.count > 5 {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                           .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                } else { Color.black }
            }
            .onAppear { proxy.scrollTo(current.id, anchor: .center) }
            .onChange(of: current.id) { _, id in withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Workspaces")
    }

    private func avatar(_ sp: WireSpace, on: Bool) -> some View {
        Button {
            guard !on else { return }
            Haptics.tap()
            connection.selectSpace(sp.id)
        } label: {
            SpaceBadge(icon: sp.icon, name: sp.name, size: Self.avatar, isDefault: sp.id == "default")
                .opacity(on ? 1 : 0.72)
                // The app icon is dark on a dark sidebar: a hairline keeps its edge.
                .overlay(Circle().stroke(sp.id == "default" && !on ? Theme.border : .clear, lineWidth: 1))
                .overlay(Circle().stroke(on ? Theme.textPrimary : .clear, lineWidth: 2).padding(-3))
                .frame(width: Self.avatar + 8, height: Self.avatar + 8)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { name = sp.name; renaming = sp } label: { Label("Rename “\(sp.name)”…", systemImage: "pencil") }
            if connection.spaces.count > 1 {
                Button(role: .destructive) { deleting = sp } label: { Label("Delete “\(sp.name)”…", systemImage: "trash") }
            }
        }
        .accessibilityLabel(sp.name)
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
        .accessibilityHint(on ? "Current workspace" : "Switches to this workspace")
        .accessibilityIdentifier("space-avatar-\(sp.id)")
    }

    @ViewBuilder
    private func menu(_ current: WireSpace) -> some View {
        ForEach(connection.spaces) { sp in
            Button { connection.selectSpace(sp.id) } label: {
                if sp.id == current.id { Label(sp.name, systemImage: "checkmark") } else { Text(sp.name) }
            }
        }
        Divider()
        Button { name = ""; creating = true } label: { Label("New workspace…", systemImage: "plus") }
        Button { name = current.name; renaming = current } label: { Label("Rename “\(current.name)”…", systemImage: "pencil") }
        if connection.spaces.count > 1 {
            Button(role: .destructive) { deleting = current } label: { Label("Delete “\(current.name)”…", systemImage: "trash") }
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
