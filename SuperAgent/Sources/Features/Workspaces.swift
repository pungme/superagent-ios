import SwiftUI

/// The Mac's workspaces ("Spaces": work, hobby…) on the phone: a switcher at the top left of the sidebar,
/// like a profile (as on the Mac, 2026-12-22), and
/// everything below it — projects, chats, Favorites — is the selected workspace's only, as on the Mac.
/// What it wears (WorkspaceSwitcher.tsx): the picture most of its projects share, else letters on a colour.

/// A workspace's round picture, like a profile: its projects' shared logo, else letters on a colour;
/// Default is this phone's own app icon, as chosen in Settings, whatever the Mac sends for it.
struct SpaceBadge: View {
    let icon: WireSpace.Icon
    var name: String = ""
    var size: CGFloat = 22
    /// The Default workspace: the app icon this phone wears.
    var isDefault = false

    var body: some View {
        Group {
            if isDefault { AppIconFace(colour: AppIcon.shared.colour, size: size) } else {
                switch icon.kind {
                case "image":
                    if let uri = icon.dataUri, let img = decodeDataURI(uri) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else { letters(on: Theme.textTertiary) }
                case "letters":
                    letters(on: Color(spaceHex: icon.color ?? "#6f6e77"))
                default:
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

/// The workspace on screen at the top left of the sidebar, like a profile ("top left or something that
/// feels like its a profile view"): its picture, its name and how many projects it holds. A tap opens the
/// menu to switch, make, rename or delete.
struct SpaceSwitcherRow: View {
    let connection: Connection
    /// Said when the Mac refuses (the last workspace stays).
    var run: (@escaping () async throws -> Void) -> Void
    @ScaledMetric(relativeTo: .body) private var badge: CGFloat = 36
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
        Menu { menu(current) } label: { profile(current) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("space-switcher")
            .accessibilityLabel("Workspace: \(current.name)")
            .accessibilityValue(Self.count(projects))
            .accessibilityHint("Switch, make, rename or delete workspaces")
    }

    private func profile(_ current: WireSpace) -> some View {
        HStack(spacing: 11) {
            SpaceBadge(icon: current.icon, name: current.name, size: min(badge, 52), isDefault: current.id == "default")
                // The app icon is dark on a dark sidebar: a hairline keeps its edge.
                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(current.name).superFont(18, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        .lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down").superFont(11, weight: .semibold).foregroundStyle(Theme.textTertiary)
                }
                Text(Self.count(projects)).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
        }
        .padding(.trailing, 10)
        .frame(minWidth: 140, minHeight: 48, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// The folders of the workspace on screen, as the Mac counts them (no browser tabs, not the Computer row).
    private var projects: Int {
        connection.visibleTree.filter { $0.id != "computer" }.flatMap(\.workspaces).filter { !$0.isBrowser }.count
    }

    static func count(_ n: Int) -> String {
        n == 0 ? "No projects yet" : "\(n) \(n == 1 ? "project" : "projects")"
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

/// A workspace's round picture for the system menu, which draws images only. Kept, since the menu is
/// rebuilt with every change of the connection.
@MainActor
enum SpaceMenuIcon {
    private static var kept: [String: UIImage] = [:]

    static func image(_ sp: WireSpace) -> UIImage {
        let i = sp.icon
        let mine = sp.id == "default" ? AppIcon.shared.colour.rawValue : ""
        let key = [mine, sp.id, sp.name, i.kind, i.text ?? "", i.color ?? "", String((i.dataUri ?? "").hashValue)].joined(separator: "\u{1}")
        if let k = kept[key] { return k }
        let r = ImageRenderer(content: SpaceBadge(icon: i, name: sp.name, size: 26, isDefault: sp.id == "default")
            .overlay(Circle().strokeBorder(Color.gray.opacity(0.35), lineWidth: 0.5)))
        r.scale = 3
        guard let img = r.uiImage?.withRenderingMode(.alwaysOriginal) else { return UIImage() }
        if kept.count > 60 { kept.removeAll() }
        kept[key] = img
        return img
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
