#if SHARE_SHEET_TESTS
@testable import SuperAgent
#endif
import SwiftUI

/// Where to send it: the app's own list. The same sections in the same order (ListOutline), the same rows
/// (ListRows, ConductorSidebarRow), the workspace, the folds and what is unread as the app was left (ListLook).
///
/// A tap chooses the place instead of opening it. What cannot be sent to is not listed: splits, repos, routines,
/// branches with no conversation. What the app keeps behind a screen or a hold menu has a button here: a
/// Conductor's agents, and a new chat in a project.
struct PlacePicker: View {
    @Bindable var model: ShareModel
    let done: () -> Void

    @State private var query = ""
    @State private var searching = false
    @State private var hits: [WireSearchHit] = []
    @State private var page: Page?
    @Environment(\.horizontalSizeClass) private var width
    @AppStorage("sidebar.conductorOpen") private var conductorOpen = true
    @AppStorage("sidebar.foldedProjects") private var foldedRaw = ""
    @AppStorage("sidebar.collapsedGroups") private var collapsedRaw = ""
    @AppStorage("sidebar.chatsCollapsed") private var chatsCollapsed = false
    @AppStorage("sidebar.favoritesAll") private var favoritesAll = false

    /// What the app opens on a screen of its own.
    enum Page: Hashable { case chats(WireWorkspace), agents(WireConductorOverview) }

    var body: some View {
        if let connection = model.connection {
            list(connection)
                .navigationTitle(connection.machine.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { if model.machines.count > 1 { ToolbarItem(placement: .principal) { macs(connection) } } }
                .searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always),
                            prompt: "Projects, chats and agents")
                .navigationDestination(item: $page) { p in
                    switch p {
                    case .chats(let ws): ProjectChats(connection: connection, workspace: ws, chosen: model.target?.id, choose: choose)
                    case .agents(let row): AgentsPage(connection: connection, row: row, chosen: model.target?.id, choose: choose)
                    }
                }
                .task(id: connection.machine.id) { await model.refreshList() }
                .task(id: query) { await search(connection) }
        }
    }

    private func choose(_ place: SharePlace) {
        model.choose(place)
        searching = false
        page = nil
        done()
    }

    private func macs(_ connection: Connection) -> some View {
        Menu {
            ForEach(model.machines) { m in
                Button { query = ""; model.show(m) } label: {
                    if m.id == connection.machine.id { Label(m.name, systemImage: "checkmark") } else { Text(m.name) }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "laptopcomputer")
                Text(connection.machine.name).lineLimit(1)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
        }
        .accessibilityLabel("Switch Mac, currently \(connection.machine.name)")
    }

    // MARK: The list, as the sidebar has it

    /// As beside a conversation in the app: one surface, no rules between the rows.
    private var asSidebar: Bool { width == .regular }

    private func list(_ connection: Connection) -> some View {
        List {
            Group {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    conductors(connection)
                    pinned(connection)
                    favorites(connection)
                    chats(connection)
                    projects(connection)
                    ForEach(connection.projectGroups) { g in group(connection, g) }
                } else {
                    found(connection)
                }
            }
            .listRowSeparator(asSidebar ? .hidden : .automatic)
            .listSectionSeparator(asSidebar ? .hidden : .automatic)
        }
        // The folds are stored values, which drop `withAnimation` (as in the app's sidebar).
        .animation(AppMotion.animation(.change), value: [String(conductorOpen), String(chatsCollapsed), foldedRaw, collapsedRaw])
        .listStyle(.plain)
        .listSectionSpacing(.compact)
        // Under a search field the system leaves a hand's width above the first heading; the app's list has none.
        .contentMargins(.top, 0, for: .scrollContent)
        .environment(\.defaultMinListHeaderHeight, 0)
        .environment(\.inSidebar, asSidebar)
        .listRowSeparatorTint(Theme.border)
        .environment(\.defaultMinListRowHeight, asSidebar ? 34 : 44)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .safeAreaInset(edge: .top, spacing: 0) {
            // Searching covers every workspace, so the row leaves meanwhile, as in the app.
            if let space = connection.currentSpace, !searching {
                HStack(spacing: 0) {
                    spaceMenu(connection, space)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 6)
                .background(Theme.panel)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let old = staleWords { StaleLine(words: old) } }
    }

    /// Said only when the Mac will not answer for now: an answer on its way needs no words.
    private var staleWords: String? {
        guard !model.listIsFresh else { return nil }
        switch model.linkState {
        case .offline: return "Your Mac is offline. This is its list from the last time."
        case .noLine, .limit: return "Can't reach your Mac. This is its list from the last time."
        case .online, .connecting, .slow: return nil
        }
    }

    private func spaceMenu(_ connection: Connection, _ current: WireSpace) -> some View {
        Menu {
            Picker("Workspaces", selection: Binding(get: { current.id }, set: { connection.selectSpace($0) })) {
                ForEach(connection.spaces) { sp in
                    Label { Text(sp.name) } icon: { Image(uiImage: SpaceMenuIcon.image(sp)) }.tag(sp.id)
                }
            }
            .pickerStyle(.inline)
        } label: { SpaceProfileLabel(connection: connection, current: current) }
            .buttonStyle(.plain)
            .disabled(connection.spaces.count < 2)
            .accessibilityIdentifier("space-switcher")
            .accessibilityLabel("Workspace: \(current.name)")
    }

    private func isChosen(_ chatId: String?) -> Bool { chatId != nil && model.target?.chatId == chatId }

    @ViewBuilder
    private func conductors(_ connection: Connection) -> some View {
        let rows = connection.conductorSectionRows
        if !rows.isEmpty {
            Section {
                if conductorOpen {
                    ForEach(rows) { c in
                        ConductorSidebarRow(
                            connection: connection, row: c,
                            workspace: connection.visibleTree.flatMap(\.workspaces).first { $0.id == c.workspaceId },
                            selected: isChosen(c.mainChatId),
                            open: { if let main = connection.chats.first(where: { $0.id == c.mainChatId }) { choose(connection.place(of: main)) } },
                            showAgents: { page = .agents(c) })
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 3, leading: SidebarGrid.edge, bottom: 3, trailing: SidebarGrid.edge))
                        .accessibilityHint("Sends to the Conductor")
                        .accessibilityIdentifier("conductor-row")
                    }
                }
            } header: {
                Button { withAnimation(AppMotion.animation(.change)) { conductorOpen.toggle() } } label: { ConductorHeaderLabel(rows: rows, open: conductorOpen) }
                    .buttonStyle(.plain).textCase(nil)
                    .padding(.top, SectionHeaderTuck.top)
                    .accessibilityIdentifier("conductor-header")
            }
        }
    }

    @ViewBuilder
    private func pinned(_ connection: Connection) -> some View {
        let chats = connection.pinnedChats, names = connection.projectNames
        if !chats.isEmpty {
            Section {
                ForEach(chats) { chat in chatRow(connection, chat, project: names[chat.workspaceId]) }
            } header: { SmallCapsHeader(title: "Pinned") }
        }
    }

    @ViewBuilder
    private func favorites(_ connection: Connection) -> some View {
        let favs = connection.favoriteChats, names = connection.projectNames
        if !favs.isEmpty {
            Section {
                ForEach(favoritesAll ? favs : Array(favs.prefix(ListRules.favoritesShown))) { chat in
                    chatRow(connection, chat, project: names[chat.workspaceId])
                }
                if favs.count > ListRules.favoritesShown {
                    Button { favoritesAll.toggle() } label: {
                        Text(favoritesAll ? "Show fewer" : "Show all \(favs.count)").superFont(13).foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.hoverPlain)
                }
            } header: { SmallCapsHeader(title: "Favorites") }
        }
    }

    @ViewBuilder
    private func chats(_ connection: Connection) -> some View {
        let chats = connection.looseChats
        if let computer = connection.computerProject {
            Section {
                if !chatsCollapsed {
                    ForEach(chats.prefix(ListRules.chatsShown)) { chat in chatRow(connection, chat, project: nil, compact: true) }
                    if chats.count > ListRules.chatsShown {
                        Button { page = .chats(computer) } label: {
                            Text("Show all \(chats.count)")
                                .superFont(13).foregroundStyle(Theme.textSecondary)
                                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.hoverPlain)
                        .listRowInsets(.leading, 16)
                        .listRowBackground(ground(false))
                    }
                    if chats.isEmpty {
                        Text("No chats yet.").superFont(13).foregroundStyle(Theme.textTertiary).listRowBackground(ground(false))
                    }
                }
            } header: {
                HStack(spacing: 0) {
                    Button { chatsCollapsed.toggle() } label: { ChatsHeaderLabel(collapsed: chatsCollapsed, count: chats.count) }
                        .buttonStyle(.hoverPlain)
                        .accessibilityLabel(chatsCollapsed ? "Show chats" : "Hide chats")
                    Spacer(minLength: 0)
                    NewChatButton(name: "Chats", strong: true) { choose(connection.newChatPlace(in: computer)) }
                }
                .textCase(nil)
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 4))
            }
        }
    }

    @ViewBuilder
    private func projects(_ connection: Connection) -> some View {
        let all = connection.tabProjects + connection.flatProjects
        if !all.isEmpty {
            Section {
                ForEach(all) { ws in project(connection, ws) }
            } header: {
                ProjectsHeaderLabel().frame(maxWidth: .infinity, alignment: .leading).textCase(nil)
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 4))
            }
        }
    }

    @ViewBuilder
    private func group(_ connection: Connection, _ g: WireGroup) -> some View {
        let shut = Self.set(collapsedRaw).contains(g.id)
        if !g.workspaces.isEmpty {
            Section {
                if !shut { ForEach(g.workspaces) { ws in project(connection, ws) } }
            } header: {
                Button { withAnimation(AppMotion.animation(.change)) { collapsedRaw = Self.toggled(collapsedRaw, g.id) } } label: {
                    GroupHeaderLabel(title: g.name, collapsed: shut)
                }
                .buttonStyle(.hoverPlain).textCase(nil)
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 4))
            }
        }
    }

    /// A project: its row is the conversation in its folder, as in the app; under it the branches and other chats.
    @ViewBuilder
    private func project(_ connection: Connection, _ ws: WireWorkspace) -> some View {
        let under = connection.projectTree(ws)
        // A branch nobody talked in yet has no conversation to send to.
        let branches = under.branches.compactMap { b in
            b.chatId.flatMap { id in under.chats.first { $0.id == id } }.map { (tree: b, chat: $0) }
        }
        let folded = Self.set(foldedRaw).contains(ws.id)
        let hasTree = !branches.isEmpty || !under.loose.isEmpty
        let root = connection.chatOpened(by: ws)
        HStack(spacing: 0) {
            Button {
                if let root { choose(connection.place(of: root)) } else { page = .chats(ws) }
            } label: { ProjectRowLabel(connection: connection, ws: ws, chats: under.chats) }
                .buttonStyle(.hoverPlain)
                .accessibilityIdentifier("share-project-\(ws.name)")
            NewChatButton(name: ws.name) { choose(connection.newChatPlace(in: ws)) }
            if hasTree {
                Button { withAnimation(AppMotion.animation(.change)) { foldedRaw = Self.toggled(foldedRaw, ws.id) } } label: { FoldCaret(folded: folded) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(folded ? "Expand \(ws.name)" : "Collapse \(ws.name)")
            } else {
                Color.clear.frame(width: 32, height: 40).accessibilityHidden(true)
            }
        }
        .listRowBackground(ground(isChosen(root?.id)))
        .listRowInsets(EdgeInsets(top: 0, leading: SidebarGrid.edge, bottom: 0, trailing: SidebarGrid.edge))

        if hasTree, !folded {
            ForEach(branches, id: \.tree.path) { b in
                TreeRow(last: under.loose.isEmpty && b.tree.path == branches.last?.tree.path) {
                    Button { choose(connection.place(of: b.chat)) } label: { BranchRowLabel(connection: connection, chat: b.chat, worktree: b.tree) }
                        .buttonStyle(.hoverPlain)
                        .fontWeight(isChosen(b.chat.id) ? .semibold : nil)
                }
                .id(b.tree.path)
            }
            ForEach(under.loose) { chat in
                TreeRow(last: chat.id == under.loose.last?.id) {
                    Button { choose(connection.place(of: chat)) } label: { ChatTreeLabel(connection: connection, chat: chat, open: isChosen(chat.id)) }
                        .buttonStyle(.hoverPlain)
                }
            }
        }
    }

    private func chatRow(_ connection: Connection, _ chat: WireChat, project: String?, compact: Bool = false) -> some View {
        Button { choose(connection.place(of: chat)) } label: { SidebarChatLabel(connection: connection, chat: chat, project: project, compact: compact) }
            .buttonStyle(.hoverPlain)
            .listRowInsets(.leading, SidebarGrid.edge)
            .listRowBackground(ground(isChosen(chat.id)))
            .accessibilityIdentifier("share-chat")
    }

    @ViewBuilder
    private func ground(_ selected: Bool) -> some View {
        if asSidebar {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.hover : Color.clear)
                .padding(.horizontal, 8).padding(.vertical, 1)
        } else {
            selected ? Theme.hover : Theme.card
        }
    }

    private static func set(_ raw: String) -> Set<String> { Set(raw.split(separator: "\u{1}").map(String.init)) }
    private static func toggled(_ raw: String, _ id: String) -> String {
        set(raw).symmetricDifference([id]).joined(separator: "\u{1}")
    }

    // MARK: Search

    /// Names at once, from what the phone knows; what was said in the chats when the Mac answers.
    private func search(_ connection: Connection) async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { hits = []; return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, connection.canAsk, let r = try? await connection.searchChats(q), !Task.isCancelled else { return }
        hits = r
    }

    @ViewBuilder
    private func found(_ connection: Connection) -> some View {
        let f = connection.places(matching: query)
        let names = Dictionary(connection.tree.flatMap(\.workspaces).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let listed = Set((f.chats + f.agents).map(\.id) + f.conductors.compactMap(\.chatId))
        let said = hits.filter { !listed.contains($0.chatId) }
        if f.conductors.isEmpty, f.projects.isEmpty, f.chats.isEmpty, f.agents.isEmpty, said.isEmpty {
            ContentUnavailableView.search(text: query).listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        if !f.conductors.isEmpty {
            Section {
                ForEach(f.conductors) { p in
                    PlaceRow(title: p.title, detail: nil, chosen: p.id == model.target?.id) {
                        ProjectTileView(connection: connection, workspace: names[p.workspaceId], size: 24)
                    } choose: { choose(p) }
                        .listRowBackground(ground(false))
                }
            } header: { SmallCapsHeader(title: "Conductor") }
        }
        if !f.projects.isEmpty {
            Section { ForEach(f.projects) { ws in project(connection, ws) } } header: { SmallCapsHeader(title: "Projects") }
        }
        foundChats(connection, "Chats", f.chats, names)
        foundChats(connection, "Agents", f.agents, names)
        if !said.isEmpty {
            Section {
                ForEach(said) { hit in
                    if let chat = connection.chats.first(where: { $0.id == hit.chatId }) {
                        PlaceRow(title: chat.isConductorMain ? connection.place(of: chat).words : hit.title ?? "New chat", detail: hit.snippet, chosen: isChosen(chat.id)) {
                            glyph(connection, names[hit.workspaceId])
                        } choose: { choose(connection.place(of: chat)) }
                            .listRowBackground(ground(false))
                    }
                }
            } header: { SmallCapsHeader(title: "What was said") }
        }
    }

    @ViewBuilder
    private func foundChats(_ connection: Connection, _ title: String, _ chats: [WireChat], _ names: [String: WireWorkspace]) -> some View {
        if !chats.isEmpty {
            Section {
                ForEach(chats.prefix(30)) { chat in
                    PlaceRow(title: chat.displayTitle, detail: connection.place(of: chat).project, chosen: isChosen(chat.id)) {
                        glyph(connection, names[chat.workspaceId])
                    } choose: { choose(connection.place(of: chat)) }
                        .listRowBackground(ground(false))
                }
            } header: { SmallCapsHeader(title: title) }
        }
    }

    @ViewBuilder
    private func glyph(_ connection: Connection, _ ws: WireWorkspace?) -> some View {
        if let ws, !ws.isComputer { ProjectGlyph(connection: connection, workspace: ws) } else {
            Image(systemName: "bubble.left").superFont(13).foregroundStyle(Theme.textSecondary)
        }
    }
}

/// The compose glyph of the app's Chats heading; quieter on a project's row.
private struct NewChatButton: View {
    let name: String
    var strong = false
    let run: () -> Void

    var body: some View {
        Button(action: run) {
            Image(systemName: "square.and.pencil").superFont(strong ? 15 : 13, weight: strong ? .medium : .regular)
                .foregroundStyle(strong ? Theme.textSecondary : Theme.textTertiary)
                .frame(width: strong ? 44 : 40, height: strong ? 36 : 40).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("New chat in \(name)")
    }
}

/// A row of the search and of the agents' page: a picture, a name, and the project or the words found.
private struct PlaceRow<Picture: View>: View {
    let title: String
    let detail: String?
    let chosen: Bool
    @ViewBuilder let picture: () -> Picture
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 10) {
                picture().frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if let detail, !detail.isEmpty { Text(detail).superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if chosen { Image(systemName: "checkmark").superFont(14, weight: .semibold).foregroundStyle(Theme.textPrimary) }
            }
            .frame(minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .accessibilityIdentifier("share-place")
    }
}

/// A project's conversations, or all of Chats: the screen the app's list opens for them.
private struct ProjectChats: View {
    let connection: Connection
    let workspace: WireWorkspace
    let chosen: String?
    let choose: (SharePlace) -> Void

    var body: some View {
        let chats = connection.visibleChats.filter { $0.workspaceId == workspace.id && $0.conductor == nil }.sorted {
            $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned
        }
        List {
            Button { choose(connection.newChatPlace(in: workspace)) } label: {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.pencil").superFont(14).foregroundStyle(Theme.textSecondary).frame(width: 22)
                    Text("New chat").superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                }
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .listRowBackground(Theme.card)
            ForEach(chats) { chat in
                let place = connection.place(of: chat)
                Button { choose(place) } label: { SidebarChatLabel(connection: connection, chat: chat, project: nil, compact: true) }
                    .buttonStyle(.hoverPlain)
                    .listRowBackground(place.id == chosen ? Theme.hover : Theme.card)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle(connection.newChatPlace(in: workspace).project ?? "Chats")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A Conductor's agents, in the groups the app's Agents list has.
private struct AgentsPage: View {
    let connection: Connection
    let row: WireConductorOverview
    let chosen: String?
    let choose: (SharePlace) -> Void

    var body: some View {
        // As the Mac last said, also when its answer comes while this is open.
        let now = connection.conductorSectionRows.first { $0.workspaceId == row.workspaceId } ?? row
        let groups = connection.agentGroups(of: now)
        List {
            ForEach(groups, id: \.title) { g in
                Section {
                    ForEach(g.agents) { a in
                        if let chat = connection.chats.first(where: { $0.id == a.chatId }) {
                            PlaceRow(title: a.title, detail: a.key ?? a.ticket.map { "#\($0)" }, chosen: connection.place(of: chat).id == chosen) {
                                AgentTile(topic: a.topic)
                            } choose: { choose(connection.place(of: chat)) }
                                .listRowBackground(Theme.card)
                        }
                    }
                } header: { SmallCapsHeader(title: g.title) }
            }
        }
        .listStyle(.plain)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .overlay { if groups.isEmpty { ContentUnavailableView("No agents", systemImage: "square.stack.3d.up") } }
        .navigationTitle("\(row.name) agents")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StaleLine: View {
    let words: String
    var body: some View {
        Text(words).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.vertical, 10)
            .background(.bar)
            .accessibilityIdentifier("share-list-old")
    }
}
