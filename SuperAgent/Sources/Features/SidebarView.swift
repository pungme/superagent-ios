import SwiftUI

/// The desktop sidebar, row for row (renderer/src/components/Sidebar.tsx):
/// Computer on top, the Browse tabs with their +, every project group with
/// its +, and under each project the collapsed repos tree, its conversations
/// (once there is more than one) and its routines. "+ New group" at the end.
/// Tapping a project opens the conversation it is on, like the desktop does.
struct SidebarView: View {
    /// The + target in a group header: 44 wide always, as tall as its glyph needs.
    @ScaledMetric(relativeTo: .subheadline) private var addTarget: CGFloat = 36

    let connection: Connection
    @Binding var path: NavigationPath
    /// How a conversation is shown. One column pushes it; two columns put it in
    /// the other column and leave this one alone — which is the difference
    /// between a sidebar and a stack, and why this is the caller's business.
    var open: (WireChat) -> Void
    /// The conversation on screen, so the row for it can say so. nil in one
    /// column, where the sidebar is not visible next to what it opened.
    var openId: String?
    /// Drawn as the iPad's sidebar, beside a conversation. Said by the layout
    /// rather than read from the size class: a split view's sidebar column
    /// reports compact, the same as a phone, so it could not tell.
    var asSidebar = false
    /// Open ⌘K's search from the button at the top right. nil on the phone, whose tab bar has a Search of its own.
    var openSearch: (() -> Void)? = nil
    /// The iPad's split view: put a conversation beside the one on screen.
    /// nil on the phone, which shows one conversation at a time.
    var openBeside: ((WireChat) -> Void)? = nil
    /// The iPad: open all of a Mac split's conversations as windows. nil on the
    /// phone, where a split opens as a grid.
    var openSplit: ((WireSplit, [WireChat]) -> Void)? = nil
    /// Show Settings, for the "update is ready" row.
    var openSettings: () -> Void = {}
    @Environment(AppState.self) private var app

    /// The column's width and left side, and where the bar's status starts, for what fits in the bar.
    @State private var barWidth: CGFloat = 0
    @State private var columnX: CGFloat = 0
    @State private var statusX: CGFloat = 0
    @State private var routines: [WireRoutine] = []
    /// Each project's Conductor: how many agents, who needs you. Looked at again every few seconds.
    /// Kept by the connection, of every workspace: the share sheet lists the same ones.
    private var conductors: [WireConductorOverview] {
        get { connection.conductorList }
        nonmutating set { connection.conductorList = newValue }
    }
    @AppStorage("sidebar.conductorOpen") private var conductorOpen = true
    @State private var startingConductor = false
    /// Remove Conductor: the sheet's preview while it asks, then the Undo line for a few seconds.
    @State private var removePreview: WireRemovePreview?
    @State private var removedToast: RemovedToast?
    struct RemovedToast: Equatable { var workspaceId: String; var text: String; var at = Date() }
    @State private var showUpdateMac = false
    /// Every copy of each git project — the folder itself and the branches cut
    /// from it — keyed by project. The Mac's sidebar is a row per one of these,
    /// asked of git rather than of anything the app recorded.
    private var worktrees: [String: [WireWorktree]] { connection.worktreeLists }
    /// Projects whose repos are unfolded — remembered, as on the Mac.
    @AppStorage("sidebar.reposOpen") private var reposOpenRaw = ""
    private var reposOpen: Set<String> { Set(reposOpenRaw.split(separator: "\u{1}").map(String.init)) }
    /// Projects whose list (conversations, branches, routines, repos) is folded
    /// away — the caret on the project's row, as on the Mac.
    @AppStorage("sidebar.foldedProjects") private var foldedRaw = ""
    private var folded: Set<String> { Set(foldedRaw.split(separator: "\u{1}").map(String.init)) }
    /// Collapsed groups, remembered on this phone (the caret is a real button
    /// here — on the desktop it's a 16 px glyph you can hit with a mouse).
    @AppStorage("sidebar.collapsedGroups") private var collapsedRaw = ""
    /// The Chats section folded away, remembered like the Mac's.
    @AppStorage("sidebar.chatsCollapsed") private var chatsCollapsed = false
    private static let chatsShown = ListRules.chatsShown

    @State private var selectedRepo: String?
    @State private var addingTo: WireGroup?
    @State private var renaming: WireGroup?
    @State private var groupName = ""
    @State private var removing: WireWorkspace?
    @State private var renamingProject: WireWorkspace?
    /// The project whose icon sheet is open.
    @State private var iconFor: WireWorkspace?
    @State private var projectName = ""
    /// The conversation a context menu asked to delete, held until confirmed.
    @State private var deletingChat: WireChat?
    @State private var renamingChat: WireChat?
    @State private var chatTitle = ""
    @State private var busy = false
    @State private var error: String?
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var typeSize

    private var computer: WireWorkspace? { connection.computerProject }
    private var tabs: [WireWorkspace] { connection.tabProjects }
    private var groups: [WireGroup] { connection.projectGroups }
    private var flatProjects: [WireWorkspace] { connection.flatProjects }

    var body: some View {
        sheetsAndAlerts(listView.modifier(YourAppsLayer(connection: connection)))
            .sheet(item: $removePreview) { p in
                RemoveConductorSheet(preview: p) { await removeConductor(p) }
            }
            .overlay(alignment: .bottom) {
                if let t = removedToast {
                    RemovedConductorToast(text: t.text) { undoRemove(t) }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: t.at) {
                            try? await Task.sleep(for: .seconds(ConductorRemove.undoSeconds))
                            if removedToast == t { withAnimation { removedToast = nil } }
                        }
                }
            }
            .task(id: connection.visibleChats.count) { await pollConductors() }
        // The Mac downloads by itself every so often: ask now and then, so the notice shows without a visit to Settings.
        .task(id: "\(connection.state == .connected) \(connection.macSettingsLevel)") {
            while connection.state == .connected, !Task.isCancelled {
                await connection.loadUpdate()
                try? await Task.sleep(for: .seconds(60))
            }
        }
            .confirmationDialog("Start Conductor on…", isPresented: $startingConductor, titleVisibility: .visible) {
                ForEach(conductorCandidates) { ws in Button(ws.name) { startConductor(in: ws) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Main starts agents for the project you pick, routes your work to them and checks it.") }
            .alert("Update Superagent on your Mac", isPresented: $showUpdateMac) {
                Button("OK") {}
            } message: {
                Text("Conductor needs Superagent 2.1.3 beta \(ConductorGate.startBeta) or later on your Mac (beta \(ConductorGate.reportsBeta) for everything). "
                     + "\(connection.info.map { "This Mac runs \($0.appVersion). " } ?? "")The Mac installs updates when it restarts.")
            }
    }

    /// The projects a Conductor can be started on: folders, not browser tabs.
    private var conductorCandidates: [WireWorkspace] {
        connection.visibleTree.flatMap(\.workspaces).filter { !$0.isBrowser && $0.id != "computer" }
    }

    private func startConductor(in ws: WireWorkspace) {
        // A Mac that can say which chats it could take over: clean, or with those (StartConductorSheet).
        if connection.agentsLevel >= 1 { connection.agentsState.starting = ws; return }
        Task {
            do {
                try await connection.conductorEnable(workspaceId: ws.id)
                conductors = await connection.conductorOverviewAll()
                if let main = connection.visibleChats.first(where: { $0.workspaceId == ws.id && $0.isConductorMain }) { open(main) }
            } catch { self.error = error.localizedDescription }
        }
    }

    /// Remove Conductor…: ask the Mac what it would touch, then show the sheet.
    private func askRemoveConductor(_ workspaceId: String, afterSwipe: Bool = false) {
        Haptics.tap()
        Task {
            if afterSwipe { try? await Task.sleep(for: .milliseconds(350)) }
            do { removePreview = try await connection.conductorRemovePreview(workspaceId: workspaceId) }
            catch { self.error = error.localizedDescription }
        }
    }

    /// The sheet's button. nil when done; else why it failed (the sheet shows it).
    private func removeConductor(_ p: WireRemovePreview) async -> String? {
        do {
            try await connection.conductorRemove(workspaceId: p.workspaceId)
            let text = ConductorRemove.words(name: p.name, agents: p.agents, running: p.running.count).done
            // The list changes once, after the sheet has gone and the row's swipe has closed: a row taken
            // away mid-update (swipe open, sheet dismissing, two quick changes) crashed UICollectionView.
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                let next = await connection.conductorOverviewAll()
                withAnimation(AppMotion.animation(.navigation)) {
                    conductors = next
                    removedToast = RemovedToast(workspaceId: p.workspaceId, text: text)
                }
            }
            return nil
        } catch { return error.localizedDescription }
    }

    private func undoRemove(_ t: RemovedToast) {
        withAnimation { removedToast = nil }
        Task {
            do {
                let ok = try await connection.conductorRestore(workspaceId: t.workspaceId)
                let next = await connection.conductorOverviewAll()
                withAnimation(AppMotion.animation(.navigation)) { conductors = next }
                if !ok { self.error = "The Conductor can no longer be put back. Start a new one from the project." }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func pollConductors() async {
        while !Task.isCancelled {
            if connection.state == .connected {
                let next = await connection.conductorOverviewAll()
                if next != conductors { conductors = next }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// A downloaded Superagent update on the Mac. It leads to Settings, where the restart is asked about.
    @ViewBuilder
    private var updateSection: some View {
        let s = connection.macSettingsState
        if connection.macSettingsLevel >= 1, s.restarting == nil, let v = s.update?.ready {
            Section {
                Button {
                    Haptics.tap()
                    s.showUpdate = true
                    openSettings()
                } label: {
                    SidebarEntryLabel(icon: "arrow.down.circle", tint: Theme.accent, title: "Update ready", detail: "Superagent \(v) on your Mac")
                }
                .buttonStyle(.hoverPlain)
                .listRowBackground(rowBackground(false))
                .listRowInsets(SidebarEntryLabel.insets)
                .accessibilityIdentifier("sidebar-update")
            }
        }
    }

    /// Own section like Pinned and Projects. Never silently nothing: a Mac with a Conductor lists its projects, one
    /// without gets an invitation to start one, an older one is told to update, and one not heard from yet says so.
    ///
    /// ONE Section whatever it shows, its rows switching inside it: two different Sections in its place (the project
    /// rows, then the "Start Conductor" line once the last Conductor was removed) crashed the list
    /// ("invalid number of items in section 0", 2026-12-01).
    @ViewBuilder
    private var conductorSection: some View {
        let rows = connection.conductorSectionRows
        let entry = ConductorGate.entry(machine: connection.info, rows: rows)
        let listing: Bool = { if case .projects = entry { return true } else { return false } }()
        let line = listing ? nil : ConductorGate.line(for: entry)
        if listing || line != nil {
            Section {
                if listing {
                    conductorProjectRows(rows)
                } else if let line {
                    conductorEntryRow(entry, line: line)
                }
            } header: {
                if listing { conductorProjectsHeader(rows) } else {
                    smallCapsHeader("Conductor").background { if PullProbe.on { PullProbe.Mark(isRow: false) } }
                }
            }
        }
    }

    @ViewBuilder
    private func conductorEntryRow(_ entry: ConductorGate.Entry, line: (title: String, detail: String)) -> some View {
        Button {
            Haptics.tap()
            switch entry {
            case .start: startingConductor = true
            case .update: showUpdateMac = true
            default: connection.retryNow()
            }
        } label: {
            SidebarEntryLabel(icon: { if case .update = entry { return "arrow.down.circle" } else { return "square.stack.3d.up" } }(),
                              title: line.title, detail: line.detail)
        }
        .buttonStyle(.hoverPlain)
        .listRowBackground(rowBackground(false))
        .listRowInsets(SidebarEntryLabel.insets)
        .accessibilityIdentifier("conductor-entry")
    }

    private func openConductor(_ c: WireConductorOverview) {
        // Main first, like any conversation; on an iPad its agents sit beside it.
        if let main = connection.visibleChats.first(where: { $0.id == c.mainChatId }) {
            open(main)
        } else if let ws = connection.visibleTree.flatMap(\.workspaces).first(where: { $0.id == c.workspaceId }) {
            path.append(WorkspacePanel(kind: .conductor, workspace: ws))
        }
    }

    @ViewBuilder
    private func conductorProjectRows(_ rows: [WireConductorOverview]) -> some View {
        if conductorOpen { ForEach(rows) { c in
            ConductorSidebarRow(
                connection: connection, row: c,
                workspace: connection.visibleTree.flatMap(\.workspaces).first(where: { $0.id == c.workspaceId }),
                selected: openId == c.mainChatId,
                open: { openConductor(c) },
                remove: connection.canRemoveConductor ? { askRemoveConductor(c.workspaceId) } : nil)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 3, leading: SidebarGrid.edge, bottom: 3, trailing: SidebarGrid.edge))
            .accessibilityHint("Opens the Conductor chat")
            .accessibilityIdentifier("conductor-row")
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if connection.canRemoveConductor {
                    // Not `.destructive`: that role deletes the row from the list on its own, before anything
                    // was confirmed, and the list then crashed when the real change came. The sheet opens once
                    // the swipe has closed.
                    Button { askRemoveConductor(c.workspaceId, afterSwipe: true) } label: {
                        Label("Remove", systemImage: "xmark.circle")
                    }
                    .tint(.red)
                }
            }
            .contextMenu {
                Button { openConductor(c) } label: { Label("Open Conductor", systemImage: "arrow.up.right.square") }
                if connection.canRemoveConductor {
                    Button(role: .destructive) { askRemoveConductor(c.workspaceId) } label: {
                        Label("Remove Conductor…", systemImage: "xmark.circle")
                    }
                }
            }
        } }
    }

    @ViewBuilder
    private func conductorProjectsHeader(_ rows: [WireConductorOverview]) -> some View {
        // Headed exactly like the Mac's: the Conductor's mark, the title, the caret, the count when folded, and a
        // quiet amber "N need you" badge on the right either way.
        let needs = rows.reduce(0) { $0 + $1.needsYou }
        Button { withAnimation(AppMotion.animation(.change)) { conductorOpen.toggle() } } label: {
            ConductorHeaderLabel(rows: rows, open: conductorOpen)
            .background { if PullProbe.on { PullProbe.Mark(isRow: false) } }
        }
        .buttonStyle(.plain).textCase(nil)
        .padding(.top, SectionHeaderTuck.top)
        .listRowInsets(EdgeInsets(top: 0, leading: SidebarGrid.edge, bottom: 0, trailing: SidebarGrid.edge))
        .accessibilityIdentifier("conductor-header")
        .accessibilityLabel("Conductor, \(conductorOpen ? "expanded" : "folded")\(needs > 0 ? ", \(needs) need you" : "")")
    }

    /// Two columns: this is the sidebar beside a conversation, not a screen of
    /// its own. It used to be drawn as a phone's list either way — white cards
    /// on grey that stopped half way down, rules between every row — which on
    /// an iPad read as a settings page where a sidebar should be.

    /// A row's background: on an iPad the panel itself, with the open one in a
    /// rounded highlight inset from the edges, as the Mac's sidebar has it; on
    /// a phone the card it has always been.
    @ViewBuilder
    private func rowBackground(_ selected: Bool) -> some View {
        if asSidebar {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Theme.hover : Color.clear)
                .padding(.horizontal, 8).padding(.vertical, 1)
        } else {
            selected ? Theme.hover : Theme.card
        }
    }

    /// The list and its chrome. Split from the modifiers below because as one
    /// expression this body took 704ms to type-check — the worst in the app by
    /// five times — and that limit is a time limit: a slower machine gives up
    /// where this one does not, which is exactly what Xcode Cloud kept doing.
    private var listView: some View {
        List {
            Group {
            updateSection
            YourAppsRow(connection: connection)
            conductorSection
            splitsSection
            pinnedShortcutsSection
            favoritesSection
            chatsSection
            projectsSection
            ForEach(groups) { group in groupSection(group) }
            newGroupSection
            }
            .listRowSeparator(asSidebar ? .hidden : .automatic)
            .listSectionSeparator(asSidebar ? .hidden : .automatic)
        }
        // What is open is stored (@AppStorage), and a stored value drops the `withAnimation` it was changed in: the rows
        // snapped. The list follows the stored value itself.
        .animation(AppMotion.animation(.change), value: [String(conductorOpen), String(chatsCollapsed), reposOpenRaw, foldedRaw, collapsedRaw])
        .motionRows(conductors.map(\.workspaceId) + connection.visibleChats.map { "\($0.id)\($0.isPinned)" },
                    scope: connection.currentSpaceId ?? "")
        .listStyle(.plain)
        // The gap above each section header, tight and the same everywhere (the picker to Conductor was a hand's width).
        .listSectionSpacing(.compact)
        .environment(\.defaultMinListHeaderHeight, 0)
        .environment(\.inSidebar, asSidebar)
        .listRowSeparatorTint(Theme.border)
        // Beside a conversation it is a sidebar, as on the Mac: one surface,
        // no rules between the rows — the highlight says which one is open.
        .environment(\.defaultMinListRowHeight, asSidebar ? 34 : 44)
        .scrollContentBackground(.hidden)
        // iPadOS draws a translucent grey band at the bottom of a scrolling
        // list, to set it off from a toolbar below. The sidebar has no
        // toolbar there, so the band was just a grey patch at the bottom left
        // of the screen. A phone keeps it: there is a tab bar under its list.
        .scrollEdgeEffectHidden(asSidebar, for: .bottom)
        .background(Theme.panel)
        // Same treatment as the conversation: a status, not an obstruction. A
        // band across the top pushed every project down and drew the eye to the
        // one thing you cannot act on; floating it at the bottom keeps it
        // visible without taking the space the list is for. The chat hides its
        // own copy when the sidebar is on screen, so this one is not
        // conditional — on an iPad it is the only one left. Above the usage
        // foot, not over it: hung after the foot's inset it covered the bar.
        .overlay(alignment: .bottom) {
            if connection.state != .connected {
                ConnectionFloat(connection: connection)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(AppMotion.animation(.change), value: connection.state == .connected)
        // The workspace on screen, top left like a profile, as on the Mac: always in reach, never
        // scrolled away with the list.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if connection.currentSpace != nil {
                    SpaceSwitcherRow(connection: connection) { work in Task { await run(work) } }
                        .background { if PullProbe.on { PullProbe.Mark() } }
                        .padding(.horizontal, SidebarGrid.edge).padding(.bottom, 3)
                }
            }
            .background(Theme.panel)
        }
        .overlay(alignment: .topLeading) { if PullProbe.on { PullProbe.Watch().frame(width: 2, height: 2) } }
        // How much allowance is left, at the foot as on the Mac's sidebar.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            SidebarFootPanel(connection: connection, chatId: openId)
                .modifier(AboveKeyboard())
        }
        // Held at the top. With a keyboard up in the chat iOS measures this column in what is left above it, less than the
        // workspace row and the raised foot need on an open iPhone Duo, and shared the shortfall above and below: all of
        // it slid up, the row or the first heading under the search box (2026-12-26).
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
        // The keyboard belongs to the conversation beside it. Without this the
        // foot rode up with an iPad's keyboard and sat over the middle of the
        // list while the rows carried on under it.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
            barWidth = f.width.rounded()
            columnX = f.minX.rounded()
        }
        .navigationTitle(connection.machine.name)
        // A large title needs a phone's width to breathe; in an iPad's sidebar
        // column it truncates the Mac's name to make room for itself. Keep the
        // multi-Mac title inline on phones too: a large title's menu only becomes
        // reachable after scrolling, while this toolbar control is always there. And with workspaces the
        // one on screen stands where the large title was. In any sidebar column: an open iPhone Duo's is no regular
        // width, and its large title came and went with the chat's keyboard.
        .navigationBarTitleDisplayMode(asSidebar || connection.currentSpace != nil || app.machines.count > 1 || width == .regular ? .inline : .large)
        .toolbar {
            if asSidebar {
                // No title: the status lies where iOS would set the Mac's name. Several Macs are switched in the ⋯.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            } else if app.machines.count > 1 {
                ToolbarItem(placement: .principal) {
                    machineMenu
                }
            }
            // iOS 26 gives every toolbar item its own glass capsule and squeezes
            // it to a minimum width, which turned this pill into a white circle
            // with a single letter in it — "L" for Live. The pill draws its own
            // capsule already, so hide the system one and let it keep its width.
            // No sharedBackgroundVisibility here. It is an iOS 26 API, and
            // `if #available` does not help: availability guards the run, not
            // the compile — a symbol the build's SDK has never heard of still
            // has to resolve, and when one SwiftUI symbol fails to, the module
            // goes with it and the errors surface anywhere but here. The pill
            // draws its own capsule, so the system's shows through behind it
            // until this can come back.
            // The pill draws its own capsule, so the toolbar's would sit around
            // it as a halo. Hiding the system one needs an iOS 26 API, and the
            // SDK Xcode Cloud builds against does not have it — `if #available`
            // is no help there, since the symbol still has to resolve at
            // compile time. `#if compiler` is: on an older Xcode this is not
            // compiled at all, and the halo comes back until that Xcode catches
            // up. Nothing else changes.
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarLeading) {
                    statusAndBattery
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarLeading) {
                    statusAndBattery
                }
            }
            #else
            ToolbarItem(placement: .topBarLeading) {
                statusAndBattery
            }
            #endif
            if asSidebar {
                sidebarActions
            } else {
                // The phone's tab bar has Search and Settings of its own: no search here but for `-phoneSearch` (RootView).
                searchAction
                ToolbarItem(placement: .topBarTrailing) { newChatButton }
            }
        }
    }

    /// Whether it is live, and the Mac's battery beside it (a Mac with none shows only the first). Beside a chat it gets
    /// the room the buttons leave and says what fits whole in it: the buttons never give way (SidebarBar).
    @ViewBuilder
    private var statusAndBattery: some View {
        if asSidebar {
            // iOS counts a small fixed item and never the words in it: it sized the bar by the status, and at 280 pt put the
            // search away into a ⋯ of its own (TestFlight 1.1.0, 2027-01-01). The status lies over it, in the room we reckon.
            Color.clear.frame(width: SidebarBar.button, height: 30)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX.rounded() } action: { statusX = $0 }
                .overlay(alignment: .leading) {
                    ViewThatFits(in: .horizontal) {
                        ForEach(SidebarBar.Status.allCases, id: \.self) { statusLine($0).fixedSize() }
                    }
                    .frame(width: SidebarBar.statusRoom(column: barWidth, lead: barLead, folded: foldsActions), alignment: .leading)
                    // In from the bar's own margin to the edge every row under it starts at.
                    .offset(x: max(0, SidebarGrid.edge - barLead))
                }
                // The round buttons beside it do not grow past this either.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        } else {
            statusLine(.full).fixedSize()
        }
    }

    private func statusLine(_ look: SidebarBar.Status) -> some View {
        // Short of the full line there is no room for one more thing: on the same Wi-Fi the dot itself is the Wi-Fi
        // symbol, in the dot's colour. It has its own width, so its edge, not a dot's, is where the rows start.
        let wifi = MacLinkLine.showsWiFi(state: connection.state, route: connection.route)
        return HStack(spacing: look == .full ? 8 : wifi && !look.words ? 4 : 6) {
            if look.words {
                ConnectionPill(state: connection.state, everConnected: connection.everConnected, short: look != .full,
                               wifi: look == .short && wifi)
            } else {
                Group {
                    // The symbol carries 1.5 pt of air at its side: what is seen starts at the edge.
                    if wifi { Image(systemName: "wifi").font(.footnote.weight(.semibold)).padding(.leading, -1.5) } else { Circle().frame(width: 8, height: 8) }
                }
                    .foregroundStyle(ConnectionPill.color(for: connection.state))
                    .transaction { $0.animation = nil }
                    .accessibilityElement()
                    .accessibilityLabel(wifi ? "Connected on the same Wi-Fi"
                                        : ConnectionPill.label(for: connection.state, everConnected: connection.everConnected))
            }
            if connection.state == .connected { MacBatteryBadge(battery: connection.battery, percent: look != .least) }
            // Last, so the room it keeps while hidden (through the relay) is not a hole in the middle.
            if look == .full { SameWiFiIndicator(state: connection.state, route: connection.route) }
        }
    }

    /// What stands left of the status in the bar: a windowed iPad puts the window's own buttons there.
    private var barLead: CGFloat { min(max(statusX - columnX, SidebarBar.margin), 120) }

    private var foldsActions: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-crowdedBar") { return true }
        #endif
        return app.machines.count > 1 || SidebarBar.foldsActions(column: barWidth)
    }

    /// The sidebar's buttons, in one line with the system's own for the column. The search is always there by itself;
    /// New chat and Settings share a ⋯ of ours where they do not fit beside it. Left to iOS, its own ⋯ took whichever
    /// buttons it liked, the search too.
    @ToolbarContentBuilder
    private var sidebarActions: some ToolbarContent {
        searchAction
        if foldsActions {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    newChatButton
                    settingsButton
                    if app.machines.count > 1 { Section("Mac") { machineChoices } }
                } label: { Label("More", systemImage: "ellipsis") }
                .accessibilityLabel("More")
                .accessibilityIdentifier("sidebar-more")
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) { newChatButton }
            ToolbarItem(placement: .topBarTrailing) { settingsButton }
        }
    }

    /// Only where the sidebar was given a search to open.
    @ToolbarContentBuilder
    private var searchAction: some ToolbarContent {
        if let openSearch {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openSearch) { Label("Search every conversation", systemImage: "magnifyingglass") }
                    .accessibilityLabel("Search every conversation")
                    .accessibilityIdentifier("sidebar-search")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
    }

    private var settingsButton: some View {
        Button { openSettings() } label: { Label("Settings", systemImage: "gearshape") }
            .accessibilityLabel("Settings")
    }

    /// Talk to the Mac without picking a project (or a group) first: a fresh conversation in Chats, opened straight away,
    /// the same as the compose button on the Mac's own Chats row.
    private var newChatButton: some View {
        Button {
            if let c = computer { newChat(in: c) }
        } label: {
            // A Label, not a bare picture: in a menu, ours or the ⋯ iOS makes when a bar is short of room, one with
            // nothing to call it opens no menu at all (2026-12-25, an open Duo).
            Label("New chat", systemImage: "square.and.pencil")
        }
        .accessibilityLabel("New chat")
        .disabled(computer == nil || connection.state != .connected || busy)
    }

    private var machineChoices: some View {
        ForEach(app.machines) { machine in
            Button {
                app.switchTo(machine.id)
            } label: {
                if machine.id == connection.machine.id {
                    Label(machine.name, systemImage: "checkmark")
                } else {
                    Text(machine.name)
                }
            }
        }
    }

    private var machineMenu: some View {
        Menu { machineChoices } label: {
            HStack(spacing: 5) {
                Image(systemName: "laptopcomputer")
                Text(connection.machine.name)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
        }
        .accessibilityLabel("Switch Mac, currently \(connection.machine.name)")
    }

    private func sheetsAndAlerts(_ view: some View) -> some View {
        view
        .task(id: connection.state) {
            guard connection.state == .connected else { return }
            // Beside the others: one slow answer does not hold it back.
            async let ahead: Void = connection.loadAheadBehind()
            await connection.loadSplits()
            await loadRoutines()
            await connection.loadWorktrees()
            await ahead
        }
        .refreshable {
            connection.retryNow()
            await connection.refreshTree()
            await connection.loadSplits()
            await loadRoutines()
            await connection.loadWorktrees()
            await connection.loadAheadBehind()
            #if DEBUG
            // `-slowRefresh 4`: a Mac that takes its time, to look at the sidebar while it refreshes.
            let slow = UserDefaults.standard.double(forKey: "slowRefresh")
            if slow > 0 { try? await Task.sleep(for: .seconds(slow)) }
            #endif
        }
        .sheet(item: $addingTo) { group in
            FolderPickerView(connection: connection) { dir in
                Task {
                    await run {
                        let id = try await connection.addWorkspace(groupId: group.id, name: dir.name, path: dir.path)
                        try await startFirstChat(in: id)
                    }
                }
            }
        }
        .alert("Rename conversation", isPresented: Binding(get: { renamingChat != nil }, set: { if !$0 { renamingChat = nil } })) {
            TextField("Title", text: $chatTitle)
            Button("Cancel", role: .cancel) { renamingChat = nil }
            Button("Save") {
                let title = chatTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if let chat = renamingChat, !title.isEmpty {
                    Task { await run { try await connection.renameChat(chatId: chat.id, title: title) } }
                }
                renamingChat = nil
            }
        }
        .sheet(item: $iconFor) { ws in ProjectIconSheet(connection: connection, workspace: ws) }
        #if DEBUG
        // UI tests: `-iconSheet <project id>` opens that project's icon sheet (a hold menu waits minutes on the runner).
        .task {
            guard let id = UserDefaults.standard.string(forKey: "iconSheet") else { return }
            for _ in 0..<20 {
                if let ws = connection.visibleTree.flatMap(\.workspaces).first(where: { $0.id == id }) { iconFor = ws; return }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        #endif
        .alert("Rename project", isPresented: Binding(get: { renamingProject != nil }, set: { if !$0 { renamingProject = nil } })) {
            TextField("Name", text: $projectName)
            Button("Cancel", role: .cancel) { renamingProject = nil }
            Button("Save") {
                let name = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let ws = renamingProject, !name.isEmpty {
                    Task { await run { try await connection.renameWorkspace(id: ws.id, name: name) } }
                }
                renamingProject = nil
            }
        }
        .alert("Rename group", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $groupName)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let g = renaming, !groupName.trimmingCharacters(in: .whitespaces).isEmpty {
                    Task { await run { try await connection.renameGroup(id: g.id, name: groupName) } }
                }
                renaming = nil
            }
        }
        .chatDeleteAlerts(connection, chat: $deletingChat, error: $error)
        .confirmationDialog("Remove \(removing?.name ?? "this project")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let ws = removing { Task { await run { try await connection.removeWorkspace(id: ws.id) } } }
                removing = nil
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text("Its conversations go too. The folder on the Mac stays.") }
        .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    // MARK: Rows (Sidebar.tsx, main.css: .sidebar-dash-row, .sidebar-group-header, .sidebar-item, .routine-tree)

    /// Computer / Chats — the desktop's two non-project rows, at a tap size.
    private func dashRow(_ title: String, icon: String, status: WorkspaceStatus?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).superFont(15).foregroundStyle(Theme.textSecondary).frame(width: 22)
                Text(title).superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary)
                Spacer()
                if let status, status != .idle { StatusIndicator(status: status) }
                Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .disabled(computer == nil)
        .listRowBackground(rowBackground(false))
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 12))
    }

    /// Everything you work in, as on the Mac: open tabs first (their favicons
    /// set them apart), then the projects not in a group. It used to be a
    /// Browse section and an unlabelled one below it — with no tabs open the
    /// Browse header sat on top of the projects and made them read as tabs.
    /// The two ways to add something are two buttons on the one header.
    @ViewBuilder
    private var projectsSection: some View {
        Section {
            ForEach(tabs) { ws in projectRows(ws) }
            ForEach(flatProjects) { ws in projectRows(ws) }
        } header: {
            projectsHeader
        }
    }

    private var flatGroupRecord: WireGroup? { connection.flatGroup }

    private var projectsHeader: some View {
        HStack(spacing: 0) {
            ProjectsHeaderLabel()
            Spacer(minLength: 0)
            Button { newTab() } label: {
                Image(systemName: "globe").superFont(15, weight: .medium).foregroundStyle(Theme.textSecondary)
                    .frame(width: 40, height: addTarget).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(connection.state != .connected)
            .accessibilityLabel("New tab")
            Button { addingTo = flatGroupRecord } label: {
                Image(systemName: "folder.badge.plus").superFont(15, weight: .medium).foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: addTarget, alignment: .trailing).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(connection.state != .connected || flatGroupRecord == nil)
            .accessibilityLabel("Add a project")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 2, leading: SidebarGrid.edge, bottom: 2, trailing: SidebarGrid.edge))
    }

    @ViewBuilder
    private var newGroupSection: some View {
        Section {
            Button { newGroup() } label: {
                Label("New group", systemImage: "plus")
                    .superFont(13.5)
                    .foregroundStyle(Theme.textSecondary)
            }
            .buttonStyle(.hoverPlain)
            .listRowBackground(rowBackground(false))
            ListsFootRows(connection: connection).listRowBackground(rowBackground(false))
        }
    }

    /// Computer's row, gone from the list: the Mac's Today tab replaced it (the Computer's own
    /// conversations still list under Chats). Kept unused for UI tests that open it directly.
    ///
    ///
    /// This file's `body` was 704ms to type-check, five times the next worst in
    /// the app, and that is what kept failing on Xcode Cloud: the limit is a
    /// time limit, so a slower machine gives up where this one does not. Each
    /// piece is named now so no single expression is large.
    @ViewBuilder
    private var machineSection: some View { // swiftlint:disable:this unused_declaration
        Section {
            dashRow("Computer", icon: "desktopcomputer", status: computer?.status) {
                if let c = computer { openProject(c) }
            }
        }
    }


    /// "landing-page · api": the projects of a split's chats, once each, as the
    /// Mac's row names a split that has no name of its own.
    private func splitProjects(_ chats: [WireChat]) -> String {
        var seen: [String] = []
        for chat in chats {
            let name = chat.workspaceId == "__desktop_chat__" ? "Chats"
                : connection.visibleTree.flatMap(\.workspaces).first { $0.id == chat.workspaceId }?.name ?? "Project"
            if !seen.contains(name) { seen.append(name) }
        }
        return seen.joined(separator: " · ")
    }

    /// The Mac's splits. On the phone one opens as a grid of its conversations;
    /// on the iPad it opens as the same windows.
    @ViewBuilder
    private var splitsSection: some View {
        let splits = connection.splits
        if !splits.isEmpty {
            Section {
                ForEach(splits) { split in
                    let chats = split.tiles.compactMap { t in connection.visibleChats.first { $0.id == t.chatId } }
                    Button {
                        if let openSplit { openSplit(split, chats) } else { path.append(SplitRoute(id: split.id)) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "rectangle.split.2x2")
                                .superFont(15).foregroundStyle(Theme.textSecondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(split.name ?? splitProjects(chats))
                                    .superFont(14.5, weight: .medium).lineLimit(1)
                                Text(chats.map { $0.title ?? "New chat" }.joined(separator: " · "))
                                    .superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if chats.contains(where: \.live) { ProgressView().controlSize(.mini) }
                            Text("\(chats.count)").superFont(12).foregroundStyle(Theme.textTertiary)
                        }
                        .frame(minHeight: 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.hoverPlain)
                    .listRowBackground(rowBackground(false))
                    .accessibilityIdentifier("split-row-\(split.id)")
                }
            } header: {
                Text("Splits").font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var chatsSection: some View {
        let chats = connection.looseChats
        Section {
            if !chatsCollapsed {
                ForEach(chats.prefix(Self.chatsShown)) { chat in activityRow(chat, project: nil, compact: true) }
                if chats.count > Self.chatsShown, let c = computer {
                    Button {
                        path.append(WorkspacePanel(kind: .chats, workspace: c))
                    } label: {
                        Text("Show all \(chats.count)")
                            .superFont(13).foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.hoverPlain)
                    .listRowInsets(.leading, 16)
                    .listRowBackground(rowBackground(false))
                }
                if chats.isEmpty {
                    Text("No chats yet.").superFont(13).foregroundStyle(Theme.textTertiary)
                        .listRowBackground(rowBackground(false))
                }
            }
        } header: {
            chatsHeader(count: chats.count)
        }
    }

    private func chatsHeader(count: Int) -> some View {
        HStack(spacing: 0) {
            // The header is the fold: tap it to put the list away, and it
            // says how many are in there while it is.
            Button { chatsCollapsed.toggle() } label: {
                ChatsHeaderLabel(collapsed: chatsCollapsed, count: count)
            }
            .buttonStyle(.hoverPlain)
            .accessibilityLabel(chatsCollapsed ? "Show chats" : "Hide chats")
            Spacer(minLength: 0)
            Button {
                if let c = computer { newChat(in: c) }
            } label: {
                Image(systemName: "square.and.pencil").superFont(15, weight: .medium).foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: addTarget, alignment: .trailing).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(computer == nil || connection.state != .connected || busy)
            .accessibilityLabel("New chat in Chats")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 2, leading: SidebarGrid.edge, bottom: 2, trailing: SidebarGrid.edge))
    }

    /// One project group. Extracted for the same reason as `groupMenu`: the
    /// List was a single expression the type checker would not finish, and it
    /// failed by blaming other files.
    @ViewBuilder
    private func groupSection(_ group: WireGroup) -> some View {
                Section {
                    if !collapsed.contains(group.id) {
                        ForEach(group.workspaces) { ws in projectRows(ws) }
                        if group.workspaces.isEmpty {
                            Button { addingTo = group } label: {
                                Label("Add a project…", systemImage: "plus")
                                    .superFont(13.5).foregroundStyle(Theme.textTertiary)
                            }
                            .buttonStyle(.hoverPlain)
                            .listRowBackground(rowBackground(false))
                        }
                    }
                } header: {
                    sectionHeader(group.name, caret: true, collapsedKey: group.id) { addingTo = group }
                        .contextMenu { groupMenu(for: group) }
                }
    }

    /// Pulled out of the header's `.contextMenu` closure. Inline, with the two
    /// buttons and their async work, the whole `List` became one expression the
    /// type checker gave up on — and it gave up by inventing errors in other
    /// files, which is what Xcode Cloud kept reporting.
    @ViewBuilder
    private func groupMenu(for group: WireGroup) -> some View {
        Button {
            groupName = group.name
            renaming = group
        } label: {
            Label("Rename group", systemImage: "pencil")
        }
        arrangeEntry
        Button(role: .destructive) {
            Task { await run { try await connection.deleteGroup(id: group.id) } }
        } label: {
            Label("Delete group", systemImage: "trash")
        }
    }

    /// The Mac drags projects and groups in its list; here the rows are held for their menus, so it is a list of its own.
    @ViewBuilder
    private var arrangeEntry: some View {
        if connection.listsLevel >= 1 {
            Button { connection.listsState.sheet = .arrange } label: { Label("Arrange projects…", systemImage: "arrow.up.arrow.down") }
        }
    }

    private func sectionHeader(_ title: String, caret: Bool, collapsedKey: String? = nil, add: @escaping () -> Void) -> some View {
        let isCollapsed = collapsedKey.map(collapsed.contains) ?? false
        return HStack(spacing: 2) {
            Button {
                if let key = collapsedKey { toggleGroup(key) }
            } label: {
                GroupHeaderLabel(title: title, caret: caret, collapsed: isCollapsed)
            }
            .buttonStyle(.hoverPlain)
            .disabled(collapsedKey == nil)
            Button(action: add) {
                Image(systemName: "plus").superFont(15, weight: .medium).foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: addTarget, alignment: .trailing).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(connection.state != .connected)
            .accessibilityLabel("Add to \(title)")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 2, leading: SidebarGrid.edge, bottom: 2, trailing: SidebarGrid.edge))
    }

    private var collapsed: Set<String> {
        Set(collapsedRaw.split(separator: "\u{1}").map(String.init))
    }

    private func toggleGroup(_ id: String) {
        var next = collapsed
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        withAnimation(AppMotion.animation(.change)) { collapsedRaw = next.joined(separator: "\u{1}") }
    }

    /// One branch of a project. The conversation is what you look for, so it
    /// reads first; the branch it runs in sits to the right. A row with no chat
    /// yet has nothing to put on the left, so the branch takes that place.
    @ViewBuilder
    private func branchRow(_ wt: WireWorktree, in ws: WireWorkspace, last: Bool = false) -> some View {
        let chat = wt.chatId.flatMap { id in connection.visibleChats.first { $0.id == id } }
        return TreeRow(last: last) {
            Button {
                if let chat { open(chat) } else { showBranch(wt, in: ws) }
            } label: {
                BranchRowLabel(connection: connection, chat: chat, worktree: wt)
            }
            .buttonStyle(.hoverPlain)
            .disabled(chat == nil && (connection.listsLevel < 1 || wt.branch == nil))
            .contextMenu {
                if let chat {
                    // A conversation on a branch is still a conversation: it
                    // pins like any other. Its menu offered only Delete.
                    if let openBeside {
                        Button { openBeside(chat) } label: { Label("Open in Split", systemImage: "rectangle.split.2x1") }
                    }
                    Button { duplicate(chat) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    Button { togglePin(chat) } label: {
                        Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
                    }
                    ListsChatEntries(connection: connection, chat: chat, inList: true)
                    Button(role: .destructive) {
                        deletingChat = chat
                    } label: {
                        Label(deleteLabel(chat), systemImage: "trash")
                    }
                } else if connection.listsLevel >= 1, wt.branch != nil {
                    Button { showBranch(wt, in: ws) } label: { Label("Merge or delete branch…", systemImage: "arrow.triangle.branch") }
                }
            }
        }
        .id(wt.path)
    }


    /// A branch with a folder and no chat: what is on it, to merge or delete.
    private func showBranch(_ wt: WireWorktree, in ws: WireWorkspace) {
        if let b = wt.branch { connection.listsState.sheet = .branch(workspaceId: ws.id, name: b) }
    }

    /// Favorites: the chats you work in, above Projects (the Mac's section), of this workspace only.
    @AppStorage("sidebar.favoritesAll") private var favoritesAll = false
    @ViewBuilder
    private var favoritesSection: some View {
        let favs = connection.favoriteChats
        if !favs.isEmpty {
            let shown = favoritesAll ? favs : Array(favs.prefix(ListRules.favoritesShown))
            let names = connection.projectNames
            Section {
                ForEach(shown) { chat in activityRow(chat, project: names[chat.workspaceId]) }
                if favs.count > ListRules.favoritesShown {
                    Button { favoritesAll.toggle() } label: {
                        Text(favoritesAll ? "Show fewer" : "Show all \(favs.count)").superFont(13).foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.hoverPlain)
                }
            } header: { smallCapsHeader("Favorites") }
        }
    }

    /// A pinned chat's whole point is to be reachable without hunting for its
    /// project first — so in Projects mode it doesn't just sort first within
    /// its own project's branch tree (still nested groups down); it surfaces
    /// here, above every group, the same as Computer/Chats.
    @ViewBuilder
    private var pinnedShortcutsSection: some View {
        let names = connection.projectNames
        let pinned = connection.pinnedChats
        if !pinned.isEmpty {
            // Small caps, like PROJECTS under it and the Mac's own Pinned label.
            Section {
                ForEach(pinned) { chat in activityRow(chat, project: names[chat.workspaceId], pinned: pinned) }
            } header: { smallCapsHeader("Pinned") }
        }
    }

    private func smallCapsHeader(_ title: String) -> some View { SmallCapsHeader(title: title)
        .listRowInsets(EdgeInsets(top: 0, leading: SidebarGrid.edge, bottom: 0, trailing: SidebarGrid.edge)) }

    /// One conversation, the way a message thread reads: who it is with (the
    /// project), what was last said, when, and whether you have read it.
    @ViewBuilder
    private func activityRow(_ chat: WireChat, project: String?, pinned: [WireChat] = [], compact: Bool = false) -> some View {
        Button { open(chat) } label: {
            SidebarChatLabel(connection: connection, chat: chat, project: project, compact: compact)
        }
        .buttonStyle(.hoverPlain)
        // Drag it onto the conversation column to open it beside (iPad split).
        .draggable(chat.id)
        // Under the Chats label, which has the same inset (chatsHeader).
        .listRowInsets(.leading, SidebarGrid.edge)
        // The row for the conversation on screen says so — with the sidebar
        // beside it, "which one am I in" is otherwise unanswerable.
        .listRowBackground(rowBackground(chat.id == openId))
        .contextMenu {
            if let openBeside {
                Button { openBeside(chat) } label: {
                    Label("Open in Split", systemImage: "rectangle.split.2x1")
                }
            }
            Button { duplicate(chat) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Button { togglePin(chat) } label: {
                Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
            }
            Button { chatTitle = chat.title ?? ""; renamingChat = chat } label: {
                Label("Rename", systemImage: "pencil")
            }
            moveMenu(for: chat)
            HistoryChatEntries(connection: connection, chat: chat)
            ListsChatEntries(connection: connection, chat: chat, inList: true)
            // The Mac drags pins into order; a hold menu is the phone's way.
            if let i = pinned.firstIndex(where: { $0.id == chat.id }) {
                if i > 0 {
                    Button { movePin(pinned, from: i, to: i - 1) } label: { Label("Move up", systemImage: "arrow.up") }
                }
                if i < pinned.count - 1 {
                    Button { movePin(pinned, from: i, to: i + 1) } label: { Label("Move down", systemImage: "arrow.down") }
                }
            }
            Button(role: .destructive) {
                deletingChat = chat
            } label: {
                Label(deleteLabel(chat), systemImage: "trash")
            }
        }
    }

    /// "Move to": under another project, or out into Chats. A chat on its own
    /// branch stays with its project.
    @ViewBuilder
    private func moveMenu(for chat: WireChat) -> some View {
        if chat.conductor == nil {
            Button { Task { await run { try await connection.setFavorite(chatId: chat.id, on: !chat.isFavorite) } } } label: {
                Label(chat.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: chat.isFavorite ? "star.slash" : "star")
            }
        }
        MoveToSpaceMenu(connection: connection, from: connection.spaceOf(chat), run: { work in Task { await run(work) } }) { target in
            try await connection.moveChat(chatId: chat.id, toSpace: target)
        }
        movePlainMenu(for: chat)
    }

    @ViewBuilder
    private func movePlainMenu(for chat: WireChat) -> some View {
        let home = "__desktop_chat__"
        let targets = connection.visibleTree.flatMap(\.workspaces)
            .filter { !$0.isBrowser && !$0.isComputer && $0.id != chat.workspaceId && $0.id != home }
        if chat.workspaceId != home || !targets.isEmpty {
            Menu {
                if chat.workspaceId != home {
                    Button { Task { await run { try await connection.moveChat(chatId: chat.id, to: home) } } } label: {
                        Label("Chats", systemImage: "bubble.left")
                    }
                }
                ForEach(targets, id: \.id) { ws in
                    Button { Task { await run { try await connection.moveChat(chatId: chat.id, to: ws.id) } } } label: {
                        Text(ws.name)
                    }
                }
            } label: {
                Label("Move to", systemImage: "folder")
            }
        }
    }

    @ViewBuilder
    private func chatTreeRow(_ chat: WireChat, last: Bool = false) -> some View {
        TreeRow(last: last) {
            Button { open(chat) } label: {
                ChatTreeLabel(connection: connection, chat: chat, open: chat.id == openId)
            }
            .buttonStyle(.hoverPlain)
            .draggable(chat.id)
            .contextMenu {
                if let openBeside {
                    Button { openBeside(chat) } label: {
                        Label("Open in Split", systemImage: "rectangle.split.2x1")
                    }
                }
                Button { duplicate(chat) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                Button { togglePin(chat) } label: {
                    Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
                }
                Button { chatTitle = chat.title ?? ""; renamingChat = chat } label: {
                    Label("Rename", systemImage: "pencil")
                }
                moveMenu(for: chat)
                HistoryChatEntries(connection: connection, chat: chat)
                ListsChatEntries(connection: connection, chat: chat, inList: true)
                Button(role: .destructive) {
                    deletingChat = chat
                } label: {
                    Label(deleteLabel(chat), systemImage: "trash")
                }
            }
        }
    }

    /// A project and, under it, the same tree the desktop shows.
    @ViewBuilder
    private func projectRows(_ ws: WireWorkspace) -> some View {
        // The branches and conversations under it: the same rule the Mac follows (ListOutline).
        let under = connection.projectTree(ws)
        let chats = under.chats
        let mine = routines.filter { $0.workspaceId == ws.id }
        let repos = ws.subrepos ?? []
        let hasTree = !repos.isEmpty || !under.isEmpty || !mine.isEmpty

        // .sidebar-item: status dot, kind icon, 13.5/500 name, branch chip; 7/8 padding, radius 8.
        // The caret folds everything listed under the project. Its repos are
        // a row of their own in that list ("3 repos"), closed until asked for:
        // one caret for both put seventeen repos in among the conversations.
        HStack(spacing: 0) {
        Button { openProject(ws) } label: {
            ProjectRowLabel(connection: connection, ws: ws, chats: chats)
        }
        .buttonStyle(.hoverPlain)
        if hasTree {
            Button { toggleFold(ws.id) } label: {
                FoldCaret(folded: folded.contains(ws.id))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(folded.contains(ws.id) ? "Expand \(ws.name)" : "Collapse \(ws.name)")
        } else {
            // The caret's room kept, so every project's branch chip and unread dot sit in one column.
            Color.clear.frame(width: 32, height: 40).accessibilityHidden(true)
        }
        }
        .listRowBackground(rowBackground(chats.contains { $0.id == openId }))
        .listRowInsets(EdgeInsets(top: 0, leading: SidebarGrid.edge, bottom: 0, trailing: SidebarGrid.edge))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { removing = ws } label: { Label("Remove", systemImage: "xmark") }
        }
        .contextMenu {
            Button { openProject(ws) } label: { Label("Open", systemImage: "arrow.right") }
            // The row is the project's own conversation, so it pins like one —
            // the Mac pins it from the same row.
            if let root = connection.folderChat(of: ws) {
                Button { duplicate(root) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                Button { togglePin(root) } label: {
                    Label(root.isPinned ? "Unpin" : "Pin", systemImage: root.isPinned ? "pin.slash" : "pin")
                }
                if connection.listsLevel >= 1 {
                    if !connection.unread.isUnread(root) {
                        Button { connection.unread.markUnread(root) } label: { Label("Mark as unread", systemImage: "message.badge") }
                    }
                    Button { connection.listsState.clearing = root } label: { Label("Clear chat…", systemImage: "eraser") }
                }
            }
            // Starting a conversation was reachable only by opening the project
            // and finding "+ New chat" inside it, so the menu you get by holding
            // a project offered no way to do the main thing you hold it for.
            Button { newChat(in: ws) } label: { Label("New chat", systemImage: "square.and.pencil") }
            // `chats` leaves the Conductor's own chats out: ask the whole list whether it has a Main.
            if !connection.visibleChats.contains(where: { $0.workspaceId == ws.id && $0.isConductorMain }) {
                // The same start as the sidebar's entry, so a refusal is said, not swallowed.
                Button { startConductor(in: ws) } label: { Label("Start Conductor", systemImage: "square.stack.3d.up") }
            } else if connection.canRemoveConductor {
                Button(role: .destructive) { askRemoveConductor(ws.id) } label: { Label("Remove Conductor…", systemImage: "xmark.circle") }
            }
            Button { projectName = ws.name; renamingProject = ws } label: { Label("Rename", systemImage: "pencil") }
            if !ws.isComputer, connection.canSetProjectIcon {
                Button { iconFor = ws } label: { Label("Change Icon…", systemImage: "photo.badge.plus") }
            }
            if !ws.isComputer {
                MoveToSpaceMenu(connection: connection, from: ws.spaceId, run: { work in Task { await run(work) } }) { target in
                    try await connection.assignProject(ws.id, toSpace: target)
                }
            }
            PanelsProjectEntries(connection: connection, workspace: ws) { path.append($0) }
            if connection.listsLevel >= 1, !ws.isComputer {
                if !ws.isBrowser { arrangeEntry }
                Button { connection.archive(ws, true) } label: { Label("Archive project", systemImage: "archivebox") }
            }
            Button(role: .destructive) { removing = ws } label: { Label("Remove project", systemImage: "xmark") }
        }

        // .routine-tree: one spine down the left, an elbow into every row.
        // Each row is a real List row — see TreeRow for why.
        if hasTree, !folded.contains(ws.id) {
            // Whose elbow the spine stops at.
            let nonMain = under.branches, loose = under.loose
            let treeEndsInRepos = mine.isEmpty && loose.isEmpty && nonMain.isEmpty
            Group {
                if !repos.isEmpty {
                    TreeRow(last: treeEndsInRepos && !reposOpen.contains(ws.id)) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right").superFont(9, weight: .semibold)
                                .foregroundStyle(Theme.textTertiary)
                                .rotationEffect(.degrees(reposOpen.contains(ws.id) ? 90 : 0))
                            Text("\(repos.count) \(repos.count == 1 ? "repo" : "repos")").lineLimit(1)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(ws.id) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel(reposOpen.contains(ws.id) ? "Hide repos" : "Show \(repos.count) repos")
                    }
                }
                if !repos.isEmpty && reposOpen.contains(ws.id) {
                        ForEach(repos) { r in
                            TreeRow(depth: 2, last: treeEndsInRepos && r.path == repos.last?.path) {
                                HStack(spacing: 6) {
                                    Image(systemName: "chevron.left.forwardslash.chevron.right").superFont(10).foregroundStyle(Theme.textTertiary)
                                    Text(r.name).lineLimit(1)
                                    Spacer()
                                    if selectedRepo == r.path {
                                        Button { startSession(groupId: groupId(of: ws), repo: r) } label: {
                                            Text("Start session →").superFont(11, weight: .semibold)
                                                .padding(.horizontal, 8).padding(.vertical, 3)
                                                .background(Theme.accent, in: Capsule()).foregroundStyle(Theme.accentFg)
                                        }
                                        .buttonStyle(.borderless)
                                    } else if r.cloning == true {
                                        Text("cloning…").superFont(10.5).foregroundStyle(Theme.textTertiary)
                                    } else if let b = r.branch, !b.isEmpty {
                                        Text("⎇ \(b)").superFont(10.5).foregroundStyle(Theme.textTertiary)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture { selectedRepo = selectedRepo == r.path ? nil : r.path }
                            }
                        }
                    }
                // A project holds many conversations; show them only once there's a
                // choice to make, so a single-chat project stays as quiet as before.
                // One row per branch, main first, the way the Mac lists them.
                // A branch is a copy of the project with a conversation in it;
                // a chat with no branch yet is just a conversation, and says so.
                // Only the extras. The folder's own conversation is the
                // project row above; listing it here too drew the root as
                // one more branch underneath itself.
                ForEach(nonMain) { wt in
                    branchRow(wt, in: ws,
                              last: mine.isEmpty && loose.isEmpty && wt.path == nonMain.last?.path)
                }
                ForEach(loose) { chat in
                    chatTreeRow(chat, last: mine.isEmpty && chat.id == loose.last?.id)
                }
                ForEach(mine) { r in
                    TreeRow(last: r.id == mine.last?.id) {
                        NavigationLink(value: WorkspacePanel(kind: .routines, workspace: ws)) {
                            HStack(spacing: 6) {
                                Circle().fill(r.lastRunStatus == "running" ? Theme.working : Theme.textTertiary).frame(width: 6, height: 6)
                                Text(r.prompt).lineLimit(1)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.hoverPlain)
                        .opacity(r.isEnabled ? 1 : 0.5)
                    }
                }
            }
        }
    }

    // MARK: Actions (the desktop's, one for one)

    /// setActive(ws.id): the project opens on the conversation it is on — the
    /// most recent one, or a fresh one when it has none yet.
    /// Navigate into a project: its most recent chat, or a freshly created one
    /// if it has none. `async throws` so every caller composes it under ONE
    /// `run()` — this used to spawn its own `Task { await run { ... } } }`
    /// nested inside whatever `run()` the caller (startSession, newTab) was
    /// already inside. `run()`'s re-entrancy guard is one shared `busy` flag,
    /// so the inner call could see it still `true` from the outer one and
    /// silently do nothing — the first tap created the project but never
    /// created or opened a chat for it, with no error shown; a second tap
    /// (retrying "nothing happened") created a SECOND chat, which is what
    /// showed up as two sessions after a restart pulled a fresh chat list.
    /// The project row is the conversation in the folder itself — the Mac draws
    /// it that way, so tapping it opens that chat rather than whichever was
    /// touched last. The branches are the rows underneath.
    ///
    /// It opens; it does not create. Tapping a project to look at it used to
    /// leave a new empty conversation behind whenever the phone could not find
    /// one to open, which is every tap on a project whose chats had not arrived
    /// yet. A conversation appears when you tap "+ New chat" and at no other
    /// time.
    /// Nothing in here waits on the Mac. Opening a project used to ask it which
    /// copies of the project exist, inside `run`, which holds a lock for the
    /// whole sidebar — so on a phone whose socket was down, one tap on a folder
    /// swallowed every other tap for the thirty seconds it took that request to
    /// time out. It looked exactly like the app had frozen, and on an iPad,
    /// where the sidebar never goes away, it looked like it had frozen for good.
    private func openProject(_ ws: WireWorkspace) {
        if let c = connection.chatOpened(by: ws) { open(c); return }
        // Nothing to open. Show the list, which is where "+ New chat" is.
        // Opening a project must never make a conversation by itself — a chat
        // appears when you ask for one, and nowhere else.
        path.append(WorkspacePanel(kind: .chats, workspace: ws))
    }

    /// The conversation a project you just added opens with.
    ///
    /// Opening a project you already have never makes one — looking at
    /// something should not leave a chat behind. But ADDING one is not looking,
    /// it is asking to work on it, and landing on an empty list with a
    /// "+ New chat" to press is a step nobody wanted.
    private func startFirstChat(in workspaceId: String) async throws {
        open(try await connection.firstChat(in: workspaceId))
    }

    /// newTab(): a browser project in the tabs group, opened at once.
    private func newTab() {
        Task {
            await run {
                let id = try await connection.createBrowserTab()
                guard let ws = connection.tree.flatMap(\.workspaces).first(where: { $0.id == id }) else {
                    throw RpcError(code: "not-found", message: "The Mac did not return the new tab. Try again.")
                }
                open(try await connection.firstChat(in: ws.id))
            }
        }
    }

    /// A conversation on this project, opened right away.
    ///
    /// Not `root: true`: the project row already opens the folder's own chat, so
    /// the thing this menu is for is a *second* conversation — which on the Mac
    /// is one that takes its own copy of the project.
    /// The conversation's name, in the menu that is covering its row.
    ///
    /// A context menu on iOS opens ON TOP of the thing it acts on, so the row
    /// you are deleting is the one you can no longer read. With several
    /// conversations under a project, "Delete conversation" could mean any of
    /// them. Clipped, because a menu as wide as a long title is its own problem.
    private func deleteLabel(_ chat: WireChat) -> String {
        let title = (chat.title ?? "New chat").trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = title.count > 32 ? title.prefix(32) + "\u{2026}" : Substring(title)
        return "Delete \u{201C}\(shown)\u{201D}"
    }

    private func movePin(_ pinned: [WireChat], from: Int, to: Int) {
        var ids = pinned.map(\.id)
        ids.insert(ids.remove(at: from), at: to)
        Task { await run { try await connection.reorderPinned(chatIds: ids) } }
    }

    /// A copy of the conversation, opened.
    private func duplicate(_ chat: WireChat) {
        Task {
            await run {
                let id = try await connection.duplicateChat(chatId: chat.id)
                if let c = connection.visibleChats.first(where: { $0.id == id }) { open(c) }
            }
        }
    }

    private func togglePin(_ chat: WireChat) {
        Task { await run { try await connection.pinChat(chatId: chat.id, pinned: !chat.isPinned) } }
    }

    private func newChat(in ws: WireWorkspace) {
        Task {
            await run {
                let chatId = try await connection.createChat(workspaceId: ws.id)
                open(try connection.chatToOpen(chatId))
            }
        }
    }

    private func newGroup() { Task { await run { try await connection.createGroup(name: "New group") } } }

    /// openFolderAsProject(groupId, name, path): focus if open, else add and open.
    private func startSession(groupId: String, repo: WireSubrepo) {
        selectedRepo = nil
        Task {
            await run {
                let id = try await connection.addWorkspace(groupId: groupId, name: repo.name, path: repo.path)
                try await startFirstChat(in: id)
            }
        }
    }

    private func groupId(of ws: WireWorkspace) -> String {
        connection.visibleTree.first { $0.workspaces.contains { $0.id == ws.id } }?.id ?? groups.first?.id ?? ""
    }

    private func toggleFold(_ id: String) {
        var next = folded
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        withAnimation(AppMotion.animation(.change)) { foldedRaw = next.joined(separator: "\u{1}") }
    }

    private func toggle(_ id: String) {
        var next = reposOpen
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        withAnimation(AppMotion.animation(.change)) { reposOpenRaw = next.joined(separator: "\u{1}") }
    }

    private func loadRoutines() async {
        routines = (try? await connection.listRoutines()) ?? []
    }

    private func run(_ work: () async throws -> Void) async {
        guard !busy else {
            self.error = "Another action is still waiting for the Mac. Try again in a moment."
            return
        }
        busy = true
        defer { busy = false }
        do { try await work(); Haptics.tap() } catch { self.error = error.localizedDescription; Haptics.warning() }
    }
}

/// The sidebar's bar beside a chat, in points: what the buttons take and what is left for the status.
enum SidebarBar {
    /// The bar's own space at either side.
    static let margin: CGFloat = 10
    static let button: CGFloat = 45
    /// Between two round buttons.
    static let gap: CGFloat = 11
    /// Between the status and the first button, at the least.
    static let clear: CGFloat = 8

    /// What the status says, the most first: the first that fits whole is shown.
    /// The same-Wi-Fi icon has a place of its own only beside the words; without them the dot turns into it.
    enum Status: CaseIterable {
        case full, short, dot, least
        var words: Bool { self == .full || self == .short }
    }

    /// New chat and Settings in a ⋯ of ours. Beside the search they fit only a wide column: at the usual 320 iOS folded
    /// them into a ⋯ of its own (seen on an iPad, 2027-01-01), and the status had lost its words for nothing.
    static func foldsActions(column: CGFloat) -> Bool { column < 380 }

    /// The search, then ⋯ or New chat and Settings in one capsule, then the system's button for the column.
    static func buttons(folded: Bool) -> CGFloat { button + gap + (folded ? button : 106) + gap + button }

    static func statusRoom(column: CGFloat, lead: CGFloat, folded: Bool) -> CGFloat {
        max(8, column - max(SidebarGrid.edge, lead) - buttons(folded: folded) - margin - clear)
    }
}

/// Files / Todo / Routines behind a project, pushed from its bar.

struct WorkspacePanel: Hashable {
    enum Kind: Hashable { case files, board, routines, chats, conductor, contacts, builds }
    let kind: Kind
    let workspace: WireWorkspace
    /// Conductor: pulse this agent's row when the list opens (a receipt in Main was tapped).
    var cue: String? = nil
}

/// Pick a folder on the Mac, the way the desktop's "+" opens a folder dialog.
struct FolderPickerView: View {
    let connection: Connection
    let pick: (WireDir) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var current: String?
    @State private var dirs: [WireDir] = []
    @State private var crumbs: [String] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if loading {
                    HStack { ProgressView(); Text("Reading the Mac…").foregroundStyle(.secondary) }
                }
                if let cur = current, !loading {
                    Section {
                        Button {
                            pick(WireDir(name: (cur as NSString).lastPathComponent, path: cur, repo: false)); dismiss()
                        } label: { Label("Use this folder", systemImage: "checkmark.circle") }
                    } header: { Text(cur.replacingOccurrences(of: NSHomeDirectory(), with: "~")).textCase(nil) }
                }
                ForEach(dirs) { d in
                    Button { Task { await load(d.path) } } label: {
                        HStack(spacing: 10) {
                            Image(systemName: d.repo ? "chevron.left.forwardslash.chevron.right" : "folder.fill")
                                .foregroundStyle(d.repo ? Theme.textSecondary : Theme.needsYou).frame(width: 20)
                            Text(d.name).foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right").superFont(12, weight: .semibold).foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Add a project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if crumbs.count > 1 {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { Task { crumbs.removeLast(); await load(crumbs.last, push: false) } } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("Up one folder")
                    }
                }
            }
            .task { await load(nil) }
            .alert("Couldn't read that folder", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
    }

    private func load(_ path: String?, push: Bool = true) async {
        loading = true
        defer { loading = false }
        do {
            let r = try await connection.listDirs(path: path)
            current = r.path
            dirs = r.dirs
            if push { crumbs.append(r.path) }
        } catch { self.error = error.localizedDescription }
    }
}

extension EnvironmentValues {
    /// The composer is in a split window (see RootView.tileView): the mini
    /// composer, its settings in the agent logo's menu.
    @Entry var compactComposer: Bool = false
    /// The chat is a window of the iPad's split: no navigation bar of its
    /// own, so its ⋯ menu sits in the window's corner.
    @Entry var inSplitTile: Bool = false
    /// The Conductor's agents column is on screen beside this chat (iPad, an unfolded foldable, a wide landscape):
    /// the chat's own "Conducting N agents" card would only repeat it, so it steps aside.
    @Entry var agentsBeside: Bool = false
    /// The chat is an agent opened in the Conductor's right pane (iPad): the window's one navigation bar belongs to
    /// the Conductor's chat, so this one draws its own header (Back, title, pin, ⋯) and adds nothing to that bar.
    /// The action is the header's Back.
    @Entry var conductorPaneBack: (() -> Void)? = nil
    /// Open a Conductor's agent the one way (RootView.openAgent): with its project's agents list under it, so its
    /// Back goes to All agents, from a sidebar card, Today, search or anywhere else a list names an agent.
    @Entry var openConductorAgent: ((WireChat) -> Void)? = nil
    /// The sidebar is on screen beside this column (iPad): it already says when the Mac is away, so a
    /// conversation does not float a second "Mac asleep" of its own.
    @Entry var sidebarBeside: Bool = false
}

/// The Mac's battery, small, beside its name: a glyph (a bolt while it is on the
/// charger) and the percent. Nothing for a Mac with no battery.
struct MacBatteryBadge: View {
    let battery: WireBattery?
    /// The number beside the glyph; VoiceOver says it either way.
    var percent = true

    var body: some View {
        if let b = battery {
            HStack(spacing: 2) {
                Image(systemName: symbol(b))
                    .symbolRenderingMode(.hierarchical)
                if percent { Text("\(b.percent)%").monospacedDigit().lineLimit(1) }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(b.percent <= 20 && !b.pluggedIn ? Theme.danger : Theme.textSecondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Mac battery \(b.percent) percent\(b.pluggedIn ? ", charging" : "")")
            .accessibilityIdentifier("mac-battery")
        }
    }

    private func symbol(_ b: WireBattery) -> String {
        if b.pluggedIn { return "battery.100.bolt" }
        switch b.percent {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

/// The sidebar's own sticky foot, as on the Mac ("make the bottom part nicer please. like its own nice
/// sticky bottom"): one calm panel pinned to the bottom with usage in it. Black and grey: a faint tint and
/// edge, the list fading out above it. (The workspaces moved to the top left on 2026-12-22.)
struct SidebarFootPanel: View {
    let connection: Connection
    var chatId: String?

    var body: some View {
        let usage = UsageFooter.shows(connection, chatId: chatId)
        // Always in the tree (it reads usage); draws nothing until there is an account to show.
        UsageFooter(connection: connection, chatId: chatId, inPanel: true)
            .background {
                if usage {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.hover.opacity(0.7))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.border, lineWidth: 0.5))
                }
            }
            .padding(.horizontal, 12).padding(.top, usage ? 6 : 0).padding(.bottom, usage ? 8 : 0)
            .background(Theme.panel)
            .modifier(FootFade(on: usage))
    }
}

/// The list fades out above a foot on the panel instead of stopping at a rule.
struct FootFade: ViewModifier {
    var on = true
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if on {
                LinearGradient(colors: [Theme.panel.opacity(0), Theme.panel], startPoint: .top, endPoint: .bottom)
                    .frame(height: 18).offset(y: -18).allowsHitTesting(false)
            }
        }
    }
}

/// Keeps the sidebar's sticky foot in sight above the keyboard (2026-12-22, the person, an iPad photo: "when keyboard
/// show up it covers it. Can we have it sticky"). The sidebar ignores the keyboard on purpose (the list must not
/// squeeze for a keyboard that belongs to the chat beside it), so the foot sat under it. It lifts by exactly the part
/// the keyboard covers, measured against the window, and only that: a keyboard that ends beside the column (a split
/// keyboard, the Mac-style strip off to the side) or a phone's own chat keyboard changes nothing. As the list's bottom
/// inset it takes the rows' last line up with it, so nothing runs under it.
struct AboveKeyboard: ViewModifier {
    @State private var keyboard: CGRect = .null
    @State private var bottom: CGFloat = 0
    @State private var span: ClosedRange<CGFloat> = 0...0

    private var lift: CGFloat {
        guard !keyboard.isNull, keyboard.minX < span.upperBound, keyboard.maxX > span.lowerBound else { return 0 }
        return max(0, bottom - keyboard.minY)
    }

    func body(content: Content) -> some View {
        content
            .padding(.bottom, lift)
            // The band the foot rose from is the sidebar's surface: rows never show through under it.
            .background(alignment: .bottom) { Theme.panel.frame(height: lift) }
            // Measured with the lift inside it: the foot's own bottom stays the column's, whatever the lift.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { f in
                bottom = f.maxY
                span = f.minX...max(f.minX, f.maxX)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
                let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
                let inWindow = window.map { $0.convert(end, from: $0.screen.coordinateSpace) } ?? end
                let gone = inWindow.minY >= (window?.bounds.height ?? UIScreen.main.bounds.height) - 1
                withAnimation(.easeOut(duration: Self.duration(note))) { keyboard = gone ? .null : inWindow }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { note in
                withAnimation(.easeOut(duration: Self.duration(note))) { keyboard = .null }
            }
            #if DEBUG
            // `-fakeKeyboard 400` (UI tests): a keyboard that tall across the window's bottom, for simulators that
            // only show a hardware keyboard's strip.
            .task {
                let h = UserDefaults.standard.double(forKey: "fakeKeyboard")
                guard h > 0 else { return }
                try? await Task.sleep(for: .seconds(1.5))
                guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
                withAnimation(.easeOut(duration: 0.25)) {
                    keyboard = CGRect(x: 0, y: w.bounds.height - h, width: w.bounds.width, height: h)
                }
            }
            #endif
    }

    private static func duration(_ note: Notification) -> Double {
        (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
    }
}
