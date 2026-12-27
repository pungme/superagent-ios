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
    /// The tabs have a Search tab of their own; the drawer search is the iPad's.
    var showsSearch = true
    /// Drawn as the iPad's sidebar, beside a conversation. Said by the layout
    /// rather than read from the size class: a split view's sidebar column
    /// reports compact, the same as a phone, so it could not tell.
    var asSidebar = false
    /// The iPad's split view: put a conversation beside the one on screen.
    /// nil on the phone, which shows one conversation at a time.
    var openBeside: ((WireChat) -> Void)? = nil
    /// The iPad: open all of a Mac split's conversations as windows. nil on the
    /// phone, where a split opens as a grid.
    var openSplit: (([WireChat]) -> Void)? = nil
    @Environment(AppState.self) private var app

    /// The column's width: what its bar has room for.
    @State private var barWidth: CGFloat = 0
    @State private var routines: [WireRoutine] = []
    /// Each project's Conductor: how many agents, who needs you. Looked at again every few seconds.
    @State private var conductors: [WireConductorOverview] = []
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
    @State private var worktrees: [String: [WireWorktree]] = [:]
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
    private static let chatsShown = 6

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
    @State private var query = ""
    /// The search box is in use.
    @State private var searching = false
    @State private var hits: [WireSearchHit] = []

    private static let tabsGroup = "__tabs"
    /// Projects under no group: the Mac draws them with no header, so does this.
    private static let flatGroup = "__flat"
    private var computer: WireWorkspace? { connection.visibleTree.first { $0.id == "computer" }?.workspaces.first }
    private var tabs: [WireWorkspace] { connection.visibleTree.first { $0.name == Self.tabsGroup }?.workspaces ?? [] }
    private var groups: [WireGroup] {
        connection.visibleTree.filter {
            $0.id != "computer" && $0.name != Self.tabsGroup && $0.name != Self.flatGroup
        }
    }
    private var flatProjects: [WireWorkspace] {
        connection.visibleTree.first { $0.name == Self.flatGroup }?.workspaces ?? []
    }

    var body: some View {
        sheetsAndAlerts(listView)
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
        Task {
            do {
                try await connection.conductorEnable(workspaceId: ws.id)
                conductors = await connection.conductorOverview()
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
                let next = await connection.conductorOverview()
                withAnimation(.snappy(duration: 0.25)) {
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
                let next = await connection.conductorOverview()
                withAnimation(.snappy(duration: 0.25)) { conductors = next }
                if !ok { self.error = "The Conductor can no longer be put back. Start a new one from the project." }
            } catch { self.error = error.localizedDescription }
        }
    }

    private func pollConductors() async {
        while !Task.isCancelled {
            if connection.state == .connected {
                let next = await connection.conductorOverview()
                if next != conductors { conductors = next }
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// The rows to show: what the Mac's overview said, else read from the chat list (which the phone already holds,
    /// so the section is there at launch and while the Mac is away, not only after the first answer).
    private var conductorRows: [WireConductorOverview] {
        let scoped = connection.inCurrentSpace(conductors)
        return scoped.isEmpty ? connection.conductorRowsFromChats() : scoped
    }

    /// Own section like Pinned and Projects. Never silently nothing: a Mac with a Conductor lists its projects, one
    /// without gets an invitation to start one, an older one is told to update, and one not heard from yet says so.
    ///
    /// ONE Section whatever it shows, its rows switching inside it: two different Sections in its place (the project
    /// rows, then the "Start Conductor" line once the last Conductor was removed) crashed the list
    /// ("invalid number of items in section 0", 2026-12-01).
    @ViewBuilder
    private var conductorSection: some View {
        // The Mac's order is the person's (dragged in its sidebar, ⌃⌥⌘↑/↓): keep it. Rows read from the chat
        // list alone have no order, so those put who needs you first.
        let rows = conductors.isEmpty
            ? conductorRows.sorted { ($0.needsYou, $0.working, $0.total) > ($1.needsYou, $1.working, $1.total) }
            : conductorRows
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
            HStack(spacing: 10) {
                Image(systemName: { if case .update = entry { return "arrow.down.circle" } else { return "square.stack.3d.up" } }())
                    .superFont(15).foregroundStyle(Theme.textSecondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.title).superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                    Text(line.detail).superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .listRowBackground(rowBackground(false))
        // The chat rows under it keep a 7 pt unread-dot column before their icon: room for it here too, so the
        // icons and titles of every section line up.
        .listRowInsets(EdgeInsets(top: 2, leading: 26, bottom: 2, trailing: 12))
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
            .listRowInsets(EdgeInsets(top: 3, leading: asSidebar ? 10 : 16, bottom: 3, trailing: asSidebar ? 10 : 12))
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
        Button { withAnimation(.snappy(duration: 0.2)) { conductorOpen.toggle() } } label: {
            HStack(spacing: 6) {
                ConductorMark().frame(width: 12, height: 12).foregroundStyle(Theme.textTertiary)
                Text("Conductor").font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                    .foregroundStyle(Theme.textSecondary)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textTertiary)
                    .rotationEffect(.degrees(conductorOpen ? 0 : -90))
                if !conductorOpen { Text("\(rows.count)").font(.footnote).monospacedDigit().foregroundStyle(Theme.textTertiary) }
                Spacer(minLength: 4)
                if needs > 0 { ConductorNeedsBadge(needs: needs) }
            }
            .frame(minHeight: 36).contentShape(Rectangle())
            .background { if PullProbe.on { PullProbe.Mark(isRow: false) } }
        }
        .buttonStyle(.plain).textCase(nil)
        .padding(.top, SectionHeaderTuck.top)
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
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                searchSection
            } else {
                conductorSection
                splitsSection
                pinnedShortcutsSection
                favoritesSection
                chatsSection
                projectsSection
                ForEach(groups) { group in groupSection(group) }
                newGroupSection
            }
            }
            .listRowSeparator(asSidebar ? .hidden : .automatic)
            .listSectionSeparator(asSidebar ? .hidden : .automatic)
        }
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
        .animation(.easeInOut(duration: 0.2), value: connection.state == .connected)
        // The workspace on screen, top left like a profile, as on the Mac: always in reach, never
        // scrolled away with the list.
        .safeAreaInset(edge: .top, spacing: 0) {
            if connection.currentSpace != nil, !rowStepsAside {
                SpaceSwitcherRow(connection: connection) { work in Task { await run(work) } }
                    .background { if PullProbe.on { PullProbe.Mark() } }
                    .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 6)
                    .background(Theme.panel)
            }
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
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { barWidth = $0 }
        .navigationTitle(connection.machine.name)
        // A large title needs a phone's width to breathe; in an iPad's sidebar
        // column it truncates the Mac's name to make room for itself. Keep the
        // multi-Mac title inline on phones too: a large title's menu only becomes
        // reachable after scrolling, while this toolbar control is always there. And with workspaces the
        // one on screen stands where the large title was. In any sidebar column: an open iPhone Duo's is no regular
        // width, and its large title came and went with the chat's keyboard.
        .navigationBarTitleDisplayMode(asSidebar || connection.currentSpace != nil || app.machines.count > 1 || width == .regular ? .inline : .large)
        .toolbar {
            if app.machines.count > 1 {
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
            // Talk to the Mac without picking a project (or a group) first: a
            // fresh conversation in Chats, opened straight away — the same as
            // the compose button on the Mac's own Chats row.
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if let c = computer { newChat(in: c) }
                } label: {
                    // A Label, not a bare picture: when the bar is short of room iOS folds its buttons into a ⋯ of
                    // its own, and one with nothing to call them opens no menu at all (2026-12-25, an open Duo).
                    Label("New chat", systemImage: "square.and.pencil")
                }
                .accessibilityLabel("New chat")
                .disabled(computer == nil || connection.state != .connected || busy)
            }
        }
    }

    /// Whether it is live, and the Mac's battery beside it (a Mac with none shows only the first).
    private var statusAndBattery: some View {
        HStack(spacing: 8) {
            if roomyBar {
                ConnectionPill(state: connection.state, everConnected: connection.everConnected)
            } else {
                Circle().fill(ConnectionPill.color(for: connection.state)).frame(width: 8, height: 8)
                    .accessibilityElement()
                    .accessibilityLabel(ConnectionPill.label(for: connection.state, everConnected: connection.everConnected))
            }
            if connection.state == .connected, roomyBar || barWidth >= 310 { MacBatteryBadge(battery: connection.battery) }
        }
        .fixedSize()
    }

    /// Room in the bar for the words beside the gear and New chat. In an unfolded iPhone Duo's sidebar "Live" and the
    /// battery took it, and iOS folded both buttons into a ⋯ that opened nothing (2026-12-25: "3 dot menu still not
    /// working"). There the state is its dot, and the list's foot says anything but connected in words
    /// (`ConnectionFloat`). An iPad's bar has room for all of it.
    private var roomyBar: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-crowdedBar") { return true }
        #endif
        return !asSidebar || UIDevice.current.userInterfaceIdiom != .phone || barWidth >= 380
    }

    private var machineMenu: some View {
        Menu {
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
        } label: {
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

    /// An iPhone (the open Duo) hides the toolbar while searching: the search box moves up, and the workspace row jumped there
    /// before it, under the box. The search covers every workspace, so the row leaves meanwhile. On an iPad nothing moves.
    private var rowStepsAside: Bool { searching && UIDevice.current.userInterfaceIdiom == .phone }

    @ViewBuilder
    private func searchableIfWanted(_ view: some View) -> some View {
        if showsSearch {
            // Always shown, not `.automatic`: on an iPhone (the open Duo) that one lets the pull-to-refresh spinner into the
            // navigation bar and moves this box down with the finger, across the workspace row, which stays pinned
            // (2026-12-25). Always shown, the spinner stays in the list and the box and the row stay put.
            view.searchable(text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always), prompt: Self.searchPrompt(for: typeSize))
        } else {
            view
        }
    }

    /// UISearchBar reserves a fixed width for its icon and clear button, and at
    /// `.xxxLarge` — the largest NON-accessibility size, reached well before
    /// `isAccessibilitySize` — what's left is too narrow for "Search every
    /// conversation" to lay out at all, so it renders no placeholder rather than
    /// truncating it. The rest of the sidebar already scales fine at that size;
    /// only the search bar's own placeholder needs the shorter word.
    static func searchPrompt(for size: DynamicTypeSize) -> String {
        size >= .xxLarge ? "Search" : "Search every conversation"
    }

    private func sheetsAndAlerts(_ view: some View) -> some View {
        searchableIfWanted(view)
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { hits = []; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            hits = (try? await connection.searchChats(q)) ?? []
        }
        .task(id: connection.state) {
            guard connection.state == .connected else { return }
            await connection.loadSplits()
            await loadRoutines()
            await loadWorktrees()
        }
        .refreshable {
            connection.retryNow()
            await connection.refreshTree()
            await connection.loadSplits()
            await loadRoutines()
            await loadWorktrees()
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

    private var flatGroupRecord: WireGroup? { connection.visibleTree.first { $0.name == Self.flatGroup } }

    private var projectsHeader: some View {
        HStack(spacing: 0) {
            Text("Projects").font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                .foregroundStyle(Theme.textSecondary)
                .frame(minHeight: 36)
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
                    .frame(width: 44, height: addTarget).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(connection.state != .connected || flatGroupRecord == nil)
            .accessibilityLabel("Add a project")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 4))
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

    /// The conversations that belong to no project, listed where the Mac lists
    /// them: above Projects, newest first. It used to be one "Chats" row that
    /// opened a list — a tap to find out whether the chat you wanted was there.
    /// Pinned ones are already under Pinned.
    private var looseChats: [WireChat] {
        guard let c = computer else { return [] }
        return connection.visibleChats
            .filter { $0.workspaceId == c.id && !$0.isPinned }
            .sorted { $0.updatedAt > $1.updatedAt }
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
                        if let openSplit { openSplit(chats) } else { path.append(SplitRoute(id: split.id)) }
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
        let chats = looseChats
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
                HStack(spacing: 6) {
                    Text("Chats").font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                        .foregroundStyle(Theme.textSecondary)
                    if chatsCollapsed, count > 0 {
                        Text("\(count)").font(.footnote).foregroundStyle(Theme.textTertiary)
                    }
                    Image(systemName: "chevron.right").superFont(10, weight: .semibold)
                        .foregroundStyle(Theme.textTertiary)
                        .rotationEffect(.degrees(chatsCollapsed ? 0 : 90))
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .accessibilityLabel(chatsCollapsed ? "Show chats" : "Hide chats")
            Spacer(minLength: 0)
            Button {
                if let c = computer { newChat(in: c) }
            } label: {
                Image(systemName: "square.and.pencil").superFont(15, weight: .medium).foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: addTarget).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(computer == nil || connection.state != .connected || busy)
            .accessibilityLabel("New chat in Chats")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 4))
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
        Button(role: .destructive) {
            Task { await run { try await connection.deleteGroup(id: group.id) } }
        } label: {
            Label("Delete group", systemImage: "trash")
        }
    }

    private func sectionHeader(_ title: String, caret: Bool, collapsedKey: String? = nil, add: @escaping () -> Void) -> some View {
        let isCollapsed = collapsedKey.map(collapsed.contains) ?? false
        return HStack(spacing: 2) {
            Button {
                if let key = collapsedKey { toggleGroup(key) }
            } label: {
                HStack(spacing: 5) {
                    if caret {
                        Image(systemName: "chevron.right").superFont(10, weight: .bold)
                            .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                            .foregroundStyle(Theme.textTertiary).frame(width: 12)
                    }
                    Text(title).font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(collapsedKey == nil)
            Button(action: add) {
                Image(systemName: "plus").superFont(15, weight: .medium).foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: addTarget).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(connection.state != .connected)
            .accessibilityLabel("Add to \(title)")
        }
        .textCase(nil)
        .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 4))
    }

    private var collapsed: Set<String> {
        Set(collapsedRaw.split(separator: "\u{1}").map(String.init))
    }

    private func toggleGroup(_ id: String) {
        var next = collapsed
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        withAnimation(.easeOut(duration: 0.18)) { collapsedRaw = next.joined(separator: "\u{1}") }
    }

    /// Conversations with no branch of their own yet, and none of the copies
    /// git knows about. A chat waiting for its first message is one of these;
    /// so is one whose copy has been merged away.
    private func chatsWithoutBranch(_ ws: WireWorkspace, trees: [WireWorktree]) -> [WireChat] {
        let claimed = Set(trees.compactMap(\.chatId))
        return connection.visibleChats
            .filter { $0.workspaceId == ws.id && !claimed.contains($0.id) && $0.conductor == nil }
            .sorted { $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned }
    }

    /// One branch of a project. The conversation is what you look for, so it
    /// reads first; the branch it runs in sits to the right. A row with no chat
    /// yet has nothing to put on the left, so the branch takes that place.
    @ViewBuilder
    private func branchRow(_ wt: WireWorktree, in ws: WireWorkspace, last: Bool = false) -> some View {
        let chat = wt.chatId.flatMap { id in connection.visibleChats.first { $0.id == id } }
        return TreeRow(last: last) {
            Button {
                if let chat { open(chat) }
            } label: {
                HStack(spacing: 7) {
                    if chat?.live == true { ProgressView().controlSize(.mini) }
                    if let chat {
                        Text(chat.displayTitle).lineLimit(1)
                    } else {
                        Text("⎇ " + wt.label).lineLimit(1).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 6)
                    if chat != nil, let b = wt.branch, !b.isEmpty {
                        Text(wt.main ? b : "⎇ " + b)
                            .superFont(10.5)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                    } else if chat == nil {
                        Text("no chat yet").superFont(10.5).foregroundStyle(Theme.textTertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(chat == nil)
            .contextMenu {
                if let chat {
                    // A conversation on a branch is still a conversation: it
                    // pins like any other. Its menu offered only Delete.
                    Button { duplicate(chat) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                    Button { togglePin(chat) } label: {
                        Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
                    }
                    Button(role: .destructive) {
                        deletingChat = chat
                    } label: {
                        Label(deleteLabel(chat), systemImage: "trash")
                    }
                }
            }
        }
        .id(wt.path)
    }


    /// Favorites: the chats you work in, above Projects (the Mac's section), of this workspace only.
    @AppStorage("sidebar.favoritesAll") private var favoritesAll = false
    @ViewBuilder
    private var favoritesSection: some View {
        let favs = connection.favoriteChats
        if !favs.isEmpty {
            let shown = favoritesAll ? favs : Array(favs.prefix(8))
            let names = projectNames
            Section {
                ForEach(shown) { chat in activityRow(chat, project: names[chat.workspaceId]) }
                if favs.count > 8 {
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
        let names = projectNames
        let pinned = pinnedChats
        if !pinned.isEmpty {
            // Small caps, like PROJECTS under it and the Mac's own Pinned label.
            Section {
                ForEach(pinned) { chat in activityRow(chat, project: names[chat.workspaceId], pinned: pinned) }
            } header: { smallCapsHeader("Pinned") }
        }
    }

    private func smallCapsHeader(_ title: String) -> some View { SmallCapsHeader(title: title) }

    private var projectNames: [String: String] {
        var out: [String: String] = [:]
        for ws in connection.visibleTree.flatMap(\.workspaces) {
            out[ws.id] = ws.isBrowser ? (ws.host ?? ws.name) : ws.name
        }
        return out
    }

    /// One conversation, the way a message thread reads: who it is with (the
    /// project), what was last said, when, and whether you have read it.
    @ViewBuilder
    private func activityRow(_ chat: WireChat, project: String?, pinned: [WireChat] = [], compact: Bool = false) -> some View {
        Button { open(chat) } label: {
            HStack(alignment: .top, spacing: 8) {
                // Its project's icon, as the Mac's sidebar shows it: which app
                // or site a conversation belongs to, at a glance. Not in the Chats
                // section (compact): those have no project, every icon would be the
                // same, and the titles start under the section's own title instead.
                if !compact {
                    UnreadDot(on: connection.unread.isUnread(chat)).padding(.top, 5)
                    SearchHitGlyph(connection: connection, workspaceId: chat.workspaceId).padding(.top, 1)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(chat.displayTitle)
                            .superFont(14.5, weight: .medium)
                            .foregroundStyle(Theme.textPrimary).lineLimit(1)
                        if chat.isPinned { Image(systemName: "pin.fill").superFont(9).foregroundStyle(Theme.textTertiary) }
                        if chat.live { ProgressView().controlSize(.mini) }
                        // After the title, as in the Chats list.
                        if compact { UnreadDot(on: connection.unread.isUnread(chat)) }
                        Spacer(minLength: 4)
                        Text(Date(timeIntervalSince1970: chat.updatedAt / 1000), format: .relative(presentation: .named))
                            .superFont(11).foregroundStyle(Theme.textTertiary).lineLimit(1)
                    }
                    if let p = project, !p.isEmpty {
                        Text(p).superFont(11.5).foregroundStyle(Theme.textTertiary).lineLimit(1)
                    }
                    // Compact: the title alone, for a list that sits above other
                    // sections and must not push them off the screen.
                    if !compact, let preview = chat.preview, !preview.isEmpty {
                        Text(preview).superFont(12.5).foregroundStyle(Theme.textSecondary).lineLimit(2)
                    }
                }
            }
            .frame(minHeight: compact ? 30 : 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        // Drag it onto the conversation column to open it beside (iPad split).
        .draggable(chat.id)
        // Under the Chats label, which has the same inset (chatsHeader).
        .listRowInsets(.leading, compact ? 16 : nil)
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
                HStack(spacing: 7) {
                    if chat.live { ProgressView().controlSize(.mini) }
                    Text(chat.displayTitle)
                        .fontWeight(chat.id == openId ? .semibold : .regular)
                        .lineLimit(1)
                    if chat.isPinned { Image(systemName: "pin.fill").superFont(9).foregroundStyle(Theme.textTertiary) }
                    Spacer()
                    // Under its project's dot (the project row keeps 32 pt for its caret, 12 pt inset).
                    UnreadDot(on: connection.unread.isUnread(chat)).padding(.trailing, 28)
                }
                .contentShape(Rectangle())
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
                Button(role: .destructive) {
                    deletingChat = chat
                } label: {
                    Label(deleteLabel(chat), systemImage: "trash")
                }
            }
        }
    }

    /// Ask the Mac which copies of each project exist. Cheap, and only for git
    /// projects: a browser tab or a plain folder has no branches to list.
    private func loadWorktrees() async {
        for ws in connection.visibleTree.flatMap({ $0.workspaces }) where !ws.isBrowser && !ws.isComputer {
            if let rows = try? await connection.worktrees(workspaceId: ws.id), rows.count > 1 {
                worktrees[ws.id] = rows
            } else {
                worktrees[ws.id] = nil
            }
        }
    }

    /// A project and, under it, the same tree the desktop shows.
    @ViewBuilder
    private func projectRows(_ ws: WireWorkspace) -> some View {
        // Main and its agents have their own section, as on the Mac: not in the project's chat list.
        let chats = connection.visibleChats.filter { $0.workspaceId == ws.id && $0.conductor == nil }.sorted {
            $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned
        }
        let mine = routines.filter { $0.workspaceId == ws.id }
        let repos = ws.subrepos ?? []
        let showChats = chats.count > 1
        // With no extras there is no list — the same rule the Mac follows.
        let extras: Int = {
            guard let trees = worktrees[ws.id] else { return showChats ? chats.count : 0 }
            return trees.filter { !$0.main }.count + chatsWithoutBranch(ws, trees: trees).count
        }()
        let hasTree = !repos.isEmpty || extras > 0 || !mine.isEmpty

        // .sidebar-item: status dot, kind icon, 13.5/500 name, branch chip; 7/8 padding, radius 8.
        // The caret folds everything listed under the project. Its repos are
        // a row of their own in that list ("3 repos"), closed until asked for:
        // one caret for both put seventeen repos in among the conversations.
        HStack(spacing: 0) {
        Button { openProject(ws) } label: {
            HStack(spacing: 8) {
                StatusIndicator(status: ws.status).frame(width: 10)
                ProjectGlyph(connection: connection, workspace: ws)
                Text(ws.isBrowser ? (ws.host ?? ws.name) : ws.name)
                    .superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                Spacer(minLength: 6)
                if let b = ws.branch, !b.isEmpty {
                    Text("⎇ \(b)").superFont(10).foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background(Theme.hover, in: Capsule()).lineLimit(1)
                }
                // Shown on the project too: a project you have not expanded is
                // exactly where an unread reply would otherwise sit unseen.
                UnreadDot(on: connection.unread.any(in: chats))
            }
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        if hasTree {
            Button { toggleFold(ws.id) } label: {
                Image(systemName: "chevron.right").superFont(11, weight: .semibold)
                    .foregroundStyle(Theme.textTertiary)
                    .rotationEffect(.degrees(folded.contains(ws.id) ? 0 : 90))
                    .frame(width: 32, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(folded.contains(ws.id) ? "Expand \(ws.name)" : "Collapse \(ws.name)")
        } else {
            // The caret's room kept, so every project's branch chip and unread dot sit in one column.
            Color.clear.frame(width: 32, height: 40).accessibilityHidden(true)
        }
        }
        .listRowBackground(rowBackground(chats.contains { $0.id == openId }))
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12))
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { removing = ws } label: { Label("Remove", systemImage: "xmark") }
        }
        .contextMenu {
            Button { openProject(ws) } label: { Label("Open", systemImage: "arrow.right") }
            // The row is the project's own conversation, so it pins like one —
            // the Mac pins it from the same row.
            if let root = folderChat(of: ws) {
                Button { duplicate(root) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                Button { togglePin(root) } label: {
                    Label(root.isPinned ? "Unpin" : "Pin", systemImage: root.isPinned ? "pin.slash" : "pin")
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
            Button(role: .destructive) { removing = ws } label: { Label("Remove project", systemImage: "xmark") }
        }

        // .routine-tree: one spine down the left, an elbow into every row.
        // Each row is a real List row — see TreeRow for why.
        if hasTree, !folded.contains(ws.id) {
            // Whose elbow the spine stops at.
            let nonMain = (worktrees[ws.id] ?? []).filter { !$0.main }
            let loose: [WireChat] = {
                if let trees = worktrees[ws.id] { return chatsWithoutBranch(ws, trees: trees) }
                return showChats ? chats : []
            }()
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
                if worktrees[ws.id] != nil {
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
                } else if showChats {
                    ForEach(loose) { chat in
                        chatTreeRow(chat, last: mine.isEmpty && chat.id == loose.last?.id)
                    }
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

    private var searchSection: some View {
        Section {
            ForEach(hits) { hit in
                Button { query = ""; app.openChatId = hit.chatId } label: {
                    HStack(alignment: .top, spacing: 10) {
                    SearchHitGlyph(connection: connection, workspaceId: hit.workspaceId).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(hit.title ?? "New chat").superFont(13.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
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
                .listRowBackground(rowBackground(false))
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
    /// The conversation a project's own row is — the one in the folder itself —
    /// by the same rule openProject uses. Nil when there is none to name.
    private func folderChat(of ws: WireWorkspace) -> WireChat? {
        // Main and its agents have their own section, as on the Mac: not in the project's chat list.
        let chats = connection.visibleChats.filter { $0.workspaceId == ws.id && $0.conductor == nil }
        if chats.contains(where: { $0.cwd != nil }) { return chats.first(where: { $0.isFolderChat }) }
        if let id = worktrees[ws.id]?.first(where: { $0.main })?.chatId { return chats.first { $0.id == id } }
        return chats.count == 1 ? chats.first : nil
    }

    private func openProject(_ ws: WireWorkspace) {
        // Main and its agents have their own section, as on the Mac: not in the project's chat list.
        let chats = connection.visibleChats.filter { $0.workspaceId == ws.id && $0.conductor == nil }.sorted {
            $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned
        }
        // The Mac says which copy of the project each chat is in, so this is
        // the same test the desktop makes on the project row: the chat whose
        // copy IS the folder. A chat on a branch has its own row underneath.
        if chats.contains(where: { $0.cwd != nil }) {
            if let root = chats.first(where: { $0.isFolderChat }) { open(root); return }
            path.append(WorkspacePanel(kind: .chats, workspace: ws))
            return
        }
        // A Mac too old to say. Use the worktree list the sidebar already loaded
        // in the background — asking for a fresh one here is what froze it — and
        // failing that open the most recent conversation. A guess, but never a
        // new one, and never a wait.
        if let id = worktrees[ws.id]?.first(where: { $0.main })?.chatId,
           let root = chats.first(where: { $0.id == id }) {
            open(root)
            return
        }
        if let c = chats.first { open(c); return }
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
        guard let ws = connection.visibleTree.flatMap(\.workspaces).first(where: { $0.id == workspaceId })
        else { return }
        if let existing = connection.visibleChats.first(where: { $0.workspaceId == workspaceId }) {
            open(existing)
            return
        }
        let chatId = try await connection.createChat(workspaceId: workspaceId, root: true)
        if let c = connection.visibleChats.first(where: { $0.id == chatId }) { open(c) }
        else { openProject(ws) }
    }

    /// newTab(): a browser project in the tabs group, opened at once.
    private func newTab() {
        Task {
            await run {
                let id = try await connection.createBrowserTab()
                guard let ws = connection.visibleTree.flatMap(\.workspaces).first(where: { $0.id == id }) else { return }
                // A new tab is asking for a conversation — it is the whole point
                // of the button — so this one makes it. Opening an existing
                // project never does.
                if let c = connection.visibleChats.first(where: { $0.workspaceId == ws.id }) {
                    open(c)
                    return
                }
                let chatId = try await connection.createChat(workspaceId: ws.id, root: true)
                if let c = connection.visibleChats.first(where: { $0.id == chatId }) { open(c) }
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

    /// Pinned chats in the Mac's order: when each was pinned (or put in place),
    /// newest first. Sorting by last activity reshuffled them on every reply
    /// and ignored the order set on the Mac.
    private var pinnedChats: [WireChat] {
        connection.visibleChats.filter(\.isPinned).sorted {
            ($0.pinnedAt ?? $0.updatedAt) > ($1.pinnedAt ?? $1.updatedAt)
        }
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
                if let c = connection.visibleChats.first(where: { $0.id == chatId }) { open(c) }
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
        withAnimation(.easeOut(duration: 0.18)) { foldedRaw = next.joined(separator: "\u{1}") }
    }

    private func toggle(_ id: String) {
        var next = reposOpen
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        withAnimation(.easeOut(duration: 0.18)) { reposOpenRaw = next.joined(separator: "\u{1}") }
    }

    private func loadRoutines() async {
        routines = (try? await connection.listRoutines()) ?? []
    }

    private func run(_ work: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { try await work(); Haptics.tap() } catch { self.error = error.localizedDescription; Haptics.warning() }
    }
}

/// Files / Todo / Routines behind a project, pushed from its bar.

/// Something happened here that you have not read. The Mac draws the same dot,
/// in the same place, for the same reason.
struct UnreadDot: View {
    let on: Bool
    var body: some View {
        Circle()
            .fill(Theme.accent)
            .frame(width: 7, height: 7)
            .opacity(on ? 1 : 0)
            .accessibilityLabel(on ? "Unread" : "")
    }
}

struct WorkspacePanel: Hashable {
    enum Kind: Hashable { case files, board, routines, chats, conductor }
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

/// .routine-tree-row: 11.5 pt, secondary, 3/8/3/10 padding, radius 6; the
/// elbow (8 px, at mid-height) meets the spine the parent draws.
private struct TreeRow<Content: View>: View {
    @Environment(\.inSidebar) private var inSidebar
    var depth: Int = 1
    /// The tree ends here: the spine drops to this row's elbow and stops.
    var last: Bool = false
    @ViewBuilder let content: () -> Content

    /// Each of these is its own List row. The tree used to be one row holding
    /// them all in a VStack, which read fine but meant the row's single
    /// context-menu interaction was shared: holding any conversation lifted
    /// the whole block, and the menu could belong to a different row than the
    /// one under your finger. One row each gives every conversation its own
    /// menu and its own lift; the spine is drawn per-row so it still connects.
    var body: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: CGFloat(depth - 1) * 14)
            Rectangle().fill(Theme.border).frame(width: 8, height: 1).padding(.leading, 10)
            content()
                .superFont(13).foregroundStyle(Theme.textSecondary)
                .padding(.leading, 6).padding(.trailing, 8).padding(.vertical, 4)
        }
        .frame(minHeight: 34)
        .listRowInsets(EdgeInsets(top: 0, leading: 38, bottom: 0, trailing: 8))
        .listRowSeparator(.hidden)
        // The background receives the List cell's full height; the content
        // view above does not. Drawing the rail there left a gap around every
        // separator. One rail per nesting level also keeps repo children
        // connected to both their parent and their own elbow.
        .listRowBackground(
            ZStack(alignment: .topLeading) {
                // The panel itself in the iPad's sidebar; a phone's card elsewhere.
                inSidebar ? Theme.panel : Theme.card
                ForEach(0..<depth, id: \.self) { level in
                    Rectangle().fill(Theme.border)
                        .frame(width: 1)
                        .frame(maxHeight: level == depth - 1 && last ? 17 : .infinity,
                               alignment: .top)
                        .padding(.leading, 48 + CGFloat(level) * 14)
                }
            }
        )
    }
}

/// The kind glyph on a project row: folder, globe/favicon, or the Mac.
/// A data URI's own bytes, decoded — `nativeImage`/browser favicon fetches
/// on the Mac all produce these; this is the one place iOS unwraps one.
func decodeDataURI(_ uri: String) -> UIImage? {
    guard let comma = uri.firstIndex(of: ",") else { return nil }
    guard let data = Data(base64Encoded: String(uri[uri.index(after: comma)...])) else { return nil }
    return UIImage(data: data)
}

/// A project's icon, as the sidebar shows it — also used by search results.
struct ProjectGlyph: View {
    @ScaledMetric(relativeTo: .footnote) private var scaledBox: CGFloat = 19

    let connection: Connection
    let workspace: WireWorkspace
    /// A fixed side (the Conductor rows' 30 pt tile); nil is the sidebar's small, scaled glyph.
    var size: CGFloat? = nil
    private var box: CGFloat { size ?? scaledBox }
    /// Kept across rows, screens and launches (ProjectIconCache): fetching it
    /// afresh for every row that appeared is why icons went missing and came
    /// back slowly, or not at all on a slow link.
    private var cache: ProjectIconCache { .shared }
    private var key: String { ProjectIconCache.key(machine: connection.machine.id, workspace: workspace) }

    var body: some View {
        Group {
            if workspace.isBrowser, let host = workspace.host, let url = URL(string: "https://\(host)/favicon.ico") {
                AsyncImage(url: url) { phase in
                    if let img = phase.image { img.resizable().scaledToFit() } else { Image(systemName: "globe") }
                }
            } else if workspace.isBrowser {
                Image(systemName: "globe")
            } else if workspace.isComputer {
                Image(systemName: "desktopcomputer")
            } else {
                switch cache.icon(for: key) {
                case let .image(img): Image(uiImage: img).resizable().scaledToFit()
                case let .kind(k): Image(systemName: glyphSystemName(for: k))
                case nil: Image(systemName: "folder")
                }
            }
        }
        .superFont(size.map { $0 * 0.55 } ?? 15).foregroundStyle(Theme.textSecondary)
        .frame(width: box, height: box)
        .clipShape(RoundedRectangle(cornerRadius: size == nil ? 0 : 8, style: .continuous))
        .task(id: key) {
            guard !workspace.isBrowser, !workspace.isComputer else { return }
            let c = connection, ws = workspace
            cache.refresh(key: key) { try await c.projectIcon(workspaceId: ws.id, path: ws.path) }
        }
    }
}

/// The icon of the project a search result is in, as the Mac's ⌘K shows it.
/// The one section label every list uses. Activity and the Chat tab said
/// "Pinned" and "Chats" in the system's larger grey, beside Projects' small
/// caps — three screens of the same rows with two kinds of heading.
/// The system leaves a hand's width above every plain-list section header; the Mac's sidebar has a few points.
enum SectionHeaderTuck { static let top: CGFloat = -14 }

struct SmallCapsHeader: View {
    let title: String
    /// How many are under it, quiet after the title; none for a list that does not count.
    var count = 0
    var tint: Color? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.footnote.weight(.semibold)).textCase(.uppercase).tracking(0.5)
                .foregroundStyle(tint ?? Theme.textSecondary)
            if count > 0 {
                Text("\(count)").font(.footnote).monospacedDigit().foregroundStyle(tint?.opacity(0.8) ?? Theme.textTertiary)
            }
        }
            .frame(minHeight: 36, alignment: .leading)
            .padding(.top, SectionHeaderTuck.top)
            .textCase(nil)
    }
}

struct SearchHitGlyph: View {
    let connection: Connection
    let workspaceId: String
    var body: some View {
        if let ws = connection.visibleTree.flatMap(\.workspaces).first(where: { $0.id == workspaceId }) {
            ProjectGlyph(connection: connection, workspace: ws)
        } else {
            Image(systemName: "bubble.left").superFont(13).foregroundStyle(Theme.textSecondary)
        }
    }
}


extension EnvironmentValues {
    /// Rows are being drawn in the iPad's sidebar (see SidebarView.asSidebar),
    /// for the row types that live outside SidebarView to follow suit.
    @Entry var inSidebar: Bool = false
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

    var body: some View {
        if let b = battery {
            HStack(spacing: 2) {
                Image(systemName: symbol(b))
                    .symbolRenderingMode(.hierarchical)
                Text("\(b.percent)%")
                    .monospacedDigit()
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
