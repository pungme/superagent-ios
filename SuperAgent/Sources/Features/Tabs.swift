import SwiftUI

/// The Chat tab: the Computer's conversation list. A tab is a destination,
/// not a particular session; tapping a row pushes that session and Back comes
/// here again.
struct ComputerChatsTab: View {
    let connection: Connection
    @Binding var path: NavigationPath
    @Environment(\.openConductorAgent) private var openConductorAgent

    private var computer: WireWorkspace? {
        connection.visibleTree.first { $0.id == "computer" }?.workspaces.first
    }
    var body: some View {
        Group {
            if let computer {
                ChatsListView(connection: connection, workspace: computer) { chat in
                    if chat.conductor != nil, let openConductorAgent { openConductorAgent(chat) } else { path.append(chat) }
                }
            } else {
                ContentUnavailableView("No Mac yet", systemImage: "desktopcomputer",
                                       description: Text("Connect to your Mac and its Computer conversation appears here."))
                    .background(Theme.panel)
            }
        }
    }
}

/// The Search tab: every conversation on the Mac, from one field. The sidebar
/// used to hold this in its navigation-bar drawer; a tab gives it a permanent
/// home and the drawer's quirks go with it.
struct SearchTabView: View {
    let connection: Connection
    @Binding var path: NavigationPath
    /// The palette's own doors, as ⌘K has them: the project you are in (for
    /// "New chat"), a project, a new chat, Settings.
    var current: WireWorkspace? = nil
    var openProject: (WireWorkspace) -> Void = { _ in }
    var newChat: (WireWorkspace, String) -> Void = { _, _ in }
    var openSettings: () -> Void = {}
    @Environment(AppState.self) private var app
    @Environment(\.openConductorAgent) private var openConductorAgent

    @State private var query = ""
    @State private var hits: [WireSearchHit] = []
    @State private var conductors: [WireConductorOverview] = []

    var body: some View {
        List {
            // Like ⌘K: recent conversations and actions before you type, then
            // chats, projects and actions that match, then what was said.
            ForEach(items) { item in
                if items.first(where: { $0.section == item.section })?.id == item.id {
                    SmallCapsHeader(title: item.section.rawValue)
                        .listRowBackground(Theme.panel).listRowSeparator(.hidden)
                }
                paletteRow(item)
                    .listRowBackground(Theme.card)
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                if items.isEmpty && hits.isEmpty {
                    Text("Nothing matches").foregroundStyle(.secondary)
                        .listRowBackground(Theme.panel)
                }
                if !hits.isEmpty {
                    SmallCapsHeader(title: "What was said")
                        .listRowBackground(Theme.panel).listRowSeparator(.hidden)
                }
            }
            ForEach(hits) { hit in
                Button { open(hit) } label: {
                    HStack(alignment: .top, spacing: 10) {
                    SearchHitGlyph(connection: connection, workspaceId: hit.workspaceId).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(hit.title ?? "New chat").superFont(13.5, weight: .medium)
                                .foregroundStyle(Theme.textPrimary).lineLimit(1)
                            Spacer()
                            Text(Date(timeIntervalSince1970: hit.ts / 1000), format: .relative(presentation: .named))
                                .superFont(11).foregroundStyle(Theme.textTertiary)
                        }
                        Text(hit.snippet).superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(2)
                    }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.hoverPlain)
                .listRowBackground(Theme.card)
            }
        }
        .listStyle(.plain)
        .listRowSeparatorTint(Theme.border)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Search")
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Go to a chat or project, or search what was said")
        .task(id: connection.currentSpaceId) { conductors = await connection.conductorOverview().filter { $0.total > 0 || $0.needsYou > 0 } }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            hits = (try? await connection.searchChats(q)) ?? []
        }
    }

    private var items: [CommandPaletteModel.Item] {
        CommandPaletteModel.items(
            query: query,
            chats: connection.visibleChats,
            workspaces: connection.visibleTree.flatMap(\.workspaces),
            current: current,
            conductors: conductors,
            allChats: connection.chats,
            draftFallback: false)
    }

    private func paletteRow(_ item: CommandPaletteModel.Item) -> some View {
        Button {
            switch item.action {
            case let .chat(chat): push(chat)
            case let .project(ws): openProject(ws)
            case let .newChat(ws): newChat(ws, "")
            case let .newDraft(ws, draft): newChat(ws, draft)
            case .settings: openSettings()
            case let .ask(main, text):
                connection.sendMessage(chatId: main.id, text: text)
                query = ""
                push(main)
            case let .act(a): connection.act(a)
            }
        } label: {
            HStack(spacing: 10) {
                Group {
                    if let ws = item.workspace {
                        ProjectGlyph(connection: connection, workspace: ws)
                    } else {
                        Image(systemName: item.systemImage).superFont(14).foregroundStyle(Theme.textSecondary)
                            .frame(width: 19, height: 19)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).superFont(14, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    if let sub = item.subtitle {
                        Text(sub).superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .accessibilityIdentifier("palette-row")
    }

    /// A conversation from the results; an agent with its agents list under it.
    private func push(_ chat: WireChat) {
        if chat.conductor != nil, let openConductorAgent { openConductorAgent(chat) } else { path.append(chat) }
    }

    private func open(_ hit: WireSearchHit) {
        if let chat = connection.visibleChats.first(where: { $0.id == hit.chatId }) {
            push(chat)
        } else {
            // A chat the list has not caught up to yet: let the pending-open
            // path fetch and route it, same as a tapped notification.
            app.openChatId = hit.chatId
        }
    }
}

/// The Today tab: the day on one screen, as on the Mac. What needs you first,
/// then the calendar, every project's open to-dos, the agents at work, and the
/// recent conversations (what the Activity tab listed).
struct TodayTab: View {
    let connection: Connection
    @Binding var path: NavigationPath
    @Environment(\.openConductorAgent) private var openConductorAgent

    @State private var today: WireToday?
    @State private var error: String?
    @State private var handing: String?
    @State private var draft = ""
    @State private var asking = false
    /// Every project's Conductor with its agents, as the agents list reads them.
    @State private var projects: [TodayAgents.Project] = []
    @State private var allMoving = false
    @State private var allLanded = false
    /// The width this screen really has (an iPad's pane, a phone, Split View), not the device's size class.
    @State private var paneWidth: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Grows with the text beside it, as the Projects cards' tile does.
    @ScaledMetric(relativeTo: .body) private var chipTile: CGFloat = 28
    private var twoColumns: Bool { paneWidth >= 760 }
    /// The whole calendar, and an event of today opened to change (package E).
    @State private var showCalendar = false
    @State private var editing: EventDraft?

    private static func ymd(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    private static func hhmm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }

    private var workspaces: [WireWorkspace] { connection.visibleTree.flatMap(\.workspaces) }
    private func name(_ id: String) -> String { workspaces.first { $0.id == id }?.name ?? "Chats" }
    private var agents: TodayAgents { TodayAgents.build(projects, now: Date()) }
    /// Chats outside every Conductor (a Main and its agents are shown as agents, not as chats).
    private var ownIds: Set<String> {
        Set(projects.flatMap { p in [p.mainChatId] + p.sessions.map(\.chatId) })
    }
    private var working: [WireChat] { connection.visibleChats.filter { $0.live && !ownIds.contains($0.id) } }
    private var recent: [WireChat] {
        connection.visibleChats.filter { !$0.live && !ownIds.contains($0.id) }.sorted { $0.updatedAt > $1.updatedAt }.prefix(12).map { $0 }
    }
    private static let few = 6

    var body: some View {
        let now = Date()
        let nowMin = Calendar.current.component(.hour, from: now) * 60 + Calendar.current.component(.minute, from: now)
        // Built once: the sections and the row motion read the same lists.
        let t = agents, working = working, recent = recent
        Group {
            if twoColumns {
                // A wide pane: the agents on the left, the day on the right, each its own scroll.
                HStack(alignment: .top, spacing: 0) {
                    page(agentIds(t, working)) { agentSections(t, working: working) }
                    Divider()
                    page(dayIds(recent)) { daySections(nowMin: nowMin, recent: recent) }
                        .frame(width: 380)
                }
            } else {
                page(agentIds(t, working) + dayIds(recent)) {
                    agentSections(t, working: working)
                    daySections(nowMin: nowMin, recent: recent)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { paneWidth = $1 }
        .background(Theme.panel)
        .navigationTitle("Today")
        // The bar of Chats, a project's files and the agents: a small title with one line under it.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                PanelTitle(title: "Today", subtitle: now.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            }
            // At the top too: with many agents moving, the day's own events are far down.
            if connection.macSettingsLevel >= 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showCalendar = true } label: { Label("Calendar", systemImage: "calendar") }.accessibilityIdentifier("today-calendar")
                }
            }
            // The battery with no glass of its own, as in the Projects bar (see SidebarView for the `#if`).
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) { MacBatteryBadge(battery: connection.battery).fixedSize() }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) { MacBatteryBadge(battery: connection.battery).fixedSize() }
            }
            #else
            ToolbarItem(placement: .topBarLeading) { MacBatteryBadge(battery: connection.battery).fixedSize() }
            #endif
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AskComposer(connection: connection, prompt: "Ask about your day…", text: $draft,
                        canSend: !draft.trimmingCharacters(in: .whitespaces).isEmpty && !asking && connection.state == .connected,
                        identifier: "today-ask", send: ask)
        }
        .refreshable { await load() }
        .navigationDestination(isPresented: $showCalendar) { CalendarView(connection: connection) }
        .onChange(of: showCalendar) { if !showCalendar { Task { await load() } } }
        .sheet(item: $editing) { d in EventEditor(connection: connection, draft: d) { _ in Task { await load() } } }
        .task(id: "\(connection.state == .connected)|\(connection.currentSpaceId ?? "")") {
            // A workspace switch reloads at once. Kept fresh while the tab is on screen: the Mac's lists change under it.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// The rows on the page, section by section, in order. Not those behind "Show all": they move nothing you see.
    private func agentIds(_ t: TodayAgents, _ working: [WireChat]) -> [String] {
        t.needsYou.map { "n" + $0.id } + t.ready.map { "r" + $0.id } + t.moving.prefix(allMoving ? .max : Self.few).map { "m" + $0.id }
            + working.map { "w" + $0.id } + t.landed.prefix(allLanded ? .max : Self.few).map { "l" + $0.id }
    }
    private func dayIds(_ recent: [WireChat]) -> [String] {
        (today?.events ?? []).map { "e\($0.id)" } + (today?.cards ?? []).map { "c\($0.id)" } + recent.map { "h" + $0.id }
    }

    /// A list as Projects and Chats have it: rows on the panel, quiet rules, small headings close to what they head.
    private func page(_ rowIds: [String], @ViewBuilder _ rows: () -> some View) -> some View {
        List { rows().listRowSeparatorTint(Theme.border) }
            .listStyle(.plain)
            // Agents and chats that arrive, land or move to another section. Loading, and another workspace, are not that.
            .motionRows(rowIds, scope: "\(connection.currentSpaceId ?? "")|\(today != nil)|\(projects.isEmpty)")
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListHeaderHeight, 0)
            .environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
    }

    /// The Projects list's margins; its cards stand 3 pt apart. Everything listed on this page is one of those cards:
    /// a flat row's white ran from edge to edge between them.
    private static let cardInsets = EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 12)

    /// The margins inside a card.
    private func inCard<V: View>(_ content: V) -> some View {
        content.boundedWidth().padding(.leading, 11).padding(.trailing, 10).padding(.vertical, 10)
    }

    /// A card in the list: no row behind it, no line under it.
    private func cardRow<V: View>(_ card: V) -> some View {
        card.listRowInsets(Self.cardInsets).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }

    private func heading(_ title: String, count: Int = 0, tint: Color? = nil) -> some View {
        SmallCapsHeader(title: title, count: count, tint: tint)
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 12))
    }

    /// "Nothing here" in a section, as the agents list and Chats say it.
    private func quiet(_ words: String) -> some View {
        Text(words).superFont(13).foregroundStyle(Theme.textTertiary)
            .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 6, trailing: 12))
            .listRowSeparator(.hidden).listRowBackground(Color.clear)
    }

    private func showAll(_ all: Binding<Bool>, _ n: Int) -> some View {
        Button { all.wrappedValue.toggle() } label: {
            Text(all.wrappedValue ? "Show fewer" : "Show all \(n)")
                .superFont(13).foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .listRowInsets(Self.cardInsets).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }

    // MARK: The agents, in the Conductor's model

    /// Needs you, Ready to check, Moving, Landed today, from every project's Conductor; a strip of the
    /// Conductors opens Main, every row opens that agent.
    @ViewBuilder
    private func agentSections(_ t: TodayAgents, working: [WireChat]) -> some View {
        let strip = TodayAgents.perProject(t.needsYou), ready = TodayAgents.perProject(t.ready), moving = TodayAgents.perProject(t.moving)
        let active = projects.filter { (strip[$0.workspaceId] ?? 0) + (ready[$0.workspaceId] ?? 0) + (moving[$0.workspaceId] ?? 0) > 0 }
        if !t.headline.isEmpty || !active.isEmpty {
            Section {
                if !t.headline.isEmpty { headline(t.headlineParts) }
                if !active.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(active, id: \.workspaceId) { p in
                                conductorChip(p, need: strip[p.workspaceId] ?? 0, ready: ready[p.workspaceId] ?? 0, moving: moving[p.workspaceId] ?? 0)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    // The cards scroll out under the page's edges; at rest they start where everything else does.
                    .contentMargins(.leading, 16, for: .scrollContent).contentMargins(.trailing, 24, for: .scrollContent)
                    // They fade at the ends: beside a Duo's status column the row stops short of the screen's edge, and a
                    // card was sliced off in the open.
                    .mask {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24)
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .accessibilityIdentifier("today-conductors")
                }
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listSectionSeparator(.hidden)
        }
        Section {
            if t.needsYou.isEmpty {
                quiet(projects.isEmpty && working.isEmpty ? "Nothing needs you." : "Nothing needs you right now.")
            }
            ForEach(t.needsYou) { a in agentRow(a, line: a.session.attentionLine) }
        } header: { heading("Needs you", count: t.needsYou.count, tint: t.needsYou.isEmpty ? nil : CD.needsYou) }
        .listSectionSeparator(.hidden)
        .accessibilityIdentifier("today-needs-you")
        if !t.ready.isEmpty {
            Section {
                ForEach(t.ready) { a in agentRow(a, line: a.session.standingLine) }
            } header: { heading("Ready to check", count: t.ready.count) }
            .listSectionSeparator(.hidden)
        }
        Section {
            ForEach(allMoving ? t.moving : Array(t.moving.prefix(Self.few))) { a in agentRow(a, line: a.session.standingLine) }
            ForEach(working) { c in chatRow(c) }
            // Last, so it closes the section, and with the heading's number.
            if t.moving.count > Self.few { showAll($allMoving, t.moving.count + working.count) }
            if t.moving.isEmpty && working.isEmpty {
                quiet(t.needsYou.isEmpty && t.ready.isEmpty ? "All quiet: no agent is running." : "No agent is running or waiting.")
            }
        } header: { heading("Moving", count: t.moving.count + working.count) }
        .listSectionSeparator(.hidden)
        .accessibilityIdentifier("today-moving")
        if !t.landed.isEmpty {
            Section {
                ForEach(allLanded ? t.landed : Array(t.landed.prefix(Self.few))) { a in agentRow(a, line: a.session.standingLine, landed: true) }
                if t.landed.count > Self.few { showAll($allLanded, t.landed.count) }
            } header: { heading("Landed today", count: t.landed.count) }
            .listSectionSeparator(.hidden)
            .accessibilityIdentifier("today-landed")
        }
    }

    /// The day in one line, as a project's card says its own: as many counts as fit whole (each heading below has its
    /// number too). With very large text it wraps instead.
    private func headline(_ parts: [String]) -> some View {
        let whole = parts.joined(separator: " · ")
        return Group {
            if typeSize.isAccessibilitySize {
                Text(whole)
            } else {
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(stride(from: parts.count, through: 1, by: -1)), id: \.self) { n in
                        Text(parts.prefix(n).joined(separator: " · ")).lineLimit(1).fixedSize(horizontal: n > 1, vertical: false)
                    }
                }
            }
        }
        .superFont(12.5).monospacedDigit().foregroundStyle(Theme.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(whole)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("today-headline")
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 12))
    }

    private func conductorChip(_ p: TodayAgents.Project, need: Int, ready: Int, moving: Int) -> some View {
        let bits = [need > 0 ? "\(need) \(need == 1 ? "needs" : "need") you" : "", ready > 0 ? "\(ready) to check" : "",
                    moving > 0 ? "\(moving) moving" : ""].filter { !$0.isEmpty }
        return Button { openMain(p) } label: {
            HStack(spacing: 8) {
                ProjectTileView(connection: connection, workspace: workspaces.first { $0.id == p.workspaceId }, size: chipTile)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).superFont(13, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Text(bits.isEmpty ? "Quiet" : bits.joined(separator: " · ")).superFont(11)
                        .foregroundStyle(need > 0 ? ConductorSidebarRow.askTint : Theme.textTertiary).lineLimit(1)
                }
            }
            .padding(.vertical, 7).padding(.leading, 8).padding(.trailing, 12)
        }
        .buttonStyle(ConductorCardButtonStyle(needs: need > 0, edge: false))
        .accessibilityLabel("\(p.name) Conductor, \(bits.joined(separator: ", "))")
        .accessibilityHint("Opens the Conductor chat")
        .accessibilityIdentifier("today-conductor")
    }

    /// One agent: the first lines of its card in the agents list, on a Projects card, and under them its project and
    /// where it stands. The whole card opens the agent.
    private func agentRow(_ a: TodayAgent, line: String, landed: Bool = false) -> some View {
        let s = a.session
        return cardRow(Button { openAgent(a) } label: {
            inCard(VStack(alignment: .leading, spacing: 6) {
                AgentCardTop(session: s)
                Text(a.project + (line.isEmpty ? "" : " · \(line)") + (landed ? " · \(Self.clock(a.at))" : ""))
                    .superFont(12.5).foregroundStyle(Theme.textSecondary).lineLimit(2).multilineTextAlignment(.leading)
                if let r = s.review { ReviewChip(review: r) }
            })
        }
        .buttonStyle(ConductorCardButtonStyle(needs: a.group == .needsYou))
        // On the card, not on the list's whole row: VoiceOver's frame is the card.
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today-agent"))
    }

    private static func clock(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(date: .omitted, time: .shortened)
    }

    private func openMain(_ p: TodayAgents.Project) {
        Haptics.tap()
        if let main = connection.visibleChats.first(where: { $0.id == p.mainChatId }) {
            if let openConductorAgent { openConductorAgent(main) } else { path.append(main) }
        }
        else if let ws = workspaces.first(where: { $0.id == p.workspaceId }) { path.append(WorkspacePanel(kind: .conductor, workspace: ws)) }
    }

    private func openAgent(_ a: TodayAgent) {
        Haptics.tap()
        // With its agents list under it: Back goes to All agents, not to Today.
        if let chat = connection.visibleChats.first(where: { $0.id == a.session.chatId }) {
            if let openConductorAgent { openConductorAgent(chat) } else { path.append(chat) }
        }
        else { openMain(.init(workspaceId: a.workspaceId, name: a.project, mainChatId: a.mainChatId, sessions: [])) }
    }

    /// Every project's Conductor and its agents (the Mac's own list: nothing is judged here).
    private func loadAgents() async {
        let rows = await connection.conductorOverview().filter { $0.total > 0 || $0.needsYou > 0 }
        var out: [TodayAgents.Project] = []
        await withTaskGroup(of: TodayAgents.Project?.self) { g in
            for r in rows {
                g.addTask {
                    guard let st = try? await connection.conductorState(workspaceId: r.workspaceId) else { return nil }
                    return .init(workspaceId: r.workspaceId, name: r.name, mainChatId: st.chatId, sessions: st.sessions)
                }
            }
            for await p in g { if let p { out.append(p) } }
        }
        let order = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.workspaceId, $0) })
        projects = out.sorted { (order[$0.workspaceId] ?? 0) < (order[$1.workspaceId] ?? 0) }
    }

    @ViewBuilder
    private func daySections(nowMin: Int, recent: [WireChat]) -> some View {
            Section {
                if let events = today?.events, !events.isEmpty {
                    ForEach(events) { e in
                        cardRow(Group {
                            if connection.macSettingsLevel >= 1 {
                                Button { editing = EventDraft(e) } label: { eventCard(e, events, nowMin) }
                                    .buttonStyle(.hoverPlain).accessibilityHint("Opens it to change")
                            } else {
                                eventCard(e, events, nowMin)
                            }
                        }
                        .accessibilityIdentifier("today-event"))
                    }
                } else {
                    quiet(today == nil && error == nil ? "Loading…" : "Nothing on the calendar today.")
                }
            } header: {
                HStack {
                    heading("Calendar")
                    Spacer()
                    if connection.macSettingsLevel >= 1 {
                        Button { showCalendar = true } label: {
                            HStack(spacing: 4) { Text("All days"); Image(systemName: "chevron.right").superFont(10, weight: .semibold) }
                                .superFont(13).foregroundStyle(Theme.textSecondary).textCase(nil).frame(minHeight: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.hoverPlain).padding(.trailing, 4)
                        .accessibilityLabel("Calendar, all days").accessibilityIdentifier("today-all-days")
                    }
                }
            }

            Section {
                if let cards = today?.cards, !cards.isEmpty {
                    ForEach(cards) { c in
                        cardRow(inCard(HStack(spacing: 10) {
                            Button { tick(c) } label: {
                                Image(systemName: "circle").superFont(18).foregroundStyle(Theme.textTertiary)
                            }
                            .buttonStyle(.hoverPlain).accessibilityLabel("Done: \(c.title)")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.title).superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                                Text(name(c.workspaceId)).superFont(12.5).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer(minLength: 6)
                            if let chatId = c.chatId, let chat = connection.visibleChats.first(where: { $0.id == chatId }) {
                                Button { path.append(chat) } label: {
                                    ControlPill { Text(chat.live ? "Working" : "Open chat").foregroundStyle(CD.working).lineLimit(1) }
                                }
                                .buttonStyle(.hoverPlain)
                            } else {
                                Button { hand(c) } label: {
                                    ControlPill { Text(handing == c.id ? "Handing…" : "Hand to agent").lineLimit(1) }
                                }
                                .buttonStyle(.hoverPlain).disabled(handing != nil || connection.state != .connected)
                                .accessibilityIdentifier("hand-\(c.id)")
                            }
                        })
                        .modifier(ConductorCardFace()))
                    }
                } else {
                    quiet(today == nil && error == nil ? "Loading…" : "No open to-dos in any project.")
                }
            } header: { heading("To-do") }

            if !recent.isEmpty {
                Section {
                    ForEach(recent) { c in chatRow(c) }
                } header: { heading("Recent") }
            }
        if let error {
            Section { Text(error).superFont(12.5).foregroundStyle(Theme.danger).listRowInsets(Self.cardInsets) }
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
    }

    private func eventCard(_ e: WireCalendarEvent, _ events: [WireCalendarEvent], _ nowMin: Int) -> some View {
        inCard(HStack(spacing: 10) {
            Text(e.allDay ? "All day" : Self.hhmm(e.startMinutes))
                .superFont(12.5, monospacedDigit: true).foregroundStyle(Theme.textSecondary)
                .lineLimit(1).fixedSize().frame(minWidth: 46, alignment: .leading)
            RoundedRectangle(cornerRadius: 2).fill(e.color == nil ? CD.working : Color(eventColour: e.color)).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                let mins = max(e.endMinutes - e.startMinutes, 0)
                let note = e.notes.split(separator: "\n").first.map(String.init) ?? ""
                Text([e.allDay ? "" : (mins >= 60 ? String(format: "%g h", (Double(mins) / 60 * 10).rounded() / 10) : "\(mins) min"), note]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .superFont(12.5).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if !e.allDay, e.startMinutes > nowMin, e.id == events.first(where: { !$0.allDay && $0.startMinutes > nowMin })?.id {
                let left = e.startMinutes - nowMin
                Text(left >= 60 ? "in \(left / 60) h \(left % 60)" : "in \(left) min")
                    .superFont(11.5, weight: .medium).foregroundStyle(CD.working)
            }
        }
        .opacity(!e.allDay && e.endMinutes <= nowMin ? 0.45 : 1))
        .modifier(ConductorCardFace())
        .accessibilityElement(children: .combine)
    }

    /// A conversation, in the Chats list's words on a card, with its project under the title.
    private func chatRow(_ c: WireChat) -> some View {
        cardRow(Button {
            if c.conductor != nil, let openConductorAgent { openConductorAgent(c) } else { path.append(c) }
        } label: {
            inCard(ChatRowLabel(chat: c, unread: connection.unread.isUnread(c), line: name(c.workspaceId)))
        }
        .buttonStyle(ConductorCardButtonStyle())
        .accessibilityIdentifier("today-chat"))
    }

    private func load() async {
        guard connection.state == .connected else { return }
        await loadAgents()
        do {
            today = try await connection.loadToday(date: Self.ymd(Date()))
            error = nil
        } catch {
            if today == nil { self.error = "The Mac could not send today. It may need a newer Superagent." }
        }
    }

    private func tick(_ c: WireCard) {
        today?.cards.removeAll { $0.id == c.id }
        Haptics.tap()
        Task {
            do { _ = try await connection.moveCard(id: c.id, to: .done) }
            catch { self.error = error.localizedDescription; await load() }
        }
    }

    private func hand(_ c: WireCard) {
        handing = c.id
        Task {
            defer { handing = nil }
            do {
                let chatId = try await connection.handToAgent(card: c)
                if let i = today?.cards.firstIndex(where: { $0.id == c.id }) {
                    today?.cards[i].chatId = chatId
                    today?.cards[i].status = .doing
                }
                Haptics.success()
            } catch let e as RpcError { error = e.message } catch { self.error = error.localizedDescription }
        }
    }

    private func ask() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !asking else { return }
        asking = true
        Task {
            defer { asking = false }
            do {
                let chatId = try await connection.askToday(text)
                draft = ""
                if let chat = connection.visibleChats.first(where: { $0.id == chatId }) { path.append(chat) }
            } catch let e as RpcError { error = e.message } catch { self.error = error.localizedDescription }
        }
    }
}
