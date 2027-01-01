import SwiftUI

/// ⌘K, as on the Mac: type to go anywhere. The Search tab of a phone and the search box of the sidebar open this too:
/// there is one search, whichever way you reach it.
///
/// The Mac's palette jumps to a conversation or a project, or runs an action,
/// from one field. An iPad with a keyboard is the same kind of machine to work
/// at, and it had no shortcut at all: everything was a reach for the screen.
/// Arrows move the selection, Return opens it, Esc closes.
struct CommandPalette: View {
    let connection: Connection
    /// The project you are in, for "New chat" to start one there.
    let current: WireWorkspace?
    /// The chat on screen: what Stop and Archive are about.
    var currentChat: WireChat? = nil
    let openChat: (WireChat) -> Void
    let openProject: (WireWorkspace) -> Void
    let newChat: (WireWorkspace, String) -> Void
    let openSettings: () -> Void
    /// Put the palette away: a sheet on a phone, a card over the window on an
    /// iPad, so whoever shows it says how it goes.
    let close: () -> Void
    @State private var query = ""
    @State private var selectedID: String?
    @State private var didRun = false
    /// One box for every icon, the search glyph too, as wide as ProjectGlyph's: the words beside them start on one line.
    @ScaledMetric(relativeTo: .footnote) private var glyph: CGFloat = 19
    /// Every Conductor with its agents (`conductor.overview`), for Needs you, Conductors and Ask.
    @State private var conductors: [WireConductorOverview] = []
    /// What was said in any conversation (`chat.search`), under everything the names matched.
    @State private var hits: [WireSearchHit] = []
    @Environment(AppState.self) private var app
    @Environment(\.horizontalSizeClass) private var width
    @FocusState private var focused: Bool
    /// A real on-screen keyboard is up, not a hardware one's strip.
    @State private var softwareUp = false

    var body: some View {
        let listed = connection.listed
        let items = CommandPaletteModel.items(
            query: query,
            chats: listed.chats,
            workspaces: listed.tree.flatMap(\.workspaces),
            current: current,
            conductors: conductors,
            allChats: connection.chats,
            acts: PaletteAct.offered(chat: currentChat.flatMap { c in connection.chats.first { $0.id == c.id } }, project: current,
                                     hasConductor: connection.chats.contains { $0.isConductorMain && $0.workspaceId == current?.id },
                                     canRemoveConductor: connection.canRemoveConductor, lists: connection.listsLevel)
        ) + CommandPaletteModel.said(hits)
        let selected = CommandPaletteModel.selectedIndex(selectedID, in: items)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textTertiary)
                    .frame(width: glyph)
                TextField(width == .regular ? "Go to a chat or project, or search what was said" : "Chats, projects, what was said", text: $query)
                    .superFont(16)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.go)
                    .accessibilityIdentifier("palette-field")
                    .onSubmit { run(items, at: selected) }
                    // Only a hardware Return comes as a key press; it still submits.
                    .onKeyPress(.return) { CursorHandOver.shared.keyUsed(); return .ignored }
                    .onKeyPress(.downArrow) { CursorHandOver.shared.keyUsed(); move(1, items: items); return .handled }
                    .onKeyPress(.upArrow) { CursorHandOver.shared.keyUsed(); move(-1, items: items); return .handled }
                    .onKeyPress(.escape) { closeNow(); return .handled }
                // A finger's way out too: a phone has no Esc.
                Button(action: closeNow) {
                    if width == .regular {
                        Text("esc").superFont(11, weight: .medium).foregroundStyle(Theme.textTertiary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else {
                        Text("Cancel").superFont(15).foregroundStyle(Theme.textSecondary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close search")
                .accessibilityIdentifier("palette-close")
            }
            .padding(.horizontal, PaletteSpace.edge).padding(.vertical, 14)
            Divider()
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if items.isEmpty {
                            Text("Nothing matches “\(query)”")
                                .superFont(13).foregroundStyle(Theme.textTertiary)
                                .padding(PaletteSpace.edge)
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            // A section's first row carries its heading, so scrolling to the row shows both.
                            VStack(alignment: .leading, spacing: 0) {
                                if index == 0 || items[index - 1].section != item.section {
                                    SmallCapsHeader(title: item.section.rawValue, tuck: 0, minHeight: 0)
                                        .padding(.horizontal, PaletteSpace.edge)
                                        .padding(.top, PaletteSpace.aboveHeading).padding(.bottom, PaletteSpace.belowHeading)
                                }
                                Button { run(item.action) } label: {
                                    row(item, selected: index == selected)
                                }
                                .buttonStyle(.plain)
                            }
                            .id(item.id)
                        }
                    }
                }
                // A margin, not padding: scrolling to the last row keeps it clear of the edge too.
                .contentMargins(.bottom, PaletteSpace.end, for: .scrollContent)
                .scrollDismissesKeyboard(.immediately)
                .onChange(of: selected) { _, now in
                    // Only a row the arrows chose: back to the first by a new query is no move.
                    guard selectedID != nil, items.indices.contains(now) else { return }
                    withAnimation(.easeOut(duration: 0.12)) { scroller.scrollTo(items[now].id) }
                }
                // A new query is a new list, so it starts at its top, also after a scroll by hand. Not by scrollTo: iOS
                // held on to that and went back to the top when the keyboard returned (2027-01-01).
                .id(query)
            }
        }
        .background(Theme.panel)
        .onAppear { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            softwareUp = KeyboardRoom.onScreen(frame: frame, screenHeight: (note.object as? UIScreen)?.bounds.height ?? UIScreen.main.bounds.height)
        }
        .task {
            let rows = await connection.conductorOverviewAll()
            guard !Task.isCancelled else { return }
            conductors = rows
        }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = (try? await connection.searchChats(q)) ?? []
            guard !Task.isCancelled else { return }
            hits = found
        }
        // A new query is a new list: start from its top.
        .onChange(of: query) { _, _ in selectedID = nil }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
    }

    @ViewBuilder
    private func row(_ item: CommandPaletteModel.Item, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Group {
                if case let .said(hit) = item.action {
                    SearchHitGlyph(connection: connection, workspaceId: hit.workspaceId)
                } else if let ws = item.workspace {
                    ProjectGlyph(connection: connection, workspace: ws)
                } else {
                    Image(systemName: item.systemImage).superFont(14).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(width: glyph, height: glyph)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).superFont(14, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                if let sub = item.subtitle {
                    Text(sub).superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(item.section == .said ? 2 : 1)
                }
            }
            Spacer(minLength: 0)
            if case let .said(hit) = item.action {
                Text(Date(timeIntervalSince1970: hit.ts / 1000), format: .relative(presentation: .named))
                    .superFont(11).foregroundStyle(Theme.textTertiary)
            }
            if selected {
                Image(systemName: "return").superFont(11).foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, PaletteSpace.edge - PaletteSpace.highlight).padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(selected ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.horizontal, PaletteSpace.highlight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(selected ? "Selected" : "")
        .accessibilityIdentifier("palette-row")
    }

    /// Gone at once: no animation on the way out either.
    private func closeNow() {
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { close() }
    }

    private func move(_ by: Int, items: [CommandPaletteModel.Item]) {
        guard !items.isEmpty else { return }
        let index = CommandPaletteModel.selectedIndex(selectedID, in: items)
        selectedID = items[(index + by + items.count) % items.count].id
    }

    private func run(_ items: [CommandPaletteModel.Item], at index: Int) {
        guard items.indices.contains(index) else { return }
        run(items[index].action)
    }

    private func run(_ action: CommandPaletteModel.Action) {
        guard !didRun else { return }
        didRun = true
        switch action {
        case .chat, .project, .newChat, .newDraft, .ask, .said:
            CursorHandOver.shared.picked(softwareUp: softwareUp, inSheet: width != .regular)
        case .act(.stop): break
        case .settings, .act: CursorHandOver.shared.forget()
        }
        closeNow()
        switch action {
        case let .chat(chat): openChat(chat)
        case let .project(ws): openProject(ws)
        case let .newChat(ws): newChat(ws, "")
        case let .newDraft(ws, text): newChat(ws, text)
        case .settings: openSettings()
        case let .ask(main, text):
            // As the Mac's ⇥ ask mode: the words go to that Conductor's Main, and its chat opens.
            connection.sendMessage(chatId: main.id, text: text)
            openChat(main)
        case let .act(a): connection.act(a)
        case let .said(hit):
            // A chat the list has not caught up to yet: the pending-open path fetches and routes it, as a tapped
            // notification does.
            if let chat = connection.chats.first(where: { $0.id == hit.chatId }) { openChat(chat) } else { app.openChatId = hit.chatId }
        }
    }
}

/// The palette's spacing, in one place.
private enum PaletteSpace {
    /// From the card's side to the search glyph, the headings, the icons and the words at the right.
    static let edge: CGFloat = 16
    /// From the card's side to the selected row's highlight.
    static let highlight: CGFloat = 6
    /// A heading belongs to the rows under it: more room above than below.
    static let aboveHeading: CGFloat = 14
    static let belowHeading: CGFloat = 6
    /// Under the last row.
    static let end: CGFloat = 8
}

/// What ⌘K can do besides going somewhere, as on the Mac: to the chat and the project on screen.
enum PaletteAct: Hashable {
    case stop(WireChat), archiveChat(WireChat), archiveProject(WireWorkspace), startConductor(WireWorkspace), removeConductor(WireWorkspace)

    static func offered(chat: WireChat?, project: WireWorkspace?, hasConductor: Bool, canRemoveConductor: Bool, lists: Int) -> [PaletteAct] {
        var out: [PaletteAct] = []
        if let chat, chat.live { out.append(.stop(chat)) }
        if let project, !project.isComputer, !project.isBrowser {
            if !hasConductor { out.append(.startConductor(project)) } else if canRemoveConductor { out.append(.removeConductor(project)) }
        }
        if lists >= 1 {
            if let chat, chat.conductor == nil, !chat.isArchived { out.append(.archiveChat(chat)) }
            if let project, !project.isComputer, !project.isArchived { out.append(.archiveProject(project)) }
        }
        return out
    }

    var item: (id: String, title: String, subtitle: String, icon: String) {
        switch self {
        case let .stop(c): ("act:stop", "Stop the agent", c.displayTitle, "stop.circle")
        case let .archiveChat(c): ("act:archive-chat", "Archive this chat", c.displayTitle, "archivebox")
        case let .archiveProject(w): ("act:archive-project", "Archive project", w.name, "archivebox")
        case let .startConductor(w): ("act:start-conductor", "Start Conductor", "on \(w.name)", "square.stack.3d.up")
        case let .removeConductor(w): ("act:remove-conductor", "Remove Conductor…", "from \(w.name)", "xmark.circle")
        }
    }
}

/// What the palette lists for a query. Kept apart from the view so it can be
/// tested without one.
enum CommandPaletteModel {
    enum Section: String {
        case needs = "Needs you", actions = "Actions", recent = "Recent", conductors = "Conductors", chats = "Chats",
             projects = "Projects", ask = "Ask", said = "What was said"
    }

    enum Action {
        case chat(WireChat)
        case project(WireWorkspace)
        case newChat(WireWorkspace)
        case newDraft(WireWorkspace, String)
        case settings
        /// Send the text to this Conductor's Main and open it.
        case ask(WireChat, String)
        case act(PaletteAct)
        /// The conversation these words were said in.
        case said(WireSearchHit)
    }

    struct Item: Identifiable {
        let id: String
        let section: Section
        let title: String
        let subtitle: String?
        let systemImage: String
        let workspace: WireWorkspace?
        let action: Action
    }

    /// What was said, as rows after the others.
    static func said(_ hits: [WireSearchHit]) -> [Item] {
        hits.map { Item(id: "said:\($0.id)", section: .said, title: $0.title ?? "New chat", subtitle: $0.snippet,
                        systemImage: "text.bubble", workspace: nil, action: .said($0)) }
    }

    /// Keep a keyboard choice attached to its ID when an asynchronous overview inserts rows.
    static func selectedIndex(_ id: String?, in items: [Item]) -> Int {
        guard let id else { return 0 }
        // A vanished choice is not permission to open a different conversation.
        return items.firstIndex { $0.id == id } ?? -1
    }

    /// Every word of the query somewhere in the text, in any order — how the
    /// Mac's palette matches, so "wepush e2e" finds "e2e test (wepush)".
    static func matches(_ query: String, _ text: String) -> Bool {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let hay = text.lowercased()
        return words.allSatisfy { hay.contains($0) }
    }

    static func items(
        query raw: String,
        chats: [WireChat],
        workspaces: [WireWorkspace],
        current: WireWorkspace?,
        conductors: [WireConductorOverview] = [],
        allChats: [WireChat] = [],
        draftFallback: Bool = true,
        acts: [PaletteAct] = []
    ) -> [Item] {
        let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let byId = Dictionary(workspaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let conductors = conductors.filter { byId[$0.workspaceId] != nil }
        let name = { (id: String) -> String in
            id == "__desktop_chat__" ? "Computer" : (byId[id]?.name ?? "")
        }
        func chatItem(_ c: WireChat, _ section: Section) -> Item {
            Item(id: "chat:\(c.id)", section: section, title: c.title ?? "New chat",
                 subtitle: name(c.workspaceId), systemImage: "bubble.left",
                 workspace: byId[c.workspaceId], action: .chat(c))
        }
        var actions: [Item] = []
        if let ws = current {
            actions.append(Item(id: "new:\(ws.id)", section: .actions, title: "New chat",
                                subtitle: "in \(ws.isComputer ? "Computer" : ws.name)",
                                systemImage: "square.and.pencil", workspace: nil, action: .newChat(ws)))
        }
        for a in acts {
            let i = a.item
            actions.append(Item(id: i.id, section: .actions, title: i.title, subtitle: i.subtitle, systemImage: i.icon, workspace: nil, action: .act(a)))
        }
        actions.append(Item(id: "settings", section: .actions, title: "Settings", subtitle: nil,
                            systemImage: "gearshape", workspace: nil, action: .settings))

        // The Mac's ⌘K knows the Conductors: who needs you, each Conductor with its counts, and an Ask row.
        let chatById = Dictionary((allChats + chats).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func counts(_ o: WireConductorOverview) -> String {
            var bits: [String] = []
            if o.needsYou > 0 { bits.append("\(o.needsYou) need\(o.needsYou == 1 ? "s" : "") you") }
            if o.working > 0 { bits.append("\(o.working) working") }
            if let w = o.waiting, w > 0 { bits.append("\(w) waiting") }
            if bits.isEmpty { bits.append("\(o.total) agent\(o.total == 1 ? "" : "s")") }
            return bits.joined(separator: " · ")
        }
        let needs: [Item] = conductors.flatMap { o in
            (o.agents ?? []).filter { $0.state == "needs-you" }.compactMap { a -> Item? in
                guard let chat = chatById[a.chatId] else { return nil }
                let id = a.key ?? a.ticket.map { "#\($0)" }
                return Item(id: "needs:\(a.chatId)", section: .needs, title: [id, a.title].compactMap { $0 }.joined(separator: " "),
                            subtitle: "Conductor › \(o.name)", systemImage: "exclamationmark.circle", workspace: nil, action: .chat(chat))
            }
        }
        let conductorItems: [Item] = conductors.compactMap { o in
            guard let main = chatById[o.mainChatId] else { return nil }
            return Item(id: "conductor:\(o.workspaceId)", section: .conductors, title: o.name, subtitle: "Conductor · \(counts(o))",
                        systemImage: "square.stack.3d.up", workspace: byId[o.workspaceId], action: .chat(main))
        }

        let newestFirst = chats.filter { $0.conductor == nil || byId[$0.workspaceId] != nil }.sorted { $0.updatedAt > $1.updatedAt }
        if query.isEmpty {
            // Where you are likely going: who needs you, the last few conversations, the Conductors, then actions.
            let recent = newestFirst.filter { c in !needs.contains { $0.id == "needs:\(c.id)" } }.prefix(8).map { chatItem($0, .recent) }
            return needs + recent + conductorItems + actions
        }
        // A Conductor agent is found by its number or ticket key too ("142", "#142", "WD-299") and by
        // the agents search's fuzzy words ("statstics", "login fix", "cmdk"); an exact id comes first,
        // then the best words (the Mac's `agentSearchScore`).
        func agentScore(_ c: WireChat) -> Int {
            guard c.conductor == "session" else { return 0 }
            let s = WireConductorSession(chatId: c.id, title: c.title ?? "", ticket: c.ticket, summary: "", status: "idle", updatedAt: c.updatedAt)
            return s.searchScore(query)
        }
        struct Found { let chat: WireChat; let n: Int; let score: Int }
        var found: [Found] = []
        for (n, chat) in newestFirst.enumerated() {
            let score = agentScore(chat)
            let text = "\(chat.displayTitle) \(name(chat.workspaceId))"
            if score > 0 || matches(query, text) { found.append(Found(chat: chat, n: n, score: score)) }
        }
        found.sort { $0.score != $1.score ? $0.score > $1.score : $0.n < $1.n }
        let foundChats: [Item] = found.prefix(20).map { chatItem($0.chat, .chats) }
        let foundProjects = workspaces
            .filter { !$0.isComputer && matches(query, $0.name) }
            .map { ws in
                Item(id: "project:\(ws.id)", section: .projects, title: ws.name, subtitle: nil,
                     systemImage: "folder", workspace: ws, action: .project(ws))
            }
        let foundActions = actions.filter { matches(query, "\($0.title) \($0.subtitle ?? "")") }
        let foundConductors = conductorItems.filter { matches(query, $0.title) }
        // "Ask the <project> Conductor": the one the query names, else the one you are in, else the first.
        let askTo = conductors.first { o in matches(o.name, query) || query.lowercased().contains(o.name.lowercased()) }
            ?? conductors.first { $0.workspaceId == current?.id } ?? conductors.first
        let ask: [Item] = askTo.flatMap { o in chatById[o.mainChatId].map { main in
            [Item(id: "ask:\(o.workspaceId)", section: .ask, title: "Ask the \(o.name) Conductor", subtitle: "“\(query)”",
                  systemImage: "paperplane", workspace: nil, action: .ask(main, query))]
        } } ?? []
        let matches = foundConductors + foundChats + foundProjects + foundActions
        if draftFallback, matches.isEmpty, let ws = current {
            return [Item(id: "draft:\(ws.id)", section: .actions, title: "New chat",
                         subtitle: "in \(ws.isComputer ? "Computer" : ws.name) · “\(query)”",
                         systemImage: "square.and.pencil", workspace: nil, action: .newDraft(ws, raw))] + ask
        }
        return matches + ask
    }
}
