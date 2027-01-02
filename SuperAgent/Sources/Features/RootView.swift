import SwiftUI
import os

private let log = Logger(subsystem: "dev.superagent.ios", category: "app")

struct RootView: View {
    /// `-openSettings` (debug builds): land on Settings, for screenshots.
    private static var startsInSettings: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-openSettings")
        #else
        false
        #endif
    }

    @Environment(AppState.self) private var app
    @State private var showPair = false
    @State private var showSettings = RootView.startsInSettings
    /// The Settings tab starts over at its first page when this changes.
    @State private var settingsStart = 0
    /// A pairing link opened from outside (AirDrop, Messages, a tapped QR) skips the scanner.
    @State private var incomingPair: PairPayload?
    @State private var path = NavigationPath()
    /// The bottom bar, on a phone. Each tab keeps its own stack, the way every
    /// tabbed app does: switching away and back should find things where you
    /// left them, not where another tab went.
    private enum AppTab: String { case projects, activity, chat, search, settings }
    @State private var tab: AppTab = {
        // `-tab chat` opens on that tab: a layout you cannot reach is a layout
        // you cannot check, and the simulator's touch injection is not a way
        // to reach one (see -openChat).
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-tab"), i + 1 < args.count,
           let wanted = AppTab(rawValue: args[i + 1]), wanted != .search { return wanted }
        return .projects
    }()
    @State private var projectsPath = NavigationPath()
    @State private var activityPath = NavigationPath()
    @State private var chatPath = NavigationPath()
    /// An iPad, or an iPhone in landscape that is wide enough to hold two
    /// columns. The Mac's window is a sidebar and the thing you are working on;
    /// with the room to do the same, do the same.
    @Environment(\.horizontalSizeClass) private var width
    @State private var columns = NavigationSplitViewVisibility.all
    /// The split view's own width. Wide enough (an iPad in landscape) the sidebar stays beside the
    /// Conductor; narrower (portrait, Split View) it steps aside as before.
    @State private var splitWidth: CGFloat = 0
    static let sidebarBesideConductorMinWidth: CGFloat = 1100
    /// Bumped each time a Conductor is picked in the sidebar, even the one already open: the sidebar steps aside
    /// again (a re-pick from the sidebar the button brought back left the list on top of the chat).
    @State private var conductorPicks = 0
    /// Whether the sidebar is on screen now, as measured, not as `columns` says: the split view can show it
    /// (its own button) or keep it (a change dropped mid-animation) without the binding hearing of it.
    @State private var sidebarShown = true
    /// A Conductor was just picked and the sidebar is still stepping aside for it: lay it out for the width it is
    /// getting, not the one it has for those few frames. Laid out narrow and then wide, its chat was built twice
    /// and showed empty while the second one loaded — on every tap of the Conductor in portrait (2026-12-18).
    @State private var conductorSettling = false
    /// The conversation the second column is showing.
    ///
    /// Two columns select; they do not push. Appending to the detail stack put
    /// a second copy of the conversation on top of the first every time you
    /// tapped its project, gave it a Back button that went to an empty pane,
    /// and left the sidebar unable to say which one you were in — a sidebar you
    /// can see is a selection, not a history.
    @State private var shown: WireChat?
    /// The conversation most recently on screen, in either shape. A foldable
    /// changes shape mid-conversation: unfolded it is two columns, folded a
    /// phone. Without this the chat you were reading was simply gone after a
    /// fold, with the sidebar in its place.
    @State private var lastOpened: WireChat?
    /// ⌘K's palette (CommandPalette): the Mac's way of going anywhere.
    @State private var showPalette = false
    @State private var paletteKey = HeldKey()
    @State private var navigationRevision = 0
    @State private var chatCreationError: String?
    /// Split view (iPad): the conversations side by side in the second column,
    /// two to four of them, or empty for one conversation as before.
    @State private var tiles: [WireChat] = []
    /// The window of the split your typing goes to.
    @State private var focusedTile = 0
    /// The Conductor split (a wide screen with the Conductor's chat open): the
    /// agents' own stack on the right, and the agent a receipt asked to pulse.
    @State private var agentsPath = NavigationPath()
    /// The agent whose session is open in the Conductor's right pane (iPad): the Conductor chat stays on the left.
    @State private var agentChat: WireChat?
    /// The agent the Conductor's narrow shape (iPad portrait, Split View) holds on its own stack instead of the
    /// right pane: it goes back to the pane when the window widens again.
    @State private var narrowAgent: WireChat?
    @State private var agentsCue: String?
    /// What the agents list last heard, for the Conductor's chat beside it.
    @State private var conductorFeed = ConductorFeed()
    /// The split comes back after a relaunch, by its conversations' ids.
    @AppStorage("splitTileIds") private var savedTileIds = ""
    /// What was open comes back after a relaunch too: the tab, and the
    /// conversation on screen in it (none when you were on a list).
    @AppStorage("restore.chatId") private var savedChatId = ""
    @AppStorage("restore.tab") private var savedTab = ""
    /// Not yet put back. Never after a run that ended on screen (a crash, or iOS
    /// stopping a frozen app): reopening the chat that froze it would freeze it
    /// again at every launch.
    @State private var restorePending = !HangGuard.lastRunEndedOnScreen

    var body: some View {
        Group {
            if let machine = app.selected {
                let c = app.connection(for: machine)
                // A hardware keyboard's strip takes no height from the window (KeyboardStripRoom).
                VStack(spacing: 0) {
                    if RelayLimitPrompt.isExhausted(state: c.state, usage: c.relayUsage) {
                        RelayLimitBanner(connection: c)
                    }
                    Group { if width == .regular { split(c) } else { tabs(c) } }
                }
                    .modifier(KeyboardStripRoom())
                    // Whatever a layout leaves uncovered at the window's edge (a keyboard strip's room, a pane
                    // that ends short) is the app's own surface on an iPad, never the window's black.
                    .background { if UIDevice.current.userInterfaceIdiom == .pad { Theme.panel.ignoresSafeArea() } }
                    .background { WindowSurface().frame(width: 0, height: 0) }
                    .modifier(PushIconsKept(connection: c))
                    // A delete that waits for the person, over whatever is open; its own per Mac.
                    .modifier(MacAskLayer(connection: c))
                    .modifier(BulkDeleteLayer(connection: c))
                    .modifier(ListsLayer(connection: c) { go(to: $0) })
                    .modifier(PanelsLayer(connection: c))
                    .modifier(AgentsLayer(connection: c) { openMain($0, c) })
                    .environment(\.openConductorAgent, { chat in
                        // An agent opens with its list under it, a Conductor's Main on its own view (chat + agents).
                        if chat.isConductorMain { openMain(chat, c) } else { openAgent(chat, c) }
                    })
            } else {
                NavigationStack { WelcomeView(onPair: { showPair = true }, onDemo: { app.useHarness() }).toolbar { settingsButton } }
            }
        }
        .modifier(MotionPreferences())
        #if DEBUG
        .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("-paletteScope")
            ? (UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? .dark : .light) : nil)
        #endif
        // ⌘K, from anywhere in the app, as on the Mac. A button the eye never
        // sees but the keyboard does: it is also what holding ⌘ on an iPad
        // lists, so the shortcut can be found without being told.
        .background {
            if app.selected != nil {
                Button("Go to…") {
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    guard paletteKey.isNew(at: .now) else { return }
                    if !showPalette { CursorHandOver.shared.opened(byKey: true) }
                    withTransaction(instant) { showPalette.toggle() }
                }
                    .keyboardShortcut("k", modifiers: .command)
                    .opacity(0).frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                // ⌘N: a new chat in the project on screen (the Computer's when none is), as on the Mac.
                Button("New chat") { newChatFromKeyboard() }
                    .keyboardShortcut("n", modifiers: .command)
                    .opacity(0).frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                ShortcutKeys(act: shortcutActs)
            }
        }
        // A phone gets a sheet. An iPad gets a card over the window, there
        // and gone with no animation — the sheet's slide up and down was the
        // slowest thing about going somewhere with ⌘K.
        .sheet(isPresented: Binding(get: { showPalette && width != .regular },
                                    set: { if !$0 { showPalette = false } })) {
            palette
        }
        .overlay {
            if showPalette, width == .regular {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.18).ignoresSafeArea()
                        .onTapGesture { showPalette = false }
                    palette
                        .frame(width: 600, height: 460)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border))
                        .shadow(color: .black.opacity(0.22), radius: 30, y: 12)
                        .padding(.top, 90)
                }
                // Where it was asked for, not where a keyboard would shove it.
                .ignoresSafeArea(.keyboard)
                .transition(.identity)
            }
        }
        .animation(nil, value: showPalette)
        .onChange(of: showPalette) { _, open in if !open { CursorHandOver.shared.closed(inSheet: width != .regular) } }
        // -palette (or -tab search): open on it, for a test to look at.
        .onAppear {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-palette") || zip(args, args.dropFirst()).contains(where: { $0 == "-tab" && $1 == "search" }) { showPalette = true }
        }
        .alert("Couldn’t open the new chat", isPresented: Binding(
            get: { chatCreationError != nil }, set: { if !$0 { chatCreationError = nil } })) {
            Button("OK") { chatCreationError = nil }
        } message: { Text(chatCreationError ?? "") }
        .sheet(isPresented: $showPair) { PairView() }
        // item-based, so the sheet always sees the payload that opened it.
        .sheet(item: $incomingPair) { payload in PairView(initial: payload) }
        .sheet(isPresented: $showSettings) { SettingsView(onPair: { showSettings = false; showPair = true }) }
        // A tapped notification lands on its conversation.
        .onChange(of: app.openChatId, initial: true) { _, _ in openPending() }
        .onChange(of: app.summaryOverviewOpens) { _, _ in
            showSettings = false
            tab = .activity
            activityPath = NavigationPath()
            path = NavigationPath()
            shown = nil
            lastOpened = nil
            agentChat = nil
            narrowAgent = nil
            tiles = []
        }
        .onChange(of: app.chatsVersion) { _, _ in openPending(); restore() }
        .onAppear { restore() }
        // The Mac can be chosen after the first frame: what was open waits for it.
        .modifier(WhenMacChosen(id: app.selected?.id, act: restore))
        // Written as it changes, not on the way out: a crash has no way out.
        .onChange(of: tab) { _, _ in rememberOpen() }
        .onChange(of: shown) { _, _ in rememberOpen() }
        .onChange(of: lastOpened) { _, _ in rememberOpen() }
        .onChange(of: projectsPath.count) { _, _ in rememberOpen() }
        .onChange(of: activityPath.count) { _, _ in rememberOpen() }
        .onChange(of: chatPath.count) { _, _ in rememberOpen() }
        // Going anywhere takes the keyboard with it: in, out, across tabs, to
        // another agent. A swipe back that is let go of halfway changes none of
        // these, so the keyboard stays for the conversation you never left.
        .onChange(of: tab) { _, _ in KeyboardRoom.dismiss() }
        .onChange(of: shown?.id) { _, _ in KeyboardRoom.dismiss() }
        .onChange(of: projectsPath) { _, _ in KeyboardRoom.dismiss() }
        .onChange(of: activityPath) { _, _ in KeyboardRoom.dismiss() }
        .onChange(of: chatPath) { _, _ in KeyboardRoom.dismiss() }
        .onChange(of: path) { _, _ in KeyboardRoom.dismiss() }
        .onChange(of: agentsPath) { _, _ in KeyboardRoom.dismiss() }
        // Folded or unfolded, turned or split: the conversation comes along.
        .onChange(of: width) { was, now in carryOver(from: was, to: now) }
        // Another Mac: what was open belonged to the old one's projects.
        .onChange(of: app.machineSwitches) { _, _ in
            projectsPath = NavigationPath()
            activityPath = NavigationPath()
            chatPath = NavigationPath()
            path = NavigationPath()
            shown = nil
            lastOpened = nil
            agentChat = nil
            narrowAgent = nil
        }
        .sheet(item: Binding(get: { app.summaryRequest }, set: { app.summaryRequest = $0 })) { request in
            if let machine = app.machines.first(where: { $0.id == request.machineId }) {
                RequestSheet(connection: app.connection(for: machine), request: request, moreElsewhere: !app.waitingElsewhere.isEmpty) { app.openChatId = $0; app.focusRequestChatId = $0 }
                    .safeAreaInset(edge: .bottom) { WaitingElsewhere() }
            } else { Text("This Mac is no longer paired.") }
        }
        .modifier(WorkSessionsPlace())
        .onOpenURL { url in
            if app.openSummaryURL(url) { return }
            log.info("open url \(url.absoluteString.prefix(40), privacy: .public)")
            guard let payload = PairPayload.parse(url.absoluteString) else { log.error("pair link did not parse"); return }
            showSettings = false
            showPair = false
            incomingPair = payload
        }
    }
}

extension RootView {
    /// `-phoneSearch YES` (debug builds, SidebarPullUITests): the search button of the sidebar beside a chat on the phone's
    /// Projects tab too, so an ordinary iPhone shows what an open iPhone Duo does. The phone itself has a Search tab.
    private static var phoneSearch: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "phoneSearch")
        #else
        false
        #endif
    }

    /// The bar's choice. Search is no place of its own: its icon opens the search ⌘K opens, and the tab stays.
    private var tabPick: Binding<AppTab> {
        Binding(get: { tab }, set: { if $0 == .search { openPalette() } else { tab = $0 } })
    }

    private func openPalette() {
        CursorHandOver.shared.opened(byKey: false)
        KeyboardRoom.dismiss()
        showPalette = true
    }

    /// The phone: a bottom bar. Projects and Activity are the two ways of
    /// reading the Mac that used to share a segmented picker; Chat is the
    /// Computer's conversation; Search gets the trailing slot the system
    /// reserves for it, and opens ⌘K's search; Settings stops being a gear floating over the title.
    @ViewBuilder
    private func tabs(_ c: Connection) -> some View {
        TabView(selection: tabPick) {
            Tab("Projects", systemImage: "folder", value: AppTab.projects) {
                NavigationStack(path: $projectsPath) {
                    destinations(
                        SidebarView(connection: c, path: $projectsPath,
                                    open: { projectsPath.append($0) }, openId: nil,
                                    openSearch: Self.phoneSearch ? { openPalette() } : nil,
                                    openSettings: { settingsStart += 1; tab = .settings }),
                        c, $projectsPath
                    )
                }
            }
            // Today took Activity's place (and its stack: a chat opened from a
            // notification still lands here); its Recent list is what Activity showed.
            Tab("Today", systemImage: "sun.max", value: AppTab.activity) {
                NavigationStack(path: $activityPath) {
                    destinations(TodayTab(connection: c, path: $activityPath), c, $activityPath)
                }
            }
            Tab("Chat", systemImage: "bubble.left", value: AppTab.chat) {
                NavigationStack(path: $chatPath) {
                    destinations(ComputerChatsTab(connection: c, path: $chatPath), c, $chatPath)
                }
            }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                // Never on screen: its icon opens ⌘K's search over the tab you are in (tabPick).
                Theme.panel.ignoresSafeArea()
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                SettingsView(showsDone: false, onPair: { showPair = true })
                    .id(settingsStart)
            }
        }
    }

    /// Two columns, as on the Mac: the sidebar stays put on the left, and what
    /// you open fills the right. The same `path` drives it — the sidebar
    /// appends, and the detail column is the stack that answers.
    @ViewBuilder
    private func split(_ c: Connection) -> some View {
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(
                connection: c,
                path: $path,
                // Selecting, not pushing: the conversation becomes the second
                // column's root, and anything already stacked on it goes.
                open: { chat in pickInSidebar(chat) },
                openId: tiles.indices.contains(focusedTile) ? tiles[focusedTile].id : shown?.id,
                asSidebar: true,
                openSearch: { openPalette() },
                openBeside: { chat in openBeside(chat) },
                openSplit: { split, chats in
                    guard chats.count >= 2 else { return }
                    path = NavigationPath()
                    showTiles(Array(chats.prefix(IPadSplit.max)))
                    // The Mac's own from here on, when all of it is on screen; else a copy.
                    c.sharedSplitId = SplitLink.fits(split, shown: chats.count) ? split.id : nil
                    focusedTile = 0
                },
                openSettings: { showSettings = true }
            )
            .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
            // Stepped aside, the column sits off the window's left edge (or leaves the hierarchy).
            .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxX > 40 } action: { sidebarShown = $0 }
            .onDisappear { sidebarShown = false }
        } detail: {
            Group {
                if tiles.count >= 2 {
                    splitDetail(c)
                        .toolbar(.hidden, for: .navigationBar)
                } else if let chat = shown, c.chats.first(where: { $0.id == chat.id })?.isConductorMain == true {
                    conductorSplit(c, chat)
                } else {
                    NavigationStack(path: $path) {
                        destinations(detail(c), c, $path)
                    }
                }
            }
            .environment(\.sidebarBeside, columns != .detailOnly)
            // The detail column is its own UIKit column: the keyboard strip's room is taken from it there too, so the
            // root's rule (KeyboardStripRoom) does not reach it, and the window's black showed under both panes.
            .modifier(KeyboardStripRoom())
            .background(Theme.panel.ignoresSafeArea())
            // Drag a conversation from the sidebar onto this column: beside.
            .dropDestination(for: String.self) { ids, _ in
                guard let id = ids.first, let chat = c.chats.first(where: { $0.id == id }) else { return false }
                return openBeside(chat)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { splitWidth = $1 }
        // The Conductor wants the whole width, like the Mac's: the sidebar
        // steps aside while it is open and returns when you leave it. The
        // sidebar button still brings it back by hand.
        // A beat after the chat is selected, and only the latest wish counts:
        // set in the same update, the split view took the old visibility back.
        // Keyed by which Conductor, not only whether one is open: switching to another project's from the
        // sidebar steps the sidebar aside again, so its agents column comes back beside it.
        .task(id: ConductorSidebarKey(id: conductorOpen(c) ? shown?.id : nil, roomy: splitWidth >= Self.sidebarBesideConductorMinWidth, picks: conductorPicks)) {
            // Roomy (landscape iPad): the sidebar stays; only a narrow window needs the whole width.
            let isConductor = conductorOpen(c)
            let open = isConductor && splitWidth < Self.sidebarBesideConductorMinWidth
            let want: NavigationSplitViewVisibility = open ? .detailOnly : .all
            if !isConductor { agentsPath = NavigationPath(); agentsCue = nil }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            // Already so, on screen too: nothing to move. Tapping the open Conductor again and again bounced the
            // columns (all, then detail only) on every tap; each bounce narrowed the detail column below two
            // panes and back, which rebuilt the Conductor's chat (an empty column while it reloaded), and with
            // fast taps a bounce got lost, leaving the sidebar over a squeezed chat (2026-12-18).
            if columns == want, sidebarShown == (want != .detailOnly) { conductorSettling = false; return }
            await setColumns(want)
            // The split view drops a change made while the last one still animates: look again once it settled.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            if columns == want, sidebarShown != (want != .detailOnly) {
                await setColumns(want)
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
            }
            conductorSettling = false
        }
        .onChange(of: app.chatsVersion) { _, _ in restoreTiles(c) }
        .onAppear { restoreTiles(c) }
        .onChange(of: c.splits) { _, _ in followSplit(c) }
        .onChange(of: c.listsState.splitAnswers) { _, _ in followSplit(c) }
        // Windows changed while the Mac was away.
        .onChange(of: c.state == .connected) { _, on in if on { Task { await c.saveSplit() } } }
        #if DEBUG
        .task { await repeatConductorPicks(c) }
        #endif
        // The agent open in the Conductor's pane comes back after a relaunch too.
        .onChange(of: [agentChat?.id, narrowAgent?.id]) { _, _ in rememberOpen() }
    }

    /// A conversation picked in the split's sidebar. Selecting, not pushing: it becomes the second column's root,
    /// and anything already stacked on it goes.
    private func pickInSidebar(_ chat: WireChat) {
        // In the split: go to its window. Anything else leaves the
        // split — it waits to be opened beside again — as on the Mac.
        if let i = tiles.firstIndex(where: { $0.id == chat.id }) {
            focusedTile = i
            return
        }
        setTiles([])
        path = NavigationPath()
        // Another Conductor: its agents column starts from its own list, in the same update, so the
        // last project's pushed agent or cue never shows over it.
        if shown?.id != chat.id { agentsPath = NavigationPath(); agentsCue = nil }
        // A tap on a Conductor is the Conductor: its list in the agents column, never the agent that
        // was open there last (also when this Conductor is the one already on screen).
        if chat.isConductorMain { agentsPath = NavigationPath(); agentsCue = nil; agentChat = nil; narrowAgent = nil }
        shown = chat
        conductorPicks += 1
        conductorSettling = true
    }

    #if DEBUG
    /// `-repeatConductorPicks N [-repeatConductorGapMs G] [-repeatConductorVia sidebar|today]`: a harness picks the
    /// first Conductor N times, G ms apart, as fast taps would — for a screen the simulator's taps do not reach
    /// (the unfolded iPhone Duo's inner screen).
    private func repeatConductorPicks(_ c: Connection) async {
        let args = ProcessInfo.processInfo.arguments
        // `-splitLate`: `-split` again once `-openChat` has landed, which closes any split.
        if args.contains("-splitLate") { try? await Task.sleep(for: .seconds(3)); restoreTiles(currentConnection ?? c) }
        func value(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        guard args.contains("-sidebarHarness"), let n = value("-repeatConductorPicks").flatMap(Int.init), n > 0 else { return }
        let gap = value("-repeatConductorGapMs").flatMap(Int.init) ?? 120
        let viaToday = value("-repeatConductorVia") == "today"
        try? await Task.sleep(for: .seconds(2))
        guard let main = c.chats.first(where: { $0.isConductorMain }) else { return }
        // -repeatConductorShowSidebar: the sidebar's button first, each time, so the row is there to tap.
        let showSidebar = args.contains("-repeatConductorShowSidebar")
        for _ in 0..<n {
            if showSidebar { withAnimation(AppMotion.animation(.navigation)) { columns = .all }; try? await Task.sleep(for: .milliseconds(gap)) }
            if viaToday { openMain(main, c) } else { pickInSidebar(main) }
            try? await Task.sleep(for: .milliseconds(gap))
        }
    }
    #endif

    /// The chat pane's share of the split.
    private struct ConductorChatWidth: ViewModifier {
        let total: CGFloat
        #if DEBUG
        /// `-widthTwiceInAFrame`: 4 s in, the pane is as wide as before an unfolded iPhone Duo's status column takes its
        /// room (84 pt), and is put right from its own measurement, inside the same update.
        @State private var early: CGFloat = 0
        #else
        private let early: CGFloat = 0
        #endif

        func body(content: Content) -> some View {
            content
                .frame(width: ConductorPanes.chatWidth(in: total + early))
                #if DEBUG
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in if early != 0 { early = early > 80 ? 80 : 0 } }
                .task {
                    guard ProcessInfo.processInfo.arguments.contains("-widthTwiceInAFrame") else { return }
                    try? await Task.sleep(for: .seconds(4))
                    early = 84
                }
                #endif
        }
    }

    /// Clips what spills to the left or right of a pane, never what reaches below its bottom edge.
    private struct SidewaysClip: Shape {
        func path(in rect: CGRect) -> Path { Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + 200)) }
    }

    /// The columns to `want`. When the binding already says so but the screen does not (the sidebar's own button
    /// showed it), leave and come back, or the change is no change at all.
    private func setColumns(_ want: NavigationSplitViewVisibility) async {
        if columns == want {
            columns = want == .detailOnly ? .all : .detailOnly
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
        }
        withAnimation(AppMotion.animation(.navigation)) { columns = want }
    }

    private struct ConductorSidebarKey: Equatable { let id: String?; let roomy: Bool; let picks: Int }

    /// Swipe from the left edge of the Conductor's agent pane to go back to the agents, as on any pushed screen:
    /// the pane follows the finger and goes when let go far enough (or flicked). The pane is not a pushed screen
    /// (the window's one bar is the Conductor chat's), so the system's own edge swipe never reached it.
    /// The edge strip leaves the header (Back, title) and the composer's + alone.
    struct PaneSwipeBack: ViewModifier {
        let back: () -> Void
        @State private var dx: CGFloat = 0
        @State private var width: CGFloat = 0

        func body(content: Content) -> some View {
            content
                .offset(x: dx)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .overlay(alignment: .leading) {
                    Color.clear
                        .frame(width: 20)
                        .contentShape(Rectangle())
                        .padding(.top, 56).padding(.bottom, 84)
                        .gesture(
                            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                                .onChanged { v in dx = max(0, v.translation.width) }
                                .onEnded { v in
                                    let reach = max(v.translation.width, v.predictedEndTranslation.width)
                                    if reach > max(width, 1) * 0.35 {
                                        guard let slide = AppMotion.animation(.change) else { back(); dx = 0; return }
                                        withAnimation(slide) { dx = width } completion: {
                                            back()
                                            dx = 0
                                        }
                                    } else {
                                        withAnimation(AppMotion.animation(.change)) { dx = 0 }
                                    }
                                })
                        .accessibilityIdentifier("agent-pane-edge")
                }
        }
    }

    private func conductorOpen(_ c: Connection) -> Bool {
        guard tiles.count < 2, let chat = shown else { return false }
        return c.chats.first(where: { $0.id == chat.id })?.isConductorMain == true
    }

    /// The Conductor on a wide screen: its chat on the left, the agents (the
    /// same cards as the phone) on the right. An agent opens in the right pane.
    @ViewBuilder
    private func conductorSplit(_ c: Connection, _ chat: WireChat) -> some View {
        let ws = workspace(c, for: chat)
        GeometryReader { geo in
        // Shaped for the width the Conductor settles at, not for the moment the sidebar is over it: short of
        // roomy, the sidebar steps aside, so that is the whole split view. Shaped for the moment, an unfolded
        // iPhone Duo (about 950 pt; 630 beside the sidebar) went narrow each time the sidebar came and wide
        // again as it left, and each change built the chat anew, blank until it landed: tap the Conductor
        // again and again and it stayed an empty page (2026-12-19).
        let settles = splitWidth < Self.sidebarBesideConductorMinWidth ? splitWidth : 0
        if !ConductorPanes.isSplit(width: conductorSettling ? max(geo.size.width, splitWidth) : max(geo.size.width, settles)) {
            // Too narrow for two panes (an iPad in portrait, Split View): the
            // phone's way — the chat, with the agents one tap away. An agent
            // opened for the right pane goes on this stack instead, its list under it.
            NavigationStack(path: $path) { destinations(detail(c), c, $path) }
                .onAppear { moveAgentOntoStack(c, ws) }
                .onChange(of: agentChat?.id) { _, _ in moveAgentOntoStack(c, ws) }
                // Back past the agent: nothing to carry to the pane any more.
                .onChange(of: path.count) { _, n in if n < 2 { narrowAgent = nil } }
        } else {
        HStack(spacing: 0) {
            NavigationStack(path: $path) {
                destinations(
                    ChatView(push: { path.append($0) },
                             openPanel: { panel in
                                 // The agents are already beside the chat: pulse, don't push.
                                 if panel.kind == .conductor { agentsPath = NavigationPath(); agentsCue = panel.cue }
                                 else { path.append(panel) }
                             },
                             connection: c, chat: chat, workspace: ws)
                        .onAppear { lastOpened = chat }
                        .id(chat.id),
                    c, $path)
            }
            .environment(\.agentsBeside, true)
            .environment(\.conductorFeed, conductorFeed)
            // A fixed share, not "at least 320": an agent's conversation opened on the right has a wider
            // natural width than the pane, and without a fixed left it pushed the Conductor chat off screen.
            .modifier(ConductorChatWidth(total: geo.size.width))
            // Sideways only: the composer sits down in the home indicator's band (ChatView), and a plain
            // clip cut its model and mode pills in half there.
            .clipShape(SidewaysClip())
            Rectangle().fill(Theme.border).frame(width: 0.5)
            NavigationStack(path: $agentsPath) {
                destinations(
                    // Keyed by the project too: switching Conductor is a new list (its counts, filter, search,
                    // open card), never the last project's agents kept in its state.
                    ConductorAgentsView(connection: c, workspace: ws, cue: agentsCue) { chat in
                        withAnimation(AppMotion.animation(.navigation)) { agentChat = chat }
                    }
                        .id("\(ws.id)|\(agentsCue ?? "")"),
                    c, $agentsPath)
            }
            .environment(\.conductorChatBeside, true)
            .environment(\.conductorFeed, conductorFeed)
            .frame(minWidth: 320, maxWidth: .infinity)
            // Files, a file or another chat opened from inside the agent go on the agents' stack: shown over the
            // agent (it waits underneath and comes back with their Back), never pushed out of sight behind it.
            .overlay { if agentsPath.isEmpty { agentSession(c, ws) } }
            .clipShape(SidewaysClip())
        }
        .background(Theme.panel)
        // Back from the narrow shape's stack to the pane: the agent that was open there stays open.
        .onAppear {
            if let a = narrowAgent { narrowAgent = nil; path = NavigationPath(); agentChat = a }
        }
        // Any other way the Conductor changes under it (a restore, a fold): drop the last project's stack — but
        // not an agent of this Conductor that was opened together with it (openAgent).
        .onChange(of: chat.id) { _, now in
            agentsPath = NavigationPath(); agentsCue = nil
            if let a = agentChat, conductorMain(c, for: a)?.id != now { agentChat = nil }
        }
        }
        }
    }

    /// An agent's own conversation in the Conductor's right pane, with a way back to the agents list. Its header
    /// (Back, title, pin, ⋯) is the chat's own (`conductorPaneBack`): the window's bar is the Conductor chat's.
    @ViewBuilder
    private func agentSession(_ c: Connection, _ ws: WireWorkspace) -> some View {
        if let a = agentChat {
            ChatView(push: { agentsPath.append($0) }, openPanel: { agentsPath.append($0) },
                     connection: c, chat: a, workspace: workspace(c, for: a))
                .environment(\.conductorPaneBack, { withAnimation(AppMotion.animation(.navigation)) { agentChat = nil } })
                .onAppear { lastOpened = a }
                .id(a.id)
                .background(Theme.panel)
                // The system's swipe back, as on any pushed screen: from the pane's left edge, following the finger.
                .modifier(PaneSwipeBack { agentChat = nil })
                .transition(.move(edge: .trailing))
        }
    }

    /// Put the agent opened for the right pane on the narrow shape's own stack, its agents list under it.
    private func moveAgentOntoStack(_ c: Connection, _ ws: WireWorkspace) {
        guard let a = agentChat else { return }
        var p = NavigationPath()
        p.append(WorkspacePanel(kind: .conductor, workspace: ws))
        p.append(a)
        agentChat = nil
        narrowAgent = a
        path = p
    }

    /// Put a conversation in a window beside the one on screen. False when four are open.
    @discardableResult
    private func openBeside(_ chat: WireChat) -> Bool {
        if let i = tiles.firstIndex(where: { $0.id == chat.id }) { focusedTile = i; return true }
        var next = tiles
        if next.isEmpty {
            guard let current = shown, current.id != chat.id else { shown = chat; return true }
            next = [current]
        }
        guard next.count < IPadSplit.max else { Haptics.warning(); return false }
        next.append(chat)
        setTiles(next)
        focusedTile = next.count - 1
        Haptics.tap()
        return true
    }

    /// The person's own change to the windows: the Mac's split follows. Left behind (nothing side by side any more), the
    /// split stays in the list, as on the Mac.
    private func setTiles(_ next: [WireChat]) {
        let before = tiles.map(\.id)
        showTiles(next)
        guard let c = currentConnection else { return }
        if next.count >= 2 { c.shareSplit(next.map(\.id), from: before) } else { c.sharedSplitId = nil }
    }

    /// The Mac's split changed: these windows too, with your typing where it was.
    private func followSplit(_ c: Connection) {
        switch SplitLink.follow(windows: tiles.map(\.id), id: c.sharedSplitId, splits: c.splits, unsaved: c.listsState.splitWanted != nil) {
        case .keep: break
        case .gone:
            let here = tiles.indices.contains(focusedTile) ? tiles[focusedTile] : tiles.first
            c.sharedSplitId = nil
            showTiles([])
            shown = here
        case let .take(ids):
            let next = ids.compactMap { id in c.chats.first { $0.id == id } }
            // More than fit, or one this iPad has not heard of: these windows go on by themselves.
            guard next.count == ids.count, next.count >= 2, next.count <= IPadSplit.max else { c.sharedSplitId = nil; return }
            let here = tiles.indices.contains(focusedTile) ? tiles[focusedTile].id : nil
            showTiles(next)
            focusedTile = next.firstIndex { $0.id == here } ?? min(focusedTile, next.count - 1)
        }
    }

    private func showTiles(_ next: [WireChat]) {
        tiles = next
        savedTileIds = next.count >= 2 ? next.map(\.id).joined(separator: ",") : ""
        if focusedTile >= next.count { focusedTile = max(0, next.count - 1) }
    }

    /// Bring the split back once the conversations it names are known.
    private func restoreTiles(_ c: Connection) {
        // `-split c1,c2`: open on a split of those conversations, for a test to look at.
        let args = ProcessInfo.processInfo.arguments
        let wanted = args.firstIndex(of: "-split").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        let ids = wanted ?? savedTileIds
        guard tiles.isEmpty, !ids.isEmpty else { return }
        let found = ids.split(separator: ",").compactMap { id in c.chats.first { $0.id == String(id) } }
        if found.count >= 2 { tiles = found; shown = found[0] }
    }

    /// Take window i off screen (its conversation keeps going on the Mac).
    private func closeTile(_ i: Int) {
        guard tiles.indices.contains(i) else { return }
        var next = tiles
        next.remove(at: i)
        if next.count < 2 {
            shown = next.first
            currentConnection?.endSharedSplit(was: tiles.map(\.id))
            setTiles([])
        } else {
            setTiles(next)
            focusedTile = min(focusedTile, next.count - 1)
        }
    }

    /// The second column as a split: each window a whole conversation with its
    /// own bar (number, title, project) and its own stack.
    @ViewBuilder
    private func splitDetail(_ c: Connection) -> some View {
        GeometryReader { geo in
            let rows = IPadSplit.rows(tiles.count, width: geo.size.width)
            VStack(spacing: 8) {
                ForEach(rows.indices, id: \.self) { r in
                    HStack(spacing: 8) {
                        ForEach(rows[r], id: \.self) { i in
                            if tiles.indices.contains(i) { tileView(c, i) }
                        }
                    }
                }
            }
            .padding(8)
        }
        .background(Theme.panel)
        // ⌘1–4 with a keyboard: go to that window.
        .background {
            ForEach(0..<min(tiles.count, IPadSplit.max), id: \.self) { i in
                Button("Window \(i + 1)") { focusedTile = i }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    .opacity(0).frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private func tileView(_ c: Connection, _ i: Int) -> some View {
        let chat = tiles[i]
        let focused = i == focusedTile
        let ws = workspace(c, for: chat)
        let title = c.chats.first { $0.id == chat.id }?.title ?? chat.title ?? "New chat"
        VStack(spacing: 0) {
            // The window's own header: its number, the session's name as the
            // headline, the project small beside it, and a way off screen.
            HStack(spacing: 8) {
                TileNumber(index: i, focused: focused)
                Text(title).superFont(14, weight: .semibold)
                    .foregroundStyle(focused ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(ws.isBrowser ? (ws.host ?? ws.name) : ws.name)
                    .superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1)
                Spacer(minLength: 4)
                Button { closeTile(i) } label: {
                    Image(systemName: "xmark").superFont(12, weight: .semibold)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.hoverPlain)
                .accessibilityLabel("Take this window off screen")
            }
            .padding(.leading, 12).padding(.trailing, 6)
            .frame(height: 40)
            .background(Theme.panel)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 0.5) }
            TileStack { tilePath in
                destinations(
                    ChatView(push: { tilePath.wrappedValue.append($0) }, openPanel: { tilePath.wrappedValue.append($0) },
                             connection: c, chat: chat, workspace: ws)
                        // The header above says whose window it is; a second
                        // bar inside would merge into the column's own.
                        .toolbar(.hidden, for: .navigationBar)
                        .id(chat.id),
                    c, tilePath)
            }
            .environment(\.compactComposer, true)
            .environment(\.inSplitTile, true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(focused ? Theme.textTertiary : Theme.border, lineWidth: focused ? 1.2 : 0.8)
        )
        .simultaneousGesture(TapGesture().onEnded { focusedTile = i })
        .id(chat.id)
    }

    /// The second column: the conversation you picked, at the root of its own
    /// stack — so Files, the board and a file open on top of it with a Back
    /// that returns to the conversation, and the conversation itself has no
    /// Back at all, because there is nothing behind it.
    @ViewBuilder
    private func detail(_ c: Connection) -> some View {
        if let chat = shown {
            ChatView(push: { path.append($0) }, openPanel: { path.append($0) },
                     connection: c, chat: chat, workspace: workspace(c, for: chat))
                .onAppear { lastOpened = chat }
                // A different conversation is a different screen, not the same
                // one with new contents.
                .id(chat.id)
        } else if width == .regular {
            // An iPad with nothing open: the day and the agents, as the Mac's Today, in place of an empty pane.
            TodayTab(connection: c, path: $path)
        } else {
            nothingOpen
        }
    }

    /// The right-hand column with nothing in it yet. The Mac shows an empty
    /// pane here too rather than picking a conversation for you.
    private var nothingOpen: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right")
                .superFont(30).foregroundStyle(Theme.textTertiary)
            Text("Pick a conversation").superFont(15, weight: .medium).foregroundStyle(Theme.textSecondary)
            Text("Or start one with + New chat.").superFont(13).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
    }

    /// Where a pushed value turns into a screen. Written once and applied to
    /// whichever view is the root of the stack, because that is the only thing
    /// that differs between the two shapes.
    @ViewBuilder
    private func destinations(_ view: some View, _ c: Connection, _ path: Binding<NavigationPath>) -> some View {
        view
            // A mini agent card's tap: the agent goes on top of the Conductor's chat, Back returns to it.
            .environment(\.openAgentOnTop, { path.wrappedValue.append($0) })
            .navigationDestination(for: WireChat.self) { chat in
                ChatView(push: { path.wrappedValue.append($0) }, openPanel: { path.wrappedValue.append($0) },
                         connection: c, chat: chat, workspace: workspace(c, for: chat))
                    .onAppear { lastOpened = chat }
                    .environment(\.openAgentOnTop, { path.wrappedValue.append($0) })
                    // The tabs choose a place to go; once a conversation is
                    // open it owns the whole phone, just like the desktop's
                    // session pane. Back returns to the list and its bar.
                    .toolbar(.hidden, for: .tabBar)
                    // A different conversation is a different screen. Replacing
                    // the top of the stack with another chat — which is what
                    // "New chat" does from inside one — reused the same view
                    // otherwise: onAppear never ran again, so it never
                    // subscribed to the new conversation or rebuilt its
                    // transcript, and the button looked like it did nothing.
                    .id(chat.id)
            }
            .navigationDestination(for: WorkspacePanel.self) { panel in
                switch panel.kind {
                case .files: FilesView(connection: c, workspace: panel.workspace)
                case .board: BoardView(connection: c, workspace: panel.workspace)
                case .routines: RoutinesView(connection: c, workspace: panel.workspace)
                case .conductor: ConductorAgentsView(connection: c, workspace: panel.workspace, cue: panel.cue) { chat in path.wrappedValue.append(chat) }
                    .id(panel.workspace.id)
                case .contacts: ContactsView(connection: c, workspace: panel.workspace)
                case .builds: BuildsView(connection: c, workspace: panel.workspace)
                case .chats: ChatsListView(connection: c, workspace: panel.workspace) { chat in
                    if chat.isConductorMain { openMain(chat, c) } else { path.wrappedValue.append(chat) }
                }
                }
            }
            .navigationDestination(for: SplitRoute.self) { route in
                SplitGridView(connection: c, splitId: route.id) { chat in path.wrappedValue.append(chat) }
            }
            .navigationDestination(for: FileRef.self) { ref in FileView(connection: c, ref: ref) }
            .navigationDestination(for: FolderRef.self) { ref in
                FilesView(connection: c, workspace: workspace(c, id: ref.workspaceId), folder: ref)
            }
    }

    private var settingsButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            // A Label, so it has a name when iOS folds it into its own ⋯ (SidebarView's New chat says why).
            Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                .accessibilityLabel("Settings")
        }
    }

    /// A project by id, with a stand-in if the tree hasn't named it yet.
    private func workspace(_ c: Connection, id: String) -> WireWorkspace {
        c.tree.flatMap(\.workspaces).first { $0.id == id }
            ?? WireWorkspace(id: id, name: "Project", path: "", kind: "app", status: .idle)
    }

    /// The project a chat belongs to; a stand-in row if the tree hasn't named it yet.
    private func workspace(_ c: Connection, for chat: WireChat) -> WireWorkspace {
        c.tree.flatMap(\.workspaces).first { $0.id == chat.workspaceId }
            ?? WireWorkspace(id: chat.workspaceId, name: chat.workspaceId == "__desktop_chat__" ? "Chats" : "Project",
                             path: "", kind: chat.workspaceId == "__desktop_chat__" ? "desktop" : "app", status: .idle)
    }

    /// A Conductor's agent (one of its sessions), by what the Mac's list says now.
    private func isAgent(_ c: Connection, _ chat: WireChat) -> Bool {
        (c.chats.first { $0.id == chat.id } ?? chat).conductor == "session"
    }

    /// The Conductor an agent works for: its project's Main chat.
    private func conductorMain(_ c: Connection, for agent: WireChat) -> WireChat? {
        c.chats.first { $0.isConductorMain && $0.workspaceId == agent.workspaceId }
    }

    /// An agent, from anywhere: a card in the sidebar's Conductor row, Today, a notification, a search hit, ⌘K, a
    /// relaunch, a fold. It opens on the stack it lives on, with its project's agents list under it, so Back
    /// always goes to All agents. Pushed straight onto whatever was there, the agent's Back went to Projects or
    /// Today (phone), or it replaced the Conductor with no Back at all (iPad) (2026-12-07).
    private func openAgent(_ agent: WireChat, _ c: Connection, tab target: AppTab? = nil) {
        navigationRevision += 1
        let revision = navigationRevision
        let space = c.currentSpaceId
        let main = conductorMain(c, for: agent)
        let list = WorkspacePanel(kind: .conductor, workspace: workspace(c, for: main ?? agent))
        if width == .regular {
            setTiles([])
            agentsPath = NavigationPath()
            agentsCue = nil
            narrowAgent = nil
            if let main {
                // The Conductor's split: its chat on the left, the agent in the agents pane on the right.
                path = NavigationPath()
                shown = main
                agentChat = agent
            } else {
                var p = NavigationPath()
                p.append(list)
                p.append(agent)
                shown = nil
                path = p
            }
            return
        }
        var p = NavigationPath()
        if let main { p.append(main) }
        p.append(list)
        p.append(agent)
        let t = target ?? (tab == .settings ? .projects : tab)
        tab = t
        // A beat later, as openPending does: pushed while the tab bar was being set up, the chat's hidden tab
        // bar was lost.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard revision == navigationRevision, c === currentConnection, c.currentSpaceId == space else { return }
            switch t {
            case .projects: projectsPath = p
            case .activity: activityPath = p
            case .chat: chatPath = p
            case .search, .settings: break
            }
        }
    }

    /// A project's Conductor, from anywhere: a row, Today, a search hit, ⌘K, a notification, a relaunch. It lands
    /// on the Conductor's own view: Main's chat with its agents (beside it on an iPad, in the bar on a phone),
    /// on a stack of its own, never pushed over whatever was open before (a split, another project's agent,
    /// Files) where it showed as a plain chat with no agents.
    private func openMain(_ main: WireChat, _ c: Connection, tab target: AppTab? = nil) {
        navigationRevision += 1
        let revision = navigationRevision
        let space = c.currentSpaceId
        if width == .regular {
            setTiles([])
            path = NavigationPath()
            // The Conductor itself: its list in the agents column, never the agent that was open there last.
            agentsPath = NavigationPath(); agentsCue = nil
            agentChat = nil
            narrowAgent = nil
            shown = main
            conductorPicks += 1
            conductorSettling = true
            return
        }
        var p = NavigationPath()
        p.append(main)
        let t = target ?? (tab == .settings ? .projects : tab)
        tab = t
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard revision == navigationRevision, c === currentConnection, c.currentSpaceId == space else { return }
            switch t {
            case .projects: projectsPath = p
            case .activity: activityPath = p
            case .chat: chatPath = p
            case .search, .settings: break
            }
        }
    }

    private var currentConnection: Connection? { app.selected.map { app.connection(for: $0) } }

    /// The shape changed under an open conversation: put it where the new
    /// shape keeps one. To the phone shape, it goes on the Projects tab's
    /// stack; to two columns, it becomes the second column. A conversation
    /// already left (Back pressed on the phone) is not brought back. An agent
    /// keeps its agents list under it either way.
    private func carryOver(from was: UserInterfaceSizeClass?, to now: UserInterfaceSizeClass?) {
        guard was != nil, was != now else { return }
        if now == .regular {
            let somethingOpen = [projectsPath, activityPath, chatPath].contains { !$0.isEmpty }
            guard somethingOpen, let chat = lastOpened else { return }
            projectsPath = NavigationPath()
            activityPath = NavigationPath()
            chatPath = NavigationPath()
            path = NavigationPath()
            if let c = currentConnection, isAgent(c, chat) { openAgent(chat, c) } else if let c = currentConnection, chat.isConductorMain { openMain(chat, c) } else { shown = chat }
        } else if let agent = agentChat ?? narrowAgent, let c = currentConnection {
            agentChat = nil
            narrowAgent = nil
            path = NavigationPath()
            openAgent(agent, c, tab: .projects)
        } else if let chat = shown {
            tab = .projects
            projectsPath = NavigationPath()
            if let c = currentConnection, isAgent(c, chat) { openAgent(chat, c, tab: .projects) } else { projectsPath.append(chat) }
            path = NavigationPath()
        }
    }

    /// ⌘K's palette for the paired Mac.
    @ViewBuilder
    private var palette: some View {
        if let machine = app.selected {
            let c = app.connection(for: machine)
            CommandPalette(
                connection: c,
                current: paletteProject(c),
                currentChat: chatOnScreen,
                openChat: { go(to: $0) },
                openProject: { ws in openProject(ws, c) },
                newChat: { ws, draft in startChat(in: ws, c, draft: draft) },
                // On a phone Settings is a tab; a second sheet over the one going away would not come.
                openSettings: { if width == .regular { showSettings = true } else { tab = .settings } },
                close: { showPalette = false })
                // Drawing it can take longer than a key is down: from here on a repeat would close it again.
                .onAppear { paletteKey.saw(at: .now) }
        }
    }

    /// Put a conversation on screen, in whichever shape the app is in.
    private func go(to candidate: WireChat) {
        guard let c = currentConnection, let chat = c.selectDestination(chatId: candidate.id) else { CursorHandOver.shared.stop(); return }
        CursorHandOver.shared.aim(at: chat.id)
        navigationRevision += 1

        if let c = currentConnection, isAgent(c, chat) { openAgent(chat, c); return }
        if chat.isConductorMain, let c = currentConnection { openMain(chat, c, tab: .projects); return }
        if width == .regular {
            setTiles([])
            agentChat = nil; narrowAgent = nil
            agentsPath = NavigationPath(); agentsCue = nil
            path = NavigationPath()
            shown = chat
        } else {
            tab = .projects
            projectsPath = NavigationPath()
            projectsPath.append(chat)
        }
    }

    /// A project from ⌘K: its Main, latest ordinary chat, or a new chat; never an arbitrary agent.
    private func openProject(_ candidate: WireWorkspace, _ c: Connection) {
        guard let ws = c.tree.flatMap(\.workspaces).first(where: { $0.id == candidate.id }) else { return }
        if let space = ws.spaceId { c.selectSpace(space) }
        let projectChats = c.chats.filter { $0.workspaceId == ws.id && !$0.isArchived }
        if let latest = projectChats.first(where: { $0.isConductorMain })
            ?? projectChats.filter({ $0.conductor == nil }).max(by: { $0.updatedAt < $1.updatedAt }) {
            go(to: latest)
        } else {
            startChat(in: ws, c)
        }
    }

    /// The chat your typing goes to; nil on a list.
    private var chatOnScreen: WireChat? {
        if width == .regular { return tiles.count >= 2 && tiles.indices.contains(focusedTile) ? tiles[focusedTile] : agentChat ?? narrowAgent ?? shown }
        return openDepth > 0 ? lastOpened : nil
    }

    /// What each key of `Shortcut.all` does now; one that has nothing to do is not there.
    private var shortcutActs: [String: () -> Void] {
        guard let c = currentConnection else { return [:] }
        var act: [String: () -> Void] = [
            "new-chat-here": { newChatFromKeyboard() },
            "settings": { showSettings = true },
            "shortcuts": { c.listsState.sheet = c.listsState.sheet == .shortcuts ? nil : .shortcuts },
            "new-group": { Task { do { try await c.createGroup(name: "New group") } catch { c.listsState.error = error.localizedDescription } } }
        ]
        if width == .regular {
            act["sidebar"] = { withAnimation(AppMotion.animation(.navigation)) { columns = columns == .detailOnly ? .all : .detailOnly } }
        }
        if tiles.count >= 2 {
            act["next-tile"] = { focusedTile = (focusedTile + 1) % tiles.count }
            act["prev-tile"] = { focusedTile = (focusedTile + tiles.count - 1) % tiles.count }
        }
        if let chat = chatOnScreen, let live = c.chats.first(where: { $0.id == chat.id }), live.live { act["stop"] = { c.act(.stop(live)) } }
        let mains = c.conductorSectionRows.compactMap { row in c.visibleChats.first { $0.id == row.mainChatId } }
        if !mains.isEmpty {
            let here = chatOnScreen.flatMap { chat in mains.first { $0.workspaceId == chat.workspaceId } }
            if let here { act["conductor"] = { openMain(here, c) } }
            act["next-conductor"] = { if let m = Shortcut.step(mains, from: here, by: 1) { openMain(m, c) } }
            act["prev-conductor"] = { if let m = Shortcut.step(mains, from: here, by: -1) { openMain(m, c) } }
        }
        return act
    }

    private func newChatFromKeyboard() {
        guard let machine = app.selected else { return }
        let c = app.connection(for: machine)
        let current = (agentChat ?? shown ?? lastOpened).map { workspace(c, for: $0) }
        guard let ws = current ?? c.tree.flatMap(\.workspaces).first(where: { $0.isComputer }) else { return }
        startChat(in: ws, c)
    }

    private func paletteProject(_ c: Connection) -> WireWorkspace? {
        if let chat = agentChat ?? narrowAgent ?? shown ?? lastOpened,
           let ws = c.visibleTree.flatMap(\.workspaces).first(where: { $0.id == chat.workspaceId }) { return ws }
        return c.visibleTree.flatMap(\.workspaces).first { $0.isComputer }
    }

    private func startChat(in ws: WireWorkspace, _ c: Connection, draft: String = "") {
        navigationRevision += 1
        let revision = navigationRevision
        let space = c.currentSpaceId
        Task {
            do {
                let id = try await c.createChat(workspaceId: ws.id, space: space)
                if !draft.isEmpty { UserDefaults.standard.set(draft, forKey: "draft:" + id) }
                guard revision == navigationRevision, c === currentConnection, c.currentSpaceId == space,
                      let chat = c.chats.first(where: { $0.id == id }) else { return }
                go(to: chat)
            } catch {
                guard revision == navigationRevision, c === currentConnection else { return }
                chatCreationError = error.localizedDescription
            }
        }
    }

    /// Navigate to the chat a notification named, once its Mac has told us about it.
    /// The stack of the tab on screen (a phone).
    private var openDepth: Int {
        switch tab {
        case .projects: projectsPath.count
        case .activity: activityPath.count
        case .chat: chatPath.count
        case .search, .settings: 0
        }
    }

    private func rememberOpen() {
        // Not before the last run's place is back, or this would write over it.
        guard !restorePending else { return }
        savedTab = tab.rawValue
        let open = width == .regular ? (agentChat ?? narrowAgent ?? shown) : (openDepth > 0 ? lastOpened : nil)
        savedChatId = open?.id ?? ""
    }

    /// Put back the tab and the conversation the last run had open.
    private func restore() {
        guard restorePending, let machine = app.selected else { return }
        // A tapped notification says where to go; it wins.
        if app.openChatId != nil { restorePending = false; return }
        let c = app.connection(for: machine)
        if width != .regular, let t = AppTab(rawValue: savedTab), t != .settings, t != .search,
           !ProcessInfo.processInfo.arguments.contains("-tab") { tab = t }
        guard !savedChatId.isEmpty else { restorePending = false; return }
        guard let chat = c.chats.first(where: { $0.id == savedChatId }) else {
            // Gone from the Mac's list: nothing to put back. Until the list
            // has come, keep waiting (chatsVersion calls again).
            if c.state == .connected { restorePending = false }
            return
        }
        restorePending = false
        if isAgent(c, chat) {
            openAgent(chat, c, tab: tab == .settings ? .projects : tab)
        } else if chat.isConductorMain, width == .regular {
            openMain(chat, c)
        } else if width == .regular {
            shown = chat
        } else {
            // A beat later, as openPending does: pushed during setup, the chat's
            // hidden tab bar was lost.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                switch tab {
                case .projects: projectsPath.append(chat)
                case .activity: activityPath.append(chat)
                case .chat: chatPath.append(chat)
                case .search, .settings: break
                }
            }
        }
    }

    private func openPending() {
        guard let chatId = app.openChatId, let machine = app.selected else { return }
        let c = app.connection(for: machine)
        guard let chat = c.chats.first(where: { $0.id == chatId }) else { return }
        CursorHandOver.shared.aim(at: chat.id)
        if isAgent(c, chat) {
            // An agent's notification: the agent, with its agents list under it (on Today's stack, on a phone).
            openAgent(chat, c, tab: .activity)
        } else if chat.isConductorMain {
            openMain(chat, c, tab: .activity)
        } else if width == .regular {
            path = NavigationPath()
            shown = chat
        } else {
            tab = .activity
            activityPath = NavigationPath()
            // A beat later, not in the same update: pushed while the tab bar was
            // still being set up (a notification opening the app), the chat's
            // "hide the tab bar" was lost, and the bar sat beside or under the
            // conversation — down the whole side of an iPhone Duo's cover screen.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                activityPath.append(chat)
            }
        }
        app.openChatId = nil
    }
}

/// Runs `act` when the paired Mac gets chosen (a body this long cannot take one more onChange).
private struct WhenMacChosen: ViewModifier {
    let id: String?
    let act: () -> Void
    func body(content: Content) -> some View { content.onChange(of: id) { _, _ in act() } }
}

struct WelcomeView: View {
    var onPair: () -> Void
    /// Look around with a made-up Mac: for anyone who has no Mac to pair yet.
    var onDemo: () -> Void = {}

    var body: some View {
        // Centred by the spacers while it fits, scrolling once it doesn't —
        // otherwise the larger text sizes squeeze the copy until the headline
        // truncates rather than wrapping.
        GeometryReader { geo in
            ScrollView {
                content.frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.panel)
        .navigationTitle("Superagent")
    }

    private var content: some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.accent).frame(width: 84, height: 84)
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accentFg).frame(width: 26, height: 26)
            }
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            Text("Your Mac, in your pocket")
                .superFont(24, weight: .bold).foregroundStyle(Theme.textPrimary)
            Text("Follow the agent, send it work, approve what it asks — from anywhere. Pair once; no accounts, no setup.")
                .superFont(15)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 28)
            conductorNote
            Spacer()
            Button(action: onPair) {
                Text("Pair a Mac")
                    .superFont(16, weight: .semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(Theme.accentFg)
            }
            .buttonStyle(.hoverPlain)
            .padding(.horizontal, 24)
            Text("On the Mac: Settings → Phone → Show pairing code")
                .font(.footnote)
                .foregroundStyle(Theme.textTertiary)
            // The app works with a Mac running Superagent; this shows what that
            // looks like without one: sample projects, chats, calendar and to-dos.
            Button(action: onDemo) {
                Text("Try the demo")
                    .superFont(15, weight: .semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(Theme.textPrimary)
            }
            .buttonStyle(.hoverPlain)
            .padding(.horizontal, 24)
            .accessibilityIdentifier("try-demo")
            Text("Sample data on this \(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "phone") only. Nothing is sent anywhere.")
                .font(.caption)
                .foregroundStyle(Theme.textTertiary)
                .padding(.bottom, 24)
        }
    }

    /// The Conductor, Superagent's headline feature, in the landing's words: what the phone is for
    /// once one runs on the Mac.
    private var conductorNote: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 32, height: 32)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("One conversation. A whole team.")
                    .superFont(15, weight: .semibold)
                    .foregroundStyle(Theme.textPrimary)
                Text("Start a Conductor on your Mac: it plans the work and runs agents side by side. Answer what needs you from here.")
                    .superFont(13)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.textTertiary.opacity(0.2)))
        .padding(.horizontal, 24)
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("welcome-conductor")
    }
}

/// Saves every project's icon for pushes (ProjectIconCache.keepForPushes) once
/// the phone is connected, and again when the project list or an icon changes.
private struct PushIconsKept: ViewModifier {
    let connection: Connection

    private var projects: [WireWorkspace] {
        connection.tree.flatMap(\.workspaces).filter { !$0.isBrowser && !$0.isComputer }
    }
    private var key: String {
        guard connection.state == .connected else { return "" }
        return projects.map { ProjectIconCache.key(machine: connection.machine.id, workspace: $0) }.joined(separator: "\n")
    }

    func body(content: Content) -> some View {
        content.task(id: key) {
            guard !key.isEmpty else { return }
            let c = connection
            for ws in projects {
                ProjectIconCache.shared.keepForPushes(key: ProjectIconCache.key(machine: c.machine.id, workspace: ws)) {
                    try await c.projectIcon(workspaceId: ws.id, path: ws.path)
                }
            }
        }
    }
}
