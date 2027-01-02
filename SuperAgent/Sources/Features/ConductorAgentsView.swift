import SwiftUI
import PhotosUI

/// Where the Mac's tree sits: a spine down the left, a wire that bends into the status dot on each card's left edge.
enum Spine {
    static let x: CGFloat = 14
    /// The card's left edge, where its status dot sits.
    static let cardX: CGFloat = 30
    static let elbowEnd: CGFloat = 30
    static let dotY: CGFloat = 21
    static let radius: CGFloat = 14
}

/// The vertical wire, top to bottom of whatever it is drawn behind.
struct SpineLine: Shape {
    var to: CGFloat? = nil
    var from: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        var p = Path(); p.move(to: CGPoint(x: Spine.x, y: from)); p.addLine(to: CGPoint(x: Spine.x, y: to ?? rect.height)); return p
    }
}

/// From the spine, down and round into the card's dot (`.cd-tree.cards .cr::before`).
struct ElbowShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: Spine.x, y: 0))
        p.addLine(to: CGPoint(x: Spine.x, y: Spine.dotY - 10))
        p.addQuadCurve(to: CGPoint(x: Spine.x + 10, y: Spine.dotY), control: CGPoint(x: Spine.x, y: Spine.dotY))
        p.addLine(to: CGPoint(x: Spine.elbowEnd, y: Spine.dotY))
        return p
    }
}

/// A custom group's small tile: its topic key's symbol and tint (the Mac's keys, iPhone and speed included).
struct GroupIcon: View {
    let key: String?
    var body: some View {
        let topic = AgentTopic(rawValue: key ?? "")
        let symbol = switch key {
        case "phone": "iphone"
        case "performance": "gauge.with.dots.needle.67percent"
        case "feature": "star"
        default: (topic ?? .default).symbol
        }
        let tint = topic?.tint ?? Theme.textSecondary
        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
            .fill(topic?.tint.map { $0.opacity(0.15) } ?? Theme.hover)
            .frame(width: 16, height: 16)
            .overlay(Image(systemName: symbol).font(.system(size: 8.5, weight: .medium)).foregroundStyle(tint))
            .accessibilityHidden(true)
    }
}

/// The group name being asked for: a new group for an agent, or a group's new name.
enum GroupNaming: Equatable {
    case new(String), rename(String)
    var isNew: Bool { if case .new = self { return true }; return false }
    var title: String { isNew ? "New group" : "Rename group" }
}

/// An agent to pulse in the list, and when (a fresh token each time: tapping the same receipt twice pulses twice).
struct AgentCue: Equatable { var chatId: String; var token = UUID() }

/// A project's Conductor as the Mac's Agents list shows it: one card per agent on a spine, a wire bending into each
/// card's status dot, a filter row (one per state) instead of group headers. Tap a card to go inside it.
/// The routing switch and Main's memory sit on top.
struct ConductorAgentsView: View {
    /// The Conductor's chat is on screen beside this list: its cards can be dragged onto it.
    @Environment(\.conductorChatBeside) private var dragToChat
    /// Read along by the chat beside it: this list's poll serves both.
    @Environment(\.conductorFeed) private var feed
    let connection: Connection
    let workspace: WireWorkspace
    /// Open with this agent pulsed (a receipt in Main was tapped).
    var cue: String? = nil
    /// Go inside an agent: push its own conversation (its transcript and a composer that writes to it).
    var openChat: (WireChat) -> Void = { _ in }
    @Environment(AppState.self) private var app

    @State private var state: WireConductorState?
    @State private var error: String?
    @State private var query = ""
    @State private var filter: AgentFilter = .active
    @State private var inspecting: WireConductorSession?
    @State private var answering: RequestToAnswer?
    @State private var inspectedForTest = false
    @State private var showMemory = false
    @State private var showRules = false
    @State private var showAutoAllow = false
    @State private var showConnect = false
    @State private var showMove = false
    @State private var autoAllowAsk: SecureAsk?
    @State private var autoAllowProblem: String?
    @State private var moveNote: String?
    @State private var shownCommands: Set<String> = []
    @State private var lastNeeding = -1
    @State private var known: Set<String>?
    @State private var fresh: Set<String> = []
    @State private var pulse: AgentCue?
    @State private var cueHandled = false
    /// Naming a group: a new one for an agent, or a rename (the alert's text field).
    @State private var naming: GroupNaming?
    @State private var groupName = ""

    private var sessions: [WireConductorSession] { state?.sessions ?? [] }
    /// What waits for the person here, one after another.
    private var decisions: [Decision] { state.map(Decision.open) ?? [] }
    private var groups: [WireAgentGroup] { state?.groups ?? [] }
    /// Cards that changed section stay in the old one a moment, then glide (Protocol/SectionLinger.swift).
    @State private var linger = SectionLinger()
    @State private var lingerTimer: Task<Void, Never>?
    /// The list is moving under a finger or gliding: what a poll brings then is put in place without animation.
    /// News that only rewords cards waits until it stops: it makes the list measure dozens of rows again in one frame.
    private final class Scrolling { var now = false; var held: WireConductorState? }
    @State private var scrolling = Scrolling()
    @State private var answerRest = AnswerRest()
    private var allCards: [WireConductorSession] {
        let real = Dictionary(sessions.map { ($0.chatId, $0) }, uniquingKeysWith: { a, _ in a })
        return orderAgents(linger.placed(sessions), filter: filter, query: query, groups: groups).map { real[$0.chatId] ?? $0 }
    }
    /// Stopped agents (no report, nothing they wait on) sit in a quiet section below the rest, folded until opened;
    /// a search shows them (rules v10, as the Mac's list does).
    @AppStorage("cove.stoppedOpen") private var stoppedOpen = false
    /// The ordered list, the stopped ones among it, whether they are folded away, and what is shown: worked out
    /// ONCE per pass. They were three separate properties, each re-sorting every agent, and the body read
    /// `cards` for every row (`cards[i - 1]`, `cards.count`): with 60 agents a pass sorted the list hundreds of times.
    private struct Layout {
        var all: [WireConductorSession]
        var stopped: [WireConductorSession]
        var stoppedFolded: Bool
        var cards: [WireConductorSession]
    }
    private var layout: Layout {
        let all = allCards
        let stopped = all.filter { agentSection($0, groups: groups) == .stopped }
        let folded = !stoppedOpen && filter == .active && !searching && !stopped.isEmpty
        return Layout(all: all, stopped: stopped, stoppedFolded: folded,
                      cards: folded ? all.filter { agentSection($0, groups: groups) != .stopped } : all)
    }
    private var stopped: [WireConductorSession] { layout.stopped }
    private var stoppedFolded: Bool { layout.stoppedFolded }
    private var cards: [WireConductorSession] { layout.cards }
    /// Section labels show only while there are custom groups to set apart, and never in a search.
    /// Held agents are a section of their own, so then the rest gets its label too.
    private var showSections: Bool { (!groups.isEmpty || sessions.contains(where: \.isQueued)) && !searching && filter == .active }
    /// What this package adds, only from a Mac that answers it.
    private var full: Bool { connection.agentsLevel >= 1 }
    private var stuck: [WireConductorSession] { full ? sessions.filter { $0.isOnUsedUpAccount() } : [] }
    /// Search shows up once the list is long enough to need it (the Mac's is the same).
    private var searchable: Bool { sessions.count > 8 || searching }
    private var liveCount: Int { sessions.filter { $0.status != "closed" }.count }
    /// "Not finished…" / "Later…": the agent and the state waiting for its one-line note.
    /// How often the list asks the Mac; UI tests (`-conductorPollFast`) ask every 0.3 s so a reload lands mid-glide.
    static var pollEvery: Duration {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-conductorPollFast") { return .milliseconds(300) }
        #endif
        return .seconds(3)
    }
    #if DEBUG
    @State private var glideFrom: Date?
    @State private var glides: [Int] = []
    #endif
    @State private var marking: (WireConductorSession, String)?
    /// The Mac's question about closing or deleting an agent, while it is up.
    @State private var macAsk: WireMacAsk?
    @State private var markNote = ""
    /// The failed "Ask for a report" on screen.
    @State private var approvalProblem: String?
    @State private var shownReport: ReportAsk?

    private var needing: Int { sessions.filter { $0.status == "needs-you" }.count }
    private var working: Int { sessions.filter { $0.status == "working" }.count }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let layout = self.layout
        let cards = layout.cards
        let stoppedFolded = layout.stoppedFolded
        return ScrollViewReader { proxy in
            List {
                if let state {
                    if sessions.isEmpty {
                        VStack(spacing: 0) { agentsRoot(state); notices(state) }
                            .listRowBackground(Theme.content).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                        emptySection
                    } else {
                        VStack(spacing: 0) {
                            agentsRoot(state)
                            AgentFilterRow(filter: $filter, counts: AgentFilter.counts(sessions))
                            notices(state)
                            if filter == .closed, let days = state.cleanupDays {
                                // The Mac's rule for closed agents, as its Closed list says it.
                                Text(ConductorCleanupWords.closedRuleLine(days: days, asks: state.cleanupAsks == true))
                                    .superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, Spine.cardX).padding(.trailing, 14).padding(.bottom, 8)
                                    .accessibilityIdentifier("closed-rule")
                            }
                        }
                        .listRowBackground(Theme.content).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                        if cards.isEmpty && !stoppedFolded {
                            Text(emptyLine).superFont(13).foregroundStyle(Theme.textTertiary)
                                .padding(.leading, Spine.cardX).listRowBackground(Color.clear).listRowSeparator(.hidden)
                        }
                        ForEach(Array(cards.enumerated()), id: \.element.chatId) { i, s in
                            let sec = agentSection(s, groups: groups)
                            if (showSections || (sec == .stopped && filter == .active && !searching)),
                               i == 0 || agentSection(cards[i - 1], groups: groups) != sec {
                                sectionHeader(sec)
                            }
                            card(s, isLast: i == cards.count - 1 && !stoppedFolded)
                        }
                        if stoppedFolded { stoppedToggle }
                    }
                } else if let error {
                    Text(error).superFont(13).foregroundStyle(Theme.textSecondary).listRowBackground(Color.clear)
                } else {
                    HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            // It refreshes every few seconds; a pull asks now (after the Mac wakes, say).
            .refreshable { await load() }
            .modifier(OwnMacAsk(connection: connection, ask: $macAsk) { Task { await load() } })
            // A row whose activity moves it glides to its new place instead of jumping; none does while a card waits for an answer.
            .motionRows(cards.map(\.chatId))
            .modifier(StandsWhileAsking(asking: cards.contains(where: \.hasRequest)))
            .listSectionSpacing(0)
            .scrollContentBackground(.hidden)
            .background(Theme.content)
            .onChange(of: pulse) { _, p in
                guard let p else { return }
                withAnimation(AppMotion.animation(.navigation)) { proxy.scrollTo(p.chatId, anchor: UnitPoint(x: 0.5, y: 0.3)) }
            }
        }
        // The title its agents' Back carries (the bar shows the project and counts instead).
        .navigationTitle("All agents")
        .navigationBarTitleDisplayMode(.inline)
        // One pill width for the whole list (its longest id), so the titles line up.
        .environment(\.agentRefChars, sessions.compactMap { $0.ref?.count }.max() ?? 0)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(workspace.name).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                    summaryText
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 14) {
                    if connection.conductorRulesSupported {
                        Button { showRules = true } label: { Image(systemName: "list.bullet.rectangle") }
                            .accessibilityLabel("Conductor rules").accessibilityIdentifier("conductor-rules")
                    }
                    Button { showMemory = true } label: { Image(systemName: "brain") }
                        .accessibilityLabel("Main's memory").accessibilityIdentifier("conductor-memory")
                }
            }
        }
        .alert(naming?.title ?? "", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Waiting on Apple", text: $groupName)
                .accessibilityIdentifier("group-name")
            Button("Cancel", role: .cancel) { naming = nil }
            Button(naming?.isNew == true ? "Create" : "Save") { saveName() }
                .accessibilityIdentifier("group-save")
        } message: {
            Text(naming?.isNew == true ? "Agents in a group stay together in the list. Needs you still shows at the top." : "")
        }
        .sheet(isPresented: $showMemory) {
            ConductorMemorySheet(connection: connection, workspaceId: workspace.id)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showRules) {
            ConductorRulesSheet(connection: connection, workspaceId: workspace.id, projectName: workspace.name)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showAutoAllow, onDismiss: { Task { await load() } }) {
            AutoAllowRulesSheet(connection: connection).presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showConnect) {
            ConnectChatsSheet(connection: connection, workspaceId: workspace.id) { Task { await load() } }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showMove) {
            MoveAgentsSheet(connection: connection, workspaceId: workspace.id, stuck: stuck) { Task { await load() } }
                .presentationDetents([.medium, .large])
        }
        .modifier(AutoAllowAsk(connection: connection, ask: $autoAllowAsk, problem: $autoAllowProblem) { _ in Task { await load() } })
        .task { if full { await connection.loadAccounts() } }
        .answersRequest($answering, on: connection) { Task { await load() } }
        .sheet(item: $inspecting) { s in
            SessionInspectorSheet(connection: connection, session: s, workspaceId: workspace.id,
                                  request: state?.oneByOne == true ? RequestToAnswer(in: workspace, open: decisions, at: s.chatId) : nil,
                                  open: { id in
                                      inspecting = nil
                                      if let chat = connection.chats.first(where: { $0.id == id }) { openChat(chat) } else { app.openChatId = id }
                                  },
                                  changed: { Task { await load() } })
                // A report needs the room; the last messages alone start half way up.
                .presentationDetents(full ? [.large] : [.medium, .large])
        }
        .task {
            while !Task.isCancelled {
                await load()
                #if DEBUG
                // UI tests: `-inspectAgent first` opens the first agent's card (its own composer) directly.
                if inspecting == nil, !inspectedForTest, UserDefaults.standard.string(forKey: "inspectAgent") != nil,
                   let s = (UserDefaults.standard.string(forKey: "inspectAgent") == "todos"
                            ? sessions.first(where: { $0.progress?.items?.isEmpty == false }) : nil)
                       ?? sessions.first(where: { $0.status != "closed" }) ?? sessions.first {
                    inspectedForTest = true
                    inspecting = s
                }
                #endif
                try? await Task.sleep(for: Self.pollEvery)
            }
        }
        .accessibilityIdentifier("conductor-agents")
        #if DEBUG
        .overlay(alignment: .bottomLeading) {
            if Self.pollEvery < .seconds(1) {
                Text("glides: " + glides.map(String.init).joined(separator: ","))
                    .font(.system(size: 1)).opacity(0.01).allowsHitTesting(false)
                    .accessibilityIdentifier("inertia-debug")
            }
        }
        #endif
        .onScrollPhaseChange { old, phase in
            scrolling.now = phase != .idle
            if phase == .idle, let held = scrolling.held { scrolling.held = nil; state = held }
            answerRest.scrolling = phase == .interacting || phase == .decelerating
            #if DEBUG
            // UI tests (`-conductorPollFast`): how long each glide after the finger lifted lasted, in ms.
            if phase == .decelerating { glideFrom = Date() }
            if old == .decelerating, let from = glideFrom {
                glides.append(Int(Date().timeIntervalSince(from) * 1000)); glideFrom = nil
            }
            #endif
        }
        .alert("Couldn’t ask for a report", isPresented: Binding(get: { shownReport != nil }, set: { if !$0 { shownReport = nil } }),
               presenting: shownReport) { r in
            Button("Cancel", role: .cancel) { connection.dismissReport(r) }
            // The same id, so the Mac takes it once even if the first one arrived.
            Button("Try again") { askForReport(chatId: r.chatId, title: r.title, text: r.text, id: r.id) }
        } message: { r in
            Text("Asking “\(r.title)” failed: \(r.why).")
        }
        // One at a time, the oldest first. The next waits until this one is off the screen: an alert
        // put up while another is leaving does not show.
        .approvalProblem($approvalProblem)
        .background {
            Color.clear.alert("The account was not changed", isPresented: Binding(get: { moveNote != nil }, set: { if !$0 { moveNote = nil } })) {
                Button("OK") {}
            } message: { Text(moveNote ?? "") }
        }
        .task(id: [connection.failedReport?.id, shownReport?.id]) {
            guard shownReport == nil, connection.failedReport != nil else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { shownReport = connection.failedReport }
        }
        .alert(marking?.1 == "later" ? "Later" : "Not finished",
               isPresented: Binding(get: { marking != nil }, set: { if !$0 { marking = nil } })) {
            TextField("A note (optional)", text: $markNote)
            Button("Cancel", role: .cancel) { marking = nil }
            Button("Mark") {
                if let m = marking { agent(m.0, "mark", state: m.1, note: markNote.trimmingCharacters(in: .whitespaces)) }
                marking = nil
            }
        } message: {
            Text(marking?.1 == "later" ? "Work is left and nothing runs now." : "It stopped before finishing.")
        }
    }

    private var summaryText: Text {
        if liveCount == 0 { return Text("No agents yet").foregroundStyle(Theme.textSecondary).font(.system(size: 11)) }
        var t = Text("\(liveCount) \(liveCount == 1 ? "agent" : "agents")").foregroundStyle(Theme.textSecondary)
        if needing > 0 { t = t + Text(" · \(needing) \(needing == 1 ? "needs" : "need") you").foregroundStyle(CD.needsYou) }
        if working > 0 { t = t + Text(" · \(working) working").foregroundStyle(CD.working) }
        return t.font(.system(size: 11))
    }

    private var summaryLine: String {
        if liveCount == 0 { return "No agents yet" }
        var bits = ["\(liveCount) \(liveCount == 1 ? "agent" : "agents")"]
        if needing > 0 { bits.append("\(needing) \(needing == 1 ? "needs" : "need") you") }
        if working > 0 { bits.append("\(working) working") }
        return bits.joined(separator: " · ")
    }

    // MARK: Main

    /// Routing and Auto-allow, in the agents panel's ⋯ (2026-12-22: as two rows they took the top of the screen).
    /// Each shows where it stands: a check on the routing mode, a check on Auto-allow, and its words as headers.
    private func settingsMenu(_ state: WireConductorState) -> some View {
        Menu {
            // Two checkable items, not an inline Picker: in a menu that dropped the section's "Routing" header.
            Section("Routing") {
                Toggle(isOn: Binding(get: { state.routing != "auto" }, set: { if $0 { setRouting("confirm") } })) {
                    Text("Confirm"); Text("Asks before routing")
                }
                Toggle(isOn: Binding(get: { state.routing == "auto" }, set: { if $0 { setRouting("auto") } })) {
                    Text("Auto"); Text("Routes agents by itself")
                }
            }
            if let aa = state.autoAllow {
                Section {
                    Toggle(isOn: Binding(get: { aa.on }, set: { setAutoAllow($0) })) {
                        Text("Auto-allow")
                        Text(aa.on ? "Permission requests are allowed at once" : "Agents ask before commands and edits")
                    }
                    if aa.on {
                        Toggle("Keep on after restart", isOn: Binding(get: { aa.keep }, set: { setAutoAllow(true, keep: $0) }))
                    }
                    if full { Button("All Auto-allow rules…") { showAutoAllow = true } }
                } header: {
                    Text(aa.on ? "Auto-allow on · computer use, logins and the phone remote still ask" : "Auto-allow off")
                }
            }
            if full {
                Section {
                    Button { showMove = true } label: { Label("Used-up account…", systemImage: "arrow.left.arrow.right") }
                    Button { showConnect = true } label: { Label("Connect existing chats…", systemImage: "link.badge.plus") }
                }
            }
        } label: {
            HStack(spacing: 6) {
                // Auto-allow on stays in sight: it lets agents run commands without asking.
                if state.autoAllow?.on == true {
                    Image(systemName: "checkmark.shield.fill").superFont(14).foregroundStyle(ConductorSidebarRow.amberEdge)
                        .accessibilityIdentifier("conductor-auto-allow-on")
                }
                Image(systemName: "ellipsis").superFont(15, weight: .semibold).foregroundStyle(Theme.textSecondary)
            }
            .frame(minWidth: 36, minHeight: 32)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(full ? "Conductor settings" : "Routing and Auto-allow")
        .accessibilityIdentifier("conductor-settings-menu")
    }

    /// The agents' search, compact in the panel's own header row (never the window's bar, which on an unfolded
    /// iPhone Duo drew it across the Conductor chat too).
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").superFont(13).foregroundStyle(Theme.textTertiary)
            TextField(Self.searchPrompt, text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
                .superFont(14).foregroundStyle(Theme.textPrimary)
                .accessibilityIdentifier("agents-search")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").superFont(13) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textTertiary).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Theme.card, in: Capsule())
        .overlay(Capsule().stroke(Theme.border, lineWidth: 0.5))
        .frame(maxWidth: 260)
    }

    static let searchPrompt = "Search agents, #142 or WD-299"

    private var emptySection: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up").superFont(26).foregroundStyle(Theme.textTertiary)
            Text("Tell the Conductor what you want done").superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
            Text("It starts an agent for each piece of work, and they show up here.")
                .superFont(13).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 28)
        .listRowBackground(Theme.content).listRowSeparator(.hidden)
    }

    /// Under the filters: main is behind, and agents that stopped on a used-up account.
    @ViewBuilder private func notices(_ state: WireConductorState) -> some View {
        if full, state.mainBehind != nil || !stuck.isEmpty {
            VStack(spacing: 8) {
                if let b = state.mainBehind {
                    MainBehindBar(connection: connection, workspaceId: workspace.id, behind: b) { await load() }
                }
                if !stuck.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "gauge.with.dots.needle.100percent").superFont(13).foregroundStyle(ConductorSidebarRow.amberEdge)
                        Text(stuck.count == 1 ? "1 agent is on a used-up account." : "\(stuck.count) agents are on a used-up account.")
                            .superFont(13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button { showMove = true } label: {
                            Text("Move…").superFont(13, weight: .semibold).foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 12).frame(minHeight: 34).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("conductor-move-stuck")
                    }
                    .padding(.leading, 12).padding(.trailing, 2)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(.leading, Spine.cardX).padding(.trailing, 14).padding(.bottom, 10)
            .background(alignment: .topLeading) { SpineLine().stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5) }
        }
    }

    // MARK: The tree

    /// "AGENTS 14" on the root dot of the spine.
    /// With the search (once the list is long) and the ⋯ for Routing and Auto-allow at its right.
    private func agentsRoot(_ state: WireConductorState) -> some View {
        HStack(spacing: 8) {
            Text("AGENTS").superFont(11, weight: .semibold).tracking(0.8).foregroundStyle(Theme.textSecondary)
                .fixedSize()
            Text("\(liveCount)").superFont(11, weight: .semibold).foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 7).padding(.vertical, 1).background(Theme.hover, in: Capsule())
                .fixedSize()
            Spacer(minLength: 4)
            if searchable { searchField }
            // In this row, so no card moves when a second one waits.
            if decisions.count > 1 {
                Button { Haptics.tap(); answering = RequestToAnswer(in: workspace, open: decisions) } label: {
                    Text("One by one").superFont(13, weight: .semibold).foregroundStyle(CD.needsYou)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).fixedSize()
                .accessibilityHint("Goes through everything that waits for you, one after another")
                .accessibilityIdentifier("decisions-one-by-one")
            }
            settingsMenu(state)
        }
        .padding(.leading, Spine.cardX).padding(.trailing, 8).frame(height: 44)
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                SpineLine(from: 22).stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5)
                Circle().fill(Theme.textTertiary).frame(width: 10, height: 10).position(x: Spine.x, y: 22)
            }
        }
        .modifier(ClearOfClock())
        .accessibilityAddTraits(.isHeader)
    }

    private var emptyLine: String {
        if searching { return "No agent matches “\(query)”." }
        return filter.empty
    }

    /// Hold what changed section where it was, and wake up when the hold (or the arrival highlight) ends.
    private func stepLinger(_ list: [WireConductorSession], first: Bool = false) {
        linger.step(list, now: Date(), first: first, reduced: AppMotion.policy == .quiet)
        lingerTimer?.cancel()
        guard let end = linger.nextEnd else { return }
        let wait = max(0.03, end.timeIntervalSinceNow + 0.02)
        lingerTimer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            if Task.isCancelled { return }
            answerRest.changed()
            withAnimation(sessions.contains(where: \.hasRequest) ? nil : AppMotion.animation(.navigation)) { stepLinger(sessions) }
        }
    }

    private func card(_ s: WireConductorSession, isLast: Bool) -> some View {
        AgentRow(connection: connection, workspaceId: workspace.id, session: s,
                 query: query,
                 isLast: isLast,
                 showCommand: shownCommands.contains(s.chatId),
                 toggleCommand: { toggle(s.chatId) },
                 answer: { approve, turn in if answerRest.takesAnswer(s.chatId) { answer(s, approve, turn: turn) } },
                 answerAsk: { c, picked in if answerRest.takesAnswer(s.chatId) { answerAsk(s, c, picked) } },
                 replyToAsk: { goInside(s) },
                 openRequest: { Haptics.tap(); answering = RequestToAnswer(in: workspace, open: decisions, at: s.chatId) },
                 points: state?.oneByOne == true,
                 cue: pulse?.chatId == s.chatId ? pulse : nil,
                 fresh: fresh.contains(s.chatId),
                 lingerTo: linger.lingers[s.chatId]?.to,
                 arrived: linger.arrived[s.chatId] != nil,
                 cleanupWord: ConductorCleanupWords.word(for: s, days: state?.cleanupDays, asks: state?.cleanupAsks == true),
                 openRunning: { Haptics.tap(); goInside(s) })
            .id(s.chatId)
            #if DEBUG
            .background { if TapWatch.on { TapWatch.Mark(id: s.chatId) } }
            #endif
            .modifier(AnswerPlace(rest: answerRest, key: s.chatId, request: s.requestKey))
            .contentShape(Rectangle())
            // A pointer or trackpad over a card lights it, as the Mac's cards do under the mouse.
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 14, style: .continuous).inset(by: 4))
            .hoverEffect(.highlight)
            .onTapGesture { Haptics.tap(); goInside(s) }
            // Beside the Conductor's chat (iPad, an unfolded Duo): hold a card and drag it onto the chat, and it
            // goes in the message box as an attachment, as on the Mac (AgentChips.Chip).
            .modifier(AgentCardDrag(session: s, on: dragToChat))
            .listRowBackground(Theme.content).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets())
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if s.status == "closed" {
                    Button { act(s, "reopen") } label: { Label("Reopen", systemImage: "arrow.uturn.backward") }.tint(CD.working)
                    if connection.macAsksSupported {
                        Button { ask(s, "delete") } label: { Label("Delete", systemImage: "trash") }.tint(Theme.danger)
                    }
                } else {
                    Button(role: .destructive) { act(s, "close") } label: { Label("Close", systemImage: "xmark.circle") }
                    if s.group == .stopped {
                        Button { askForReport(s) } label: { Label("Ask for a report", systemImage: "text.bubble") }.tint(CD.working)
                    }
                }
            }
            .contextMenu {
                Button { goInside(s) } label: { Label("Open", systemImage: "arrow.right") }
                Button { inspecting = s } label: { Label(full ? "Report and steps" : "Quick look", systemImage: "text.alignleft") }
                if s.status == "closed" {
                    Button { act(s, "reopen") } label: { Label("Reopen", systemImage: "arrow.uturn.backward") }
                } else {
                    if s.group == .stopped { Button { askForReport(s) } label: { Label("Ask for a report", systemImage: "text.bubble") } }
                    if connection.conductorAgentActions { agentMenu(s) }
                    AgentAccountMenu(connection: connection, session: s) { moveAccount(s, $0) }
                    if connection.conductorGroupsSupported { groupMenu(s) }
                    Button { act(s, "disconnect") } label: { Label("Disconnect from Main", systemImage: "link.badge.minus") }
                    Button(role: .destructive) { act(s, "close") } label: { Label("Close", systemImage: "xmark.circle") }
                }
                if connection.macAsksSupported {
                    Button(role: .destructive) { ask(s, "delete") } label: { Label("Delete agent…", systemImage: "trash") }
                }
            }
    }

    // MARK: The card's ⋯ actions (the Mac's AgentStateMenu)

    @ViewBuilder
    private func agentMenu(_ s: WireConductorSession) -> some View {
        if s.queued == true {
            Button { agent(s, "startNow") } label: { Label("Start now", systemImage: "play.fill") }
        }
        if s.slot?.state == "waiting" {
            Button { agent(s, "runNow") } label: { Label("Run now", systemImage: "forward.fill") }
        }
        Menu {
            Button { markNote = ""; marking = (s, "idle") } label: { Label("Not finished…", systemImage: "circle.dashed") }
            Button { markNote = ""; marking = (s, "later") } label: { Label("Later…", systemImage: "moon") }
            Button { agent(s, "mark", state: "done") } label: { Label("Finished", systemImage: "checkmark.circle") }
        } label: { Label("Mark as", systemImage: "checklist") }
        Button { agent(s, "keepUntilDone", on: s.keepUntilDone != true) } label: {
            Label(s.keepUntilDone == true ? "Stop keeping it going" : "Keep going until done",
                  systemImage: s.keepUntilDone == true ? "stop.circle" : "arrow.clockwise.circle")
        }
        Button { agent(s, "keepGoing", on: s.keepOff == true) } label: {
            Label(s.keepOff == true ? "Nudge it when it stops early" : "Don't nudge it",
                  systemImage: s.keepOff == true ? "hand.point.right" : "hand.raised.slash")
        }
    }

    private func agent(_ s: WireConductorSession, _ action: String, state: String? = nil, note: String? = nil, on: Bool? = nil) {
        Haptics.tap()
        Task {
            try? await connection.conductorAgent(workspaceId: workspace.id, chatId: s.chatId, action: action, state: state, note: note, on: on)
            await load()
        }
    }

    private func moveAccount(_ s: WireConductorSession, _ id: String) {
        Haptics.tap()
        Task {
            do { _ = try await connection.moveAgents(workspaceId: workspace.id, chatId: s.chatId, to: id) }
            catch { moveNote = error.localizedDescription }
            await load()
        }
    }

    // MARK: Groups

    /// "Move to group" on a card's long press: the groups, New group…, and Remove from its own.
    @ViewBuilder
    private func groupMenu(_ s: WireConductorSession) -> some View {
        let mine = groups.first { $0.members.contains(s.chatId) }
        Menu {
            ForEach(groups.sorted { $0.at < $1.at }) { g in
                Button {
                    if g.id != mine?.id { group(["kind": .string("add"), "id": .string(g.id), "members": .array([.string(s.chatId)])]) }
                } label: {
                    if g.id == mine?.id { Label(g.name, systemImage: "checkmark") } else { Text(g.name) }
                }
            }
            Button { ask(.new(s.chatId), "") } label: { Label("New group…", systemImage: "plus") }
            if let mine {
                Button(role: .destructive) { group(["kind": .string("remove"), "members": .array([.string(s.chatId)])]) } label: {
                    Label("Remove from \(mine.name)", systemImage: "minus.circle")
                }
            }
        } label: { Label("Move to group", systemImage: "square.stack") }
    }

    /// The folded Stopped section: one quiet row, "STOPPED 6", a tap opens it.
    private var stoppedToggle: some View {
        Button { withAnimation(AppMotion.animation(.change)) { stoppedOpen = true }; Haptics.tap() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").superFont(9, weight: .semibold)
                Text("STOPPED").superFont(10.5, weight: .semibold).tracking(0.6)
                Text("\(stopped.count)").superFont(10.5)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textTertiary)
            .padding(.leading, Spine.cardX + 4).padding(.trailing, 10).padding(.top, 10).padding(.bottom, 8)
            .frame(minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(alignment: .topLeading) { SpineLine().stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5) }
        .listRowBackground(Theme.content).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
        .accessibilityLabel("Stopped, \(stopped.count) agents. Opens the list")
        .accessibilityIdentifier("conductor-stopped-toggle")
    }

    /// A thin label where a section starts: Needs you, a custom group (with its ⋯), or the other agents.
    @ViewBuilder
    private func sectionHeader(_ sec: AgentSection) -> some View {
        if sec == .stopped {
            stoppedHeader(cards.filter { agentSection($0, groups: groups) == .stopped }.count)
        } else {
            plainSectionHeader(sec)
        }
    }

    /// The opened Stopped section's header: "STOPPED 6", a tap folds it again.
    private func stoppedHeader(_ n: Int) -> some View {
        Button { withAnimation(AppMotion.animation(.change)) { stoppedOpen = false }; Haptics.tap() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.down").superFont(9, weight: .semibold)
                Text("STOPPED").superFont(10.5, weight: .semibold).tracking(0.6)
                Text("\(n)").superFont(10.5)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.textTertiary)
            .padding(.leading, Spine.cardX + 4).padding(.trailing, 10).padding(.top, 10).padding(.bottom, 2)
            .frame(minHeight: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(alignment: .topLeading) { SpineLine().stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5) }
        .listRowBackground(Theme.content).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
        .accessibilityLabel("Stopped, \(n) agents. Folds the list")
        .accessibilityIdentifier("conductor-stopped-fold")
    }

    @ViewBuilder
    private func plainSectionHeader(_ sec: AgentSection) -> some View {
        let n = cards.filter { agentSection($0, groups: groups) == sec }.count
        HStack(spacing: 6) {
            switch sec {
            case .needs:
                Text("NEEDS YOU").superFont(10.5, weight: .semibold).tracking(0.6).foregroundStyle(CD.needsYou)
                Text("\(n)").superFont(10.5).foregroundStyle(CD.needsYou.opacity(0.8))
            case .group(let id):
                if let g = groups.first(where: { $0.id == id }) {
                    GroupIcon(key: g.icon)
                    Text(g.name).superFont(12, weight: .semibold).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    Text("\(n)").superFont(11).foregroundStyle(Theme.textTertiary)
                    Spacer(minLength: 4)
                    if connection.conductorGroupsSupported {
                        Menu {
                            Text(g.byPerson ? "Made by you" : "Made by the Conductor")
                            Button { ask(.rename(g.id), g.name) } label: { Label("Rename…", systemImage: "pencil") }
                            Button(role: .destructive) { group(["kind": .string("delete"), "id": .string(g.id)]) } label: {
                                Label("Delete group", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis").superFont(13).foregroundStyle(Theme.textTertiary)
                                .frame(width: 32, height: 26).contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(g.name): rename or delete")
                        .accessibilityIdentifier("group-more-\(g.name)")
                    }
                }
            case .queued:
                Text("QUEUED").superFont(10.5, weight: .semibold).tracking(0.6).foregroundStyle(Theme.textSecondary)
                Text("\(n)").superFont(10.5).foregroundStyle(Theme.textTertiary)
                Text("start by themselves when the Mac has room").superFont(11).foregroundStyle(Theme.textTertiary).lineLimit(1)
            case .rest:
                Text("OTHER AGENTS").superFont(10.5, weight: .semibold).tracking(0.6).foregroundStyle(Theme.textTertiary)
                Text("\(n)").superFont(10.5).foregroundStyle(Theme.textTertiary)
            case .stopped:
                EmptyView()
            case .closed:
                EmptyView()
            }
            if case .group = sec {} else { Spacer(minLength: 0) }
        }
        .padding(.leading, Spine.cardX + 4).padding(.trailing, 10).padding(.top, 10).padding(.bottom, 2)
        .frame(minHeight: 30)
        .background(alignment: .topLeading) { SpineLine().stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5) }
        .listRowBackground(Theme.content).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-section")
        .accessibilityAddTraits(.isHeader)
    }

    /// The name prompt opens once the menu that asked for it has closed (an alert raised while a context
    /// menu is still dismissing never shows).
    private func ask(_ n: GroupNaming, _ name: String) {
        groupName = name
        Task { try? await Task.sleep(for: .milliseconds(450)); naming = n }
    }

    private func saveName() {
        let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let n = naming, !name.isEmpty else { naming = nil; return }
        switch n {
        case .new(let chatId): group(["kind": .string("create"), "name": .string(name), "members": .array([.string(chatId)])])
        case .rename(let id): group(["kind": .string("rename"), "id": .string(id), "name": .string(name)])
        }
        naming = nil
    }

    private func group(_ action: [String: JSONValue]) {
        Haptics.tap()
        Task {
            try? await connection.conductorGroup(workspaceId: workspace.id, action: action)
            await load()
        }
    }

    // MARK: Actions

    /// Inside the agent: its own conversation. A closed one is not in the chat list, so it gets the quick look.
    private func goInside(_ s: WireConductorSession) {
        // Opened for what it wants: its conversation shows the request at once, highlighted.
        if s.hasRequest { app.focusRequestId = s.approval?.requestId; app.focusRequestChatId = s.chatId }
        if let chat = connection.chats.first(where: { $0.id == s.chatId }) { openChat(chat) } else { inspecting = s }
    }

    private func toggle(_ id: String) {
        if shownCommands.contains(id) { shownCommands.remove(id) } else { shownCommands.insert(id) }
    }

    private func answer(_ s: WireConductorSession, _ approve: Bool, turn: Bool = false) {
        guard let a = s.approval else { return }
        Haptics.tap()
        Task { approvalProblem = await AgentApproval.answer(a, approve: approve, turn: turn, on: connection); await load() }
    }

    /// An option tapped on the card: sent to the agent as your reply, as the Mac's card does.
    private func answerAsk(_ s: WireConductorSession, _ c: AskChoices, _ picked: [String]) {
        connection.answerAsk(chatId: s.chatId, choices: c, picked: picked, askedAt: s.askAt, route: .card) { ok in
            if ok { Haptics.success() }
            Task { await load() }
        }
    }

    /// A stopped agent's "Ask for a report": the Mac's own short note (a reviewer is asked for its verdict).
    private func askForReport(_ s: WireConductorSession) {
        let review = s.title.lowercased().hasPrefix("review")
        let text = review
            ? "[Conductor] Your review ended without a verdict. End with exactly: VERDICT: pass | pass with notes | fail, then SUMMARY: and FINDINGS: as briefed. Do not start new work."
            : "[Conductor] Your last turn ended without a status. Reply with one short report ending with exactly one line: DONE, READY TO CHECK: <what to look at>, WAITING ON <what>, or NEEDS YOU: <what> (with an ask block). Do not start new work."
        askForReport(chatId: s.chatId, title: s.titleWithoutKey, text: text)
    }

    private func askForReport(chatId: String, title: String, text: String, id: String? = nil) {
        Haptics.tap()
        Task {
            // Not sent: the alert says why (connection.failedReport).
            if await connection.askForReport(chatId: chatId, title: title, text: text, id: id) { Haptics.success() }
            await load()
        }
    }

    /// Close, or Delete agent…: the Mac says yes at once, or what it wants to know first.
    private func ask(_ s: WireConductorSession, _ kind: String) {
        Haptics.tap()
        Task {
            macAsk = await connection.openMacAsk(kind, workspaceId: workspace.id, chatId: s.chatId)
            await load()
        }
    }

    private func act(_ s: WireConductorSession, _ action: String) {
        if action == "close" { return ask(s, "close") }
        Haptics.tap()
        Task {
            try? await connection.conductorSession(workspaceId: workspace.id, chatId: s.chatId, action: action)
            await load()
        }
    }

    private func setAutoAllow(_ on: Bool, keep: Bool? = nil) {
        let was = state?.autoAllow?.keep ?? false
        // More of it is signed first (AutoAllowAsk); an older Mac takes the switch as it always did.
        if full {
            Haptics.tap()
            Task {
                do { autoAllowAsk = try await connection.changeAutoAllow(workspaceId: workspace.id, on: on, keep: on && (keep ?? was)).ask }
                catch { autoAllowProblem = error.localizedDescription }
                await load()
            }
            return
        }
        state?.autoAllow = WireAutoAllow(on: on, keep: on ? (keep ?? was) : false)
        Haptics.tap()
        Task {
            try? await connection.conductorSetAutoAllow(workspaceId: workspace.id, on: on, keep: keep)
            await load()
        }
    }

    private func setRouting(_ mode: String) {
        state?.routing = mode
        Haptics.tap()
        Task { try? await connection.conductorSetRouting(workspaceId: workspace.id, routing: mode) }
    }

    private func load() async {
        do {
            let next = try await connection.conductorState(workspaceId: workspace.id)
            feed?.note(next, for: workspace.id)
            await apply(next)
        } catch {
            if state == nil { self.error = "Could not load the agents." }
        }
    }

    private func apply(_ next: WireConductorState) async {
        do {
            // A new agent fades in; one whose status changed pops its dot (AgentRow.dot).
            let ids = Set(next.sessions.map(\.chatId))
            if let known {
                let added = ids.subtracting(known)
                if !added.isEmpty {
                    fresh.formUnion(added)
                    Task { try? await Task.sleep(for: .seconds(1.2)); fresh.subtract(added) }
                }
            }
            known = ids
            stepLinger(next.sessions, first: state == nil)
            let asking = sessions.contains(where: \.hasRequest) || next.sessions.contains(where: \.hasRequest)
            if next != state { answerRest.changed() }
            // Only for a card that came, left or changed section. Texts and percents change on nearly every poll, and an
            // animated update of the whole list draws every card again and again for a quarter of a second.
            func places(_ l: [WireConductorSession]) -> [String] { l.map { "\($0.chatId) \($0.status) \($0.group)" }.sorted() }
            let moves = places(next.sessions) != places(state?.sessions ?? [])
            let waits = scrolling.now && !moves && !asking && state != nil
            scrolling.held = waits ? next : nil
            if next != state, !waits { withAnimation(scrolling.now || asking || !moves ? nil : AppMotion.animation(.navigation)) { state = next } }
            error = nil
            // An agent that starts to need you taps the phone, as a chat that needs you does.
            let now = next.sessions.filter { $0.status == "needs-you" }.count
            if lastNeeding >= 0, now > lastNeeding { Haptics.tap() }
            lastNeeding = now
            if let cue, !cueHandled, let s = next.sessions.first(where: { $0.chatId == cue }) {
                cueHandled = true
                if s.status == "closed" { filter = .closed }
                try? await Task.sleep(for: .milliseconds(250))
                pulse = AgentCue(chatId: cue)
                // Over with: the card must not light up again on the way back out of the agent.
                Task { try? await Task.sleep(for: .seconds(2.6)); pulse = nil }
                // The pulse first, then the agent itself.
                try? await Task.sleep(for: .milliseconds(AppMotion.policy == .quiet ? 500 : 1300))
                // Left in the meantime (Back, another agent tapped): the cancelled sleep returned at once, and going
                // inside anyway pushed the agent over wherever you had gone, with no agents list under it.
                guard !Task.isCancelled else { return }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-cueHold") { return }
                #endif
                goInside(s)
            }
        }
    }
}

// MARK: - Filter row

/// All, Needs you, Working, Waiting … each with its count (the Mac's AgentFilters). One row that scrolls where
/// they do not all fit; the chosen one goes to the middle, so its neighbours can be reached.
struct AgentFilterRow: View {
    @Binding var filter: AgentFilter
    let counts: [AgentFilter: Int]
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AgentFilter.allCases, id: \.self) { f in chip(f).id(f) }
                }
                .padding(.leading, Spine.cardX).padding(.trailing, 14)
            }
            .onChange(of: filter, initial: true) { _, f in withAnimation(AppMotion.animation(.change)) { proxy.scrollTo(f, anchor: .center) } }
        }
        .padding(.bottom, 8)
        .background(alignment: .topLeading) { SpineLine().stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5) }
    }

    private func chip(_ f: AgentFilter) -> some View {
        let n = counts[f] ?? 0, on = filter == f
        return Button { withAnimation(AppMotion.animation(.change)) { filter = f }; Haptics.tap() } label: {
            HStack(spacing: 5) {
                Text(f.label).superFont(13, weight: on ? .semibold : .regular)
                if n > 0 { Text("\(n)").superFont(12).monospacedDigit().foregroundStyle(f == .needs ? CD.needsYou : Theme.textTertiary) }
            }
            .foregroundStyle(on ? Theme.textPrimary : Theme.textSecondary)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(on ? Theme.hover : Theme.content, in: Capsule())
            .overlay(Capsule().stroke(on ? Theme.borderStrong : Theme.border, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(n > 0 ? "\(f.label), \(n)" : f.label)
        .accessibilityIdentifier("conductor-filter-\(f.rawValue)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - A card

/// The first lines of an agent wherever it is listed (the agents list's cards, Today): topic tile, id, title and its
/// status pill, beside the title or under it by the room there is.
struct AgentCardTop: View {
    let session: WireConductorSession
    /// The search on screen: the letters it found are tinted in the title (AgentFuzzy.highlighted).
    var query = ""
    /// It changed section and waits a moment in the old one: where it goes (SectionLinger).
    var lingerTo: AgentGroup? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    /// "→ Working": where the card is about to go, quiet, in the status pill's place while it lingers.
    private func lingerTag(_ to: AgentGroup) -> some View {
        Text("→ \(to.label)").superFont(11, weight: .semibold).foregroundStyle(CD.working)
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(CD.working.opacity(0.12), in: Capsule())
            .frame(minHeight: 24)
            .transition(.opacity)
            .accessibilityIdentifier("agent-linger-tag")
    }

    /// The progress the pill carries (desktop's `ProgressPill`): only while the agent works or needs you.
    private func meter(_ group: AgentGroup) -> WireProgress? {
        guard group == .working || group == .needsYou, !session.isQueued else { return nil }
        return session.progress
    }

    var body: some View {
        let group = session.group
        // A pill with a reason ("Ready to check · Not checked yet: …") is as wide as a sentence: beside
        // the title it squeezed the title to a letter a line, or (fixed size) made the card wider than
        // the screen. A long one gets the row under the title and shortens with an ellipsis there.
        let long = !session.isQueued && StatusPill.isLong(group, session.stateWhy)
        return VStack(alignment: .leading, spacing: 6) {
            // Pill beside the title, or under it when the card is too narrow for both (TitlePillRow): decided in
            // the layout pass itself, so the list always measures the row's real height.
            // With very large text always under it: beside, the title was left a few letters a line, broken mid-word.
            TitlePillRow(minTitle: typeSize.isAccessibilitySize ? 10_000 : 180) {
                HStack(alignment: .top, spacing: 8) {
                    AgentTile(topic: session.topic, size: 24)
                    AgentRefPill(session: session).frame(minHeight: 24)
                    Text(AgentFuzzy.highlighted(session.titleWithoutKey.isEmpty ? "Untitled" : session.titleWithoutKey,
                                                query: query, tint: Theme.accent.opacity(0.18)))
                        .superFont(15, weight: .semibold)
                        .foregroundStyle(session.status == "closed" ? Theme.textSecondary : Theme.textPrimary)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 24, alignment: .leading)
                }
                // While it lingers the pill's slot says where it goes, so the title ends before it (never under it).
                if let to = lingerTo { lingerTag(to) }
                else if !long {
                    if let p = meter(group) {
                        // The word and the number where the slot has room for both, the number alone where not.
                        ViewThatFits(in: .horizontal) {
                            StatusPill(group: group, why: session.stateWhy, progress: p)
                            StatusPill(group: group, why: session.stateWhy, progress: p, compact: true)
                        }
                    } else {
                        StatusPill(group: group, why: session.stateWhy, queued: session.isQueued)
                    }
                }
            }
            if long && lingerTo == nil { StatusPill(group: group, why: session.stateWhy, fill: true, progress: meter(group)) }
        }
    }
}

/// One agent as its own card: a status dot on the card's edge where the wire lands, the topic tile, title and a
/// status pill, its words, the live step, chips (review, branch), the quiet meta line (key, #number,
/// messages, age) and thumbnails of what it sent. A needs-you agent's card breathes amber and carries the readable
/// approval: a human line, the command behind "Show command", Allow / Deny.
struct AgentRow: View {
    let connection: Connection
    let workspaceId: String
    let session: WireConductorSession
    /// The search on screen: the letters it found are tinted in the title (AgentFuzzy.highlighted).
    var query = ""
    var isLast = false
    var showCommand = false
    var toggleCommand: () -> Void = {}
    /// Yes or no, and whether the yes is for the rest of the turn.
    var answer: (Bool, Bool) -> Void = { _, _ in }
    /// An option of its open question, sent as your reply.
    var answerAsk: (AskChoices, [String]) -> Void = { _, _ in }
    /// It asked in plain words: open it to write an answer of your own.
    var replyToAsk: () -> Void = {}
    var openRequest: () -> Void = {}
    /// What it asks is answered on the sheet: the card says what it is and leads there.
    var points = false
    /// Light this card up: the receipt that was tapped named it.
    var cue: AgentCue? = nil
    /// Just started: it fades in.
    var fresh = false
    /// It changed section and waits a moment in the old one: where it goes (SectionLinger).
    var lingerTo: AgentGroup? = nil
    /// It just landed in its new section: a soft highlight.
    var arrived = false
    /// A closed card: when the Mac's cleanup deletes it, or why it keeps it.
    var cleanupWord: String? = nil
    /// A chip of its mini "running" row: open the agent.
    var openRunning: () -> Void = {}

    @State private var appeared = false
    /// The receipt's highlight is on.
    @State private var lit = false

    private static let shape = RoundedRectangle(cornerRadius: Spine.radius, style: .continuous)

    var body: some View {
        let group = session.group
        let needs = session.status == "needs-you"
        let working = session.status == "working"
        let closed = session.status == "closed"
        let asking = needs && session.approval == nil && !points
            && session.ask?.choices.map { !AskDismissals.shared.isDismissed(session.chatId, $0) } == true
        VStack(alignment: .leading, spacing: 6) {
            AgentCardTop(session: session, query: query, lingerTo: lingerTo)
            line(working: working)
            if !session.liveRunning.isEmpty {
                RunningMiniRow(items: session.liveRunning, open: openRunning)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let until = session.outOfUsageUntil {
                // The account is the Conductor's to pick and switch, so the card never names it; it
                // speaks only when every account is out, and then in plain words.
                Text("Out of usage until \(usageResetLabel(until))")
                    .superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(1)
                    .accessibilityIdentifier("agent-out-of-usage")
            }
            chips
            if session.status != "closed", let p = session.progress, p.todoWords != nil {
                AgentTodosChip(progress: p)
            }
            cardNotes
            meta
            if needs, points, session.hasRequest { AskPointer(session: session, open: openRequest) }
            else if needs, let a = session.approval { approval(a) }
            else if needs, let c = session.ask?.choices {
                AgentAskBox(connection: connection, chatId: session.chatId, choices: c, answer: { answerAsk(c, $0) }, reply: replyToAsk,
                            pictures: session.localAskImages.isEmpty ? nil
                                : AskPictures(connection: connection, workspaceId: workspaceId,
                                              chatId: session.chatId, images: session.localAskImages),
                            plain: session.ask?.plainWords)
            }
            // While its question is open the agent's other pictures stay hidden: older pictures above
            // a question read as part of it (2026-12-01, #233). The question shows only its own.
            if !session.localImages.isEmpty && !asking {
                AgentThumbs(connection: connection, workspaceId: workspaceId, chatId: session.chatId, paths: session.localImages)
                    .padding(.top, 2)
            }
        }
        .boundedWidth()
        .padding(.leading, 16).padding(.trailing, 14).padding(.top, 12).padding(.bottom, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        .background(Theme.panel, in: Self.shape)
        .background { breath(needs: needs) }
        .overlay(Self.shape.stroke(needs ? CD.needsYou.opacity(0.55) : Theme.border, lineWidth: 1))
        .overlay(alignment: .topLeading) { dot(group).offset(x: -4.5, y: Spine.dotY - 4.5) }
        .compositingGroup()
        .shadow(color: .black.opacity(closed ? 0 : 0.06), radius: 1, y: 1)
        .shadow(color: .black.opacity(closed ? 0 : 0.10), radius: 7, y: 4)
        .opacity(closed ? 0.8 : lingerTo != nil ? 0.62 : 1)
        .animation(AppMotion.animation(.change), value: lingerTo)
        // It landed in its new section, or the tapped receipt named it.
        .overlay { edge(CD.working.opacity(0.55), fill: 0, on: arrived) }
        .overlay { edge(CD.cue, fill: 0.14, on: lit) }
        .padding(.leading, Spine.cardX).padding(.trailing, 14).padding(.bottom, 10)
        .background(alignment: .topLeading) { wire }
        .opacity(fresh && !appeared ? 0 : 1)
        .offset(y: fresh && !appeared ? -6 : 0)
        .onAppear { if fresh { withAnimation(AppMotion.animation(.navigation)) { appeared = true } } else { appeared = true } }
        .task(id: cue) {
            guard cue != nil else { return }
            // Not before the list has scrolled there: a light that comes on while everything moves is not seen.
            try? await Task.sleep(for: .seconds(AppMotion.policy == .full ? AppMotion.Pace.navigation.rawValue : 0))
            lit = !Task.isCancelled
            try? await Task.sleep(for: .seconds(2))
            lit = false
        }
        .animation(AppMotion.animation(.change), value: session.liveRunning.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-row")
    }

    /// A ring of light on the card's own edge. It fades in and out; with the quiet policy it is there or it is not.
    private func edge(_ color: Color, fill: Double, on: Bool) -> some View {
        Self.shape.fill(color.opacity(fill))
            .overlay(Self.shape.stroke(color, lineWidth: 1.5))
            .opacity(on ? 1 : 0)
            .animation(AppMotion.animation(.acknowledge), value: on)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // The spine and the elbow behind the card.
    private var wire: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                SpineLine(to: isLast ? Spine.dotY : nil).stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5)
                ElbowShape().stroke(Theme.textTertiary.opacity(0.55), lineWidth: 1.5)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .opacity(fresh && !appeared ? 0.3 : 1)
        }
    }

    // Needs you keeps a stable amber emphasis until answered.
    @ViewBuilder
    private func breath(needs: Bool) -> some View {
        if needs {
            Self.shape.fill(CD.needsYou.opacity(0.10))
                .overlay(Self.shape.stroke(CD.needsYou.opacity(0.38), lineWidth: 1))
        }
    }

    private func dot(_ group: AgentGroup) -> some View {
        // A dot that lingers in its old colour keeps it; else a review that found problems is red, not green.
        let tint = group == session.group ? CD.color(session) : CD.color(group)
        return ZStack {
            if session.status == "closed" {
                Circle().fill(Theme.content)
                Circle().stroke(Theme.textTertiary, lineWidth: 1.5)
            } else {
                Circle().fill(tint)
            }
        }
        .frame(width: 9, height: 9)
        .padding(3).background(Theme.content, in: Circle()).padding(-3)
        // A new status: the dot turns to its colour and gives one small beat.
        .animation(AppMotion.animation(.navigation), value: session.status)
        .phaseAnimator(AppMotion.policy == .full ? [1, 1.6, 1] : [1], trigger: session.status) { $0.scaleEffect($1) }
            animation: { _ in AppMotion.animation(.change) }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func line(working: Bool) -> some View {
        let text = session.contextLine
        if !text.isEmpty && !(session.status == "needs-you" && session.approval != nil) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if working { LiveDot() }
                Text(text).superFont(12.5).lineLimit(2).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var chips: some View {
        let showBranch = session.branch != nil && session.status != "closed"
        if session.review != nil || showBranch {
            // The full chips when they fit; otherwise the branch alone, and the counts drop out.
            ViewThatFits(in: .horizontal) {
                chipRow(counts: true)
                chipRow(counts: false)
                chipRow(counts: false, branch: false)
            }
        }
    }

    private func chipRow(counts: Bool, branch: Bool = true) -> some View {
        let files = session.files?.count ?? 0
        let unmerged = session.unmerged ?? 0
        return HStack(spacing: 6) {
            if let r = session.review { ReviewChip(review: r) }
            if branch, let b = session.branch, session.status != "closed" {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10, weight: .medium))
                    Text(b).lineLimit(1).truncationMode(.middle)
                    if counts, files > 0 { Text("\(files) \(files == 1 ? "file" : "files")").foregroundStyle(Theme.textTertiary).lineLimit(1).fixedSize() }
                    if counts, unmerged > 0 { Text("\(unmerged) unmerged").foregroundStyle(Theme.textTertiary).lineLimit(1).fixedSize() }
                }
                .superFont(11).foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 7).padding(.vertical, 1).background(Theme.hover, in: Capsule())
            }
        }
    }

    /// The Mac's card notes: a hand-set state's note, "Check this agent", held / build slot, and the
    /// keep-going chips (keeps going · N, nudges off, nudged N×).
    @ViewBuilder private var cardNotes: some View {
        let s = session
        let open = s.status != "closed"
        let lines: [(String, String, Color)] = [
            s.hand?.note.flatMap { n in n.isEmpty ? nil : (s.hand?.state == "later" ? "Later: \(n)" : s.hand?.state == "idle" ? "Not finished: \(n)" : n) }.map { ("hand.raised", $0, Theme.textSecondary) },
            open ? s.sentBackLine.map { (s.reviewCheck == nil ? "arrow.uturn.backward" : "text.magnifyingglass", $0, Theme.textSecondary) } : nil,
            open ? s.check.map { ("exclamationmark.circle", $0, ConductorSidebarRow.amberEdge) } : nil,
            open && s.queued == true ? ("pause.circle", "Held: \(s.queuedWhy ?? s.queuedShort ?? "the Mac is busy")", Theme.textSecondary) : nil,
            open && s.slot?.state == "waiting" ? ("hourglass", "Waiting for a \(s.slot?.kind ?? "build") slot", Theme.textSecondary) : nil
        ].compactMap { $0 }
        let chips: [String] = open ? [
            s.keepUntilDone == true ? "keeps going\(s.keepRunCount.map { $0 > 0 ? " · \($0)" : "" } ?? "")" : nil,
            s.keepOff == true ? "nudges off" : nil,
            (s.keptGoing ?? 0) > 0 && s.keepUntilDone != true ? "nudged \(s.keptGoing ?? 0)×" : nil,
            s.newInstruction == true ? "new instruction" : nil
        ].compactMap { $0 } : []
        if !lines.isEmpty || !chips.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.1) { l in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: l.0).font(.system(size: 11, weight: .medium))
                        Text(l.1).lineLimit(3)
                    }
                    .superFont(12).foregroundStyle(l.2)
                }
                if !chips.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(chips, id: \.self) { c in
                            Text(c).superFont(11).foregroundStyle(Theme.textSecondary).lineLimit(1)
                                .padding(.horizontal, 7).padding(.vertical, 1).background(Theme.hover, in: Capsule())
                        }
                    }
                }
                if let note = s.keepRunNote, open, !note.isEmpty {
                    Text(note).superFont(12).foregroundStyle(ConductorSidebarRow.amberEdge).lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("agent-card-notes")
        }
    }

    /// 14 msgs · 5m, after the chips (the id is the pill after the tile).
    private var meta: some View {
        HStack(spacing: 6) {
            Text([session.messages.flatMap { $0 > 0 ? "\($0.formatted()) msgs" : nil }, Self.age(session.updatedAt)].compactMap { $0 }.joined(separator: " · "))
                .superFont(11.5).foregroundStyle(Theme.textTertiary).lineLimit(1)
            if let w = cleanupWord {
                Spacer(minLength: 8)
                Text(w).superFont(11.5).foregroundStyle(Theme.textTertiary).lineLimit(1).fixedSize()
                    .accessibilityIdentifier("agent-cleanup-word")
            }
        }
    }

    // Needs you: a short human line, the command behind a toggle, Allow and Deny (the Mac's words
    // and order: Deny outlined, then Allow, filled, on the right).
    @ViewBuilder private func turnButton(_ a: WireConductorSession.Approval) -> some View {
        if AgentApproval.offersTurn(a) {
            Button { answer(true, true) } label: {
                Text("Allow for this turn").superFont(12).underline()
                    .foregroundStyle(Theme.textSecondary).lineLimit(1).fixedSize().frame(minHeight: 34)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agent-turn")
        }
    }

    @ViewBuilder private func commandToggle(_ human: HumanApproval) -> some View {
        if human.command != nil {
            Button(action: toggleCommand) {
                Text(showCommand ? "Hide command" : "Show command").superFont(12).underline()
                    .foregroundStyle(Theme.textSecondary).lineLimit(1).fixedSize().frame(minHeight: 34)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private func approvalButtons(_ a: WireConductorSession.Approval) -> some View {
        if AgentApproval.opensChat(a) {
            Button(action: openRequest) {
                Text("Open to answer").superFont(13, weight: .semibold).foregroundStyle(CD.accentText).lineLimit(1).fixedSize()
                    .padding(.horizontal, 16).frame(minHeight: 34).background(CD.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agent-open-to-answer")
        } else {
            yesNo
        }
    }

    private var yesNo: some View {
        AnswerRow {
            Button { answer(false, false) } label: {
                Text("Deny").superFont(13, weight: .semibold).foregroundStyle(Theme.textSecondary).lineLimit(1).fixedSize()
                    .padding(.horizontal, 16).frame(minHeight: 34).overlay(Capsule().stroke(Theme.borderStrong))
            }
            .accessibilityIdentifier("agent-deny")
        } yes: {
            Button { answer(true, false) } label: {
                Text("Allow").superFont(13, weight: .semibold).foregroundStyle(CD.accentText).lineLimit(1).fixedSize()
                    .padding(.horizontal, 16).frame(minHeight: 34).background(CD.accent, in: Capsule())
            }
            .accessibilityIdentifier("agent-approve")
        }
        .buttonStyle(.plain)
    }

    private func approval(_ a: WireConductorSession.Approval) -> some View {
        let human = HumanApproval.of(a.preview)
        return VStack(alignment: .leading, spacing: 8) {
            Text(a.words).superFont(13, weight: .medium).foregroundStyle(Theme.textPrimary)
            if let risk = a.risk, !risk.isEmpty { CarefulTag(risk: risk) }
            if let command = human.command, showCommand {
                ScrollView { Text(command).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 140)
                    .padding(8).background(Theme.panel, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Theme.border))
            }
            // Allow and Deny on the line where they fit; on a narrow card (iPad Slide Over) they go last on a line of
            // their own, on the right, and "Show command" above them, instead of breaking their words ("Allo / w", "Den / y").
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    commandToggle(human)
                    turnButton(a)
                    Spacer(minLength: 4)
                    approvalButtons(a)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) { commandToggle(human); turnButton(a) }
                    approvalButtons(a).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CD.needsYou.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CD.needsYou.opacity(0.35)))
        .padding(.top, 2)
    }

    /// "now", "5m", "2h", "3d".
    static func age(_ ms: Double) -> String {
        let s = max(0, Date().timeIntervalSince1970 - ms / 1000)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86_400 { return "\(Int(s / 3600))h" }
        return "\(Int(s / 86_400))d"
    }
}

/// The opened chat's "Running in background" strip, mini, on an agent's card (the Mac's RunningMini): its
/// sub-agents and background tasks by name, up to three chips (two and "+N" when more run), a spinner for a
/// sub-agent, a dot and its age for a task, in a quiet green. Tapping one opens the agent.
struct RunningMiniRow: View {
    let items: [WireConductorSession.Running]
    var open: () -> Void = {}
    static let green = Color(red: 0x45 / 255, green: 0xb4 / 255, blue: 0x6a / 255)

    /// Three fit as three; more show two and "+N" (never two and "+1").
    static func fit(_ n: Int, max: Int = 3) -> (shown: Int, more: Int) {
        n <= max ? (n, 0) : (max - 1, n - (max - 1))
    }

    var body: some View {
        let f = Self.fit(items.count)
        // As many as fit: the whole set, else one chip and "+N".
        ViewThatFits(in: .horizontal) {
            row(shown: f.shown, more: f.more)
            row(shown: 1, more: items.count - 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-running")
    }

    private func row(shown: Int, more: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(items.prefix(shown)) { chip($0) }
            if more > 0 {
                Button(action: open) {
                    Text("+\(more)").superFont(11).monospacedDigit().foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal, 6).frame(height: 22).background(face)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(more) more running")
            }
        }
    }

    private func chip(_ it: WireConductorSession.Running) -> some View {
        Button(action: open) {
            HStack(spacing: 5) {
                if it.isAgent { RunSpinner() } else { Circle().fill(Self.green.opacity(0.85)).frame(width: 6, height: 6) }
                Text(it.label).lineLimit(1).truncationMode(.tail)
                if !it.isAgent, let age = Self.age(it.startedAt) {
                    Text(age).monospacedDigit().foregroundStyle(Theme.textTertiary).fixedSize()
                }
            }
            .superFont(11).foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 7).frame(height: 22).frame(maxWidth: 200, alignment: .leading)
            .background(face)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(it.isAgent ? "Sub-agent" : "Background task"): \(it.label)")
        .accessibilityIdentifier("agent-running-chip")
    }

    private var face: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Self.green.opacity(0.07))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Self.green.opacity(0.25), lineWidth: 1))
    }

    /// "40s", "4m", "2h", as the Mac's strip says it; nil when unknown.
    static func age(_ startedAt: Double, now: Date = Date()) -> String? {
        guard startedAt > 0 else { return nil }
        let s = max(1, Int((now.timeIntervalSince1970 * 1000 - startedAt) / 1000))
        if s < 60 { return "\(s)s" }
        let m = Int((Double(s) / 60).rounded())
        if m < 60 { return "\(m)m" }
        return "\(Int((Double(m) / 60).rounded()))h"
    }
}

/// A small green ring that turns: a sub-agent at work.
private struct RunSpinner: View {
    var body: some View { WorkingSign(look: .ring, color: RunningMiniRow.green, size: 9) }
}

/// The pill top right of a card: blue Working, green Done, grey Idle, amber Needs you (`.cd-pill`).
struct StatusPill: View {
    let group: AgentGroup
    /// The Mac's reason; shown for Ready to check ("try it in TestFlight 233") and Done ("in beta.87").
    var why: String? = nil
    /// On a row of its own: as wide as it needs up to the row, then an ellipsis (never wider than the card).
    var fill = false
    /// The agent's progress, shown inside the pill like desktop's `ProgressPill` (`.cr-meter`): the state's word on the
    /// left, the number on the right, and the pill's own tint filling from the left up to it. One width on every card.
    var progress: WireProgress? = nil
    /// A narrow card (desktop's `.cr-meter` under 400 px): the progress pill keeps its number only, one width still.
    var compact = false
    /// Held until the Mac has room: "Queued", whatever state it was in (as the Mac).
    var queued = false
    /// The pill grows with its words (Larger Text); fixed, they were cut ("56…") or stood out over its edges.
    @ScaledMetric(relativeTo: .caption) private var unit: CGFloat = 1
    /// Too long to sit beside a title on a phone: its row goes under the title. A finished review's always does,
    /// so every review's title keeps the whole first line and says which one found problems.
    static func isLong(_ group: AgentGroup, _ why: String?) -> Bool {
        (group == .done && ReviewOutcome(why: why) != nil) || words(group, why).count > 18
    }
    /// "Ready to check · try it in TestFlight 233", "Done · in beta.87", else the group's word.
    static func words(_ group: AgentGroup, _ why: String?) -> String {
        if group == .stopped {
            let w = why?.trimmingCharacters(in: .whitespaces) ?? ""
            let word = w.isEmpty || ["not finished", "no report", "no report yet"].contains(w.lowercased()) ? "no report" : w
            return "Stopped · \(word.count > 34 ? String(word.prefix(33)) + "…" : word)"
        }
        if group == .done, let r = ReviewOutcome(why: why) { return r.label }
        guard group == .ready || group == .done, let w = why?.trimmingCharacters(in: .whitespaces), !w.isEmpty,
              !w.hasPrefix("status line") else { return group.label }
        let short = w.count > 34 ? String(w.prefix(33)) + "…" : w
        return "\(group.label) · \(short)"
    }
    var body: some View {
        let found = group == .done ? ReviewOutcome(why: why) : nil
        let problems = found == .problems
        let tint = queued ? CD.idle : problems ? CD.problems : found?.isQuiet == true ? CD.idle : CD.color(group)
        let quiet = queued || found?.isQuiet == true || group == .idle || group == .later || group == .stopped || group == .closed
        let fg = quiet ? Theme.textSecondary : problems ? CD.problemsText : tint
        let label = queued ? "Queued" : Self.words(group, why)
        Group {
            if let progress {
                let pct = CGFloat(min(100, max(0, progress.pct))) / 100
                let approx = progress.approx == true
                HStack(spacing: 8) {
                    if !compact {
                        Text(label).superFont(11.5, weight: .medium).lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    Text("\(Int(pct * 100))%").superFont(11.5, weight: approx ? .medium : .semibold).monospacedDigit().lineLimit(1)
                }
                .foregroundStyle(fg)
                .padding(.horizontal, 8).frame(width: (compact ? 52 : 124) * unit, height: 22 * unit)
                .background(alignment: .leading) {
                    GeometryReader { g in
                        Rectangle().fill(tint.opacity(approx ? 0.16 : 0.26)).frame(width: g.size.width * pct)
                            .animation(AppMotion.animation(.change), value: pct)
                    }
                }
                .background(tint.opacity(0.14))
                .clipShape(Capsule())
                .frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
            } else {
                HStack(spacing: 5) {
                    Circle().fill(tint).frame(width: 6, height: 6)
                    Text(label).superFont(11.5, weight: .medium).lineLimit(1)
                }
                .foregroundStyle(fg)
                .padding(.horizontal, 8).frame(height: 22 * unit)
                .background(quiet ? Color.gray.opacity(0.14) : tint.opacity(0.14), in: Capsule())
                .fixedSize(horizontal: !fill, vertical: true)
                .frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.map { "\(label), \($0.words)" } ?? label)
        .accessibilityIdentifier("agent-status-pill")
    }
}

// MARK: - Motion

/// The blue dot before a working agent's line, breathing (`.cr-live`).
struct LiveDot: View {
    var body: some View { WorkingSign(look: .dot, color: CD.working, size: 6) }
}

/// Up to three pictures an agent sent, as small thumbnails, and "+N" for the rest.
struct AgentThumbs: View {
    let connection: Connection
    let workspaceId: String
    let chatId: String
    let paths: [String]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(paths.prefix(3)), id: \.self) { path in
                AgentThumb(connection: connection, workspaceId: workspaceId, chatId: chatId, path: path) {
                    ImageViewer.present(loading: { [connection, workspaceId, chatId] in
                        await connection.conductorImage(workspaceId: workspaceId, chatId: chatId, path: path).flatMap(UIImage.init(data:))
                    })
                }
            }
            if paths.count > 3 {
                Text("+\(paths.count - 3)").superFont(11).foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 7).padding(.vertical, 1).background(Theme.hover, in: Capsule())
            }
            Spacer(minLength: 0)
        }
    }
}

private struct AgentThumb: View {
    let connection: Connection
    let workspaceId: String
    let chatId: String
    let path: String
    let tap: () -> Void
    @State private var image: UIImage?
    @State private var tried = false

    var body: some View {
        Button(action: tap) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.hover)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if tried {
                    Image(systemName: "photo").foregroundStyle(Theme.textTertiary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 52, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Picture from this agent")
        .task {
            if let d = await connection.conductorImage(workspaceId: workspaceId, chatId: chatId, path: path) { image = UIImage(data: d) }
            tried = true
        }
    }
}

/// The pictures an agent showed with its question (a mockup, before / after), inside the question
/// and large enough to judge while answering, like the Mac's card (AskImages.tsx). A wide column
/// (iPad) shows up to four side by side, 220-320 pt each, a "+N more" tile for the rest; a narrow
/// one (iPhone) the first full width and "+N more" under it. Each tile keeps its size while it
/// loads, and one that cannot be shown keeps its place: no answer moves under a finger. A tap opens the
/// viewer on it, swiping through all of them.
struct AskPictures: View {
    let connection: Connection
    let workspaceId: String
    let chatId: String
    let images: [WireConductorSession.AskImage]

    private var captions: Bool { images.contains { !($0.alt ?? "").isEmpty } }
    /// One tall picture, and every tile of the row is as high.
    private var tall: Bool { images.contains(where: \.tall) }

    var body: some View {
        let list = images
        if !list.isEmpty {
            ViewThatFits(in: .horizontal) {
                if list.count > 1 {
                    row(list, max: 4)
                    row(list, max: 3)
                    row(list, max: 2)
                }
                narrow(list)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("agent-ask-pictures")
        }
    }

    private func row(_ list: [WireConductorSession.AskImage], max: Int) -> some View {
        let shown = list.count <= max ? list.count : max - 1
        return HStack(alignment: .top, spacing: 8) {
            ForEach(Array(list.prefix(shown).enumerated()), id: \.element.src) { i, im in
                tile(im, index: i).frame(minWidth: 220, idealWidth: 220, maxWidth: 320)
            }
            if list.count > shown {
                Button { open(at: shown) } label: {
                    Text("+\(list.count - shown) more").superFont(13, weight: .semibold)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .modifier(AskTileShape(tall: tall))
                        .background(Theme.hover, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(minWidth: 220, idealWidth: 220, maxWidth: 320)
                .accessibilityIdentifier("agent-ask-pictures-more")
            }
        }
    }

    private func narrow(_ list: [WireConductorSession.AskImage]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            tile(list[0], index: 0)
            if list.count > 1 {
                Button { open(at: 1) } label: {
                    Text("+\(list.count - 1) more").superFont(12).underline()
                        .foregroundStyle(Theme.textSecondary).frame(minHeight: 30)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("agent-ask-pictures-more")
            }
        }
    }

    private func tile(_ im: WireConductorSession.AskImage, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            AskPictureTile(connection: connection, workspaceId: workspaceId, chatId: chatId, im: im, tall: tall,
                           tap: { open(at: index) })
            if captions {
                Text(im.alt ?? " ").superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
        }
    }

    /// The viewer on that picture, with every picture of the question to swipe through.
    private func open(at index: Int) {
        Self.open(images, at: index, connection: connection, workspaceId: workspaceId, chatId: chatId)
    }

    static func open(_ list: [WireConductorSession.AskImage], at index: Int, connection: Connection, workspaceId: String, chatId: String) {
        Task { @MainActor in
            var loaded: [UIImage] = []
            var at = 0
            for (i, im) in list.enumerated() {
                // Before it is asked for: with the tapped one missing, the one after it, never just the first.
                if i == index { at = loaded.count }
                guard let d = await connection.conductorImage(workspaceId: workspaceId, chatId: chatId, path: im.src),
                      let img = UIImage(data: d) else { continue }
                loaded.append(img)
            }
            ImageViewer.present(loaded, at: at)
        }
    }
}

/// The tile's size, set before the picture is there: nothing moves under a finger when it arrives.
private struct AskTileShape: ViewModifier {
    let tall: Bool
    func body(content: Content) -> some View {
        if tall { content.frame(height: 300) } else { content.aspectRatio(16 / 10, contentMode: .fit) }
    }
}

/// One option's own picture, over its button. A tap enlarges it and never answers; the viewer swipes on through the
/// other options'. One that cannot be shown keeps its place: left out, the button that answers would jump to where the
/// person was about to tap.
struct AskOptionPicture: View {
    let connection: Connection
    let workspaceId: String
    let chatId: String
    /// Every option's, in order.
    let images: [WireConductorSession.AskImage]
    let index: Int

    var body: some View {
        AskPictureTile(connection: connection, workspaceId: workspaceId, chatId: chatId, im: images[index],
                       tall: images.contains(where: \.tall),
                       tap: { AskPictures.open(images, at: index, connection: connection, workspaceId: workspaceId, chatId: chatId) })
    }
}

private struct AskPictureTile: View {
    let connection: Connection
    let workspaceId: String
    let chatId: String
    let im: WireConductorSession.AskImage
    /// The height of its row's tiles.
    let tall: Bool
    let tap: () -> Void
    @State private var image: UIImage?
    /// The Mac has not got it, or could not be asked. Said in the tile, which stays as large; a tap does nothing.
    @State private var missing = false
    /// What it is asked for by: again when the Mac is back.
    private struct Asked: Equatable { var src: String; var connected: Bool }

    var body: some View {
        Button { if !missing { tap() } } label: {
            ZStack {
                // Opaque, and the tile's size set before the picture arrives: nothing moves when it loads.
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(image == nil ? Theme.hover : Theme.panel)
                if let image, im.tall {
                    // As wide as the tile and from the top, so it can be read; the rest is a tap away.
                    Color.clear.overlay(alignment: .top) { Image(uiImage: image).resizable().scaledToFill() }.clipped()
                    Text("Tap to see all of it").superFont(12, weight: .medium).foregroundStyle(.white)
                        .frame(maxWidth: .infinity).padding(.top, 26).padding(.bottom, 8)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                } else if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if missing {
                    Text("Picture not available").superFont(12).foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center).padding(8)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .modifier(AskTileShape(tall: tall))
            .contentShape(Rectangle())
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(missing ? "Picture not available" + (im.alt.map { ": \($0)" } ?? "")
                            : im.alt.map { "Picture: \($0)" } ?? "Picture the agent showed")
        .accessibilityHint(missing ? "" : "Opens it full screen")
        .accessibilityRemoveTraits(missing ? .isButton : [])
        .accessibilityIdentifier(missing ? "agent-ask-picture-missing" : "agent-ask-picture")
        .task(id: Asked(src: im.src, connected: connection.state == .connected)) {
            guard image == nil else { return }
            let d = await connection.conductorImage(workspaceId: workspaceId, chatId: chatId, path: im.src)
            // The link came or went meanwhile: the next turn of this asks again.
            guard !Task.isCancelled || d != nil else { return }
            if let img = d.flatMap(UIImage.init(data:)) { (image, missing) = (img, false) } else { missing = true }
        }
    }
}

/// A picture an agent sent, full screen.
// MARK: - Inspector

/// What an agent has been doing, and a box to write to it: the Mac's inspector. Merging asks first,
/// then Face ID (or the passcode) — landing work in main is not one stray tap.
struct SessionInspectorSheet: View {
    let connection: Connection
    let session: WireConductorSession
    var workspaceId: String = ""
    /// What waits, this agent's first, where the Mac sends the whole list: then this page only leads there.
    var request: RequestToAnswer? = nil
    let open: (String) -> Void
    var changed: () -> Void = {}
    @State private var macAsk: WireMacAsk?
    @State private var messages: [Connection.ConductorMessage] = []
    @State private var answerRest = AnswerRest()
    @State private var text = ""
    @State private var selection: TextSelection?
    @FocusState private var typing: Bool
    @State private var mergeNote: String?
    @State private var approvalProblem: String?
    @State private var merging = false
    @State private var confirmMerge = false
    @State private var showCommand = false
    @State private var answering: RequestToAnswer?
    @State private var watchingChat = false
    /// Pictures picked for the next message (the Mac's card composer takes pasted pictures).
    @State private var pictures: [Attachment] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    /// What it did, or what was said: the first from a Mac that can tell.
    @State private var showsReport = true
    private var report: Bool { connection.agentsLevel >= 1 && showsReport }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                AgentTile(topic: session.topic, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.titleWithoutKey.isEmpty ? "Untitled" : session.titleWithoutKey).superFont(16, weight: .semibold).lineLimit(2)
                    Text([session.ref, SessionLook(session).word].compactMap { $0 }.joined(separator: " · "))
                        .superFont(12).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button { open(session.chatId) } label: { Text("Open").superFont(14, weight: .semibold) }
            }
            .padding(14)
            if let request, session.hasRequest {
                AskPointer(session: session) { answering = request }.padding(.horizontal, 14).padding(.bottom, 10)
            } else if let a = session.approval {
                let human = HumanApproval.of(a.preview)
                VStack(alignment: .leading, spacing: 8) {
                    Text(a.words).superFont(14, weight: .semibold).foregroundStyle(CD.needsYou)
                    if let risk = a.risk, !risk.isEmpty { CarefulTag(risk: risk) }
                    if let c = human.command {
                        Button { showCommand.toggle() } label: {
                            Text(showCommand ? "Hide command" : "Show command").superFont(12, weight: .medium).foregroundStyle(Theme.textSecondary)
                        }
                        if showCommand {
                            CommandBox(text: c)
                        }
                    }
                    // Deny, then Allow on the right: the Mac's order and words everywhere a permission shows.
                    if AgentApproval.opensChat(a) {
                        Button { answering = RequestToAnswer(chatId: session.chatId, approval: a) } label: {
                            Text("Open to answer").superFont(14, weight: .semibold).foregroundStyle(CD.accentText).frame(maxWidth: .infinity, minHeight: 38)
                                .background(CD.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    } else {
                    AnswerRow {
                        Button { answer(false) } label: {
                            Text("Deny").superFont(14, weight: .semibold).frame(maxWidth: .infinity, minHeight: 38)
                                .background(Theme.panel, in: Capsule())
                        }
                        .accessibilityIdentifier("agent-open-deny")
                    } yes: {
                        Button { answer(true) } label: {
                            Text("Allow").superFont(14, weight: .semibold).foregroundStyle(CD.accentText).frame(maxWidth: .infinity, minHeight: 38)
                                .background(CD.accent, in: Capsule())
                        }
                        .accessibilityIdentifier("agent-open-approve")
                    }
                    .buttonStyle(.plain)
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(CD.needsYou.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                // The same agent's next request takes the place of the last.
                .modifier(AnswerPlace(rest: answerRest, key: session.chatId, request: a.requestId))
                .padding(.horizontal, 14).padding(.bottom, 10)
            }
            if session.status != "closed", let p = session.progress, p.todoWords != nil {
                AgentTodosList(progress: p)
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
            if (session.unmerged ?? 0) > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.merge").foregroundStyle(Theme.textSecondary)
                    Text(mergeNote ?? "\(session.unmerged ?? 0) \(session.unmerged == 1 ? "commit" : "commits") not in main").superFont(13).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button { confirmMerge = true } label: { Text(merging ? "Merging…" : "Merge into main").superFont(13, weight: .semibold) }
                        .disabled(merging || session.status == "working")
                }
                .padding(.horizontal, 14).padding(.bottom, 10)
                .accessibilityIdentifier("conductor-merge")
            }
            HStack(spacing: 10) {
                if session.status == "closed" {
                    Button { act("reopen") } label: { Label("Reopen", systemImage: "arrow.uturn.backward").superFont(13, weight: .medium) }
                } else {
                    // "Close agent", not "Close": at the top of a sheet "Close" reads as closing the sheet.
                    Button(role: .destructive) { act("close") } label: { Label("Close agent", systemImage: "xmark.circle").superFont(13, weight: .medium) }
                }
                Spacer()
                if connection.macAsksSupported {
                    Button(role: .destructive) { act("delete") } label: { Label("Delete agent…", systemImage: "trash").superFont(13, weight: .medium) }
                        .accessibilityIdentifier("inspector-delete")
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 10)
            .modifier(OwnMacAsk(connection: connection, ask: $macAsk, after: changed))
            .answersRequest($answering, on: connection, done: changed)
            if connection.agentsLevel >= 1 {
                Picker("Show", selection: $showsReport) {
                    Text("Report").tag(true)
                    Text("Messages").tag(false)
                }
                .pickerStyle(.segmented).padding(.horizontal, 14).padding(.bottom, 10)
                .accessibilityIdentifier("inspector-show")
            }
            Divider()
            ScrollView {
                if report {
                    AgentDetailsView(connection: connection, chatId: session.chatId, stamp: session.activityAt)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(report ? [] : messages) { m in
                        Text(m.text)
                            .superFont(m.role == "tool" ? 12 : 14)
                            .foregroundStyle(m.failed == true ? CD.needsYou : m.role == "tool" ? Theme.textTertiary : Theme.textPrimary)
                            .padding(m.role == "tool" ? 0 : 10)
                            // The bubble hugs its words (yours on the right), not a full-width bar with the text pushed to one end.
                            .background(m.role == "agent" ? Theme.panel : m.role == "user" ? Theme.accentSoft : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(m.role == "user" ? .leading : .trailing, m.role == "tool" ? 0 : 40)
                            .frame(maxWidth: .infinity, alignment: m.role == "user" ? .trailing : .leading)
                    }
                    ForEach(unsent) { m in
                        OutgoingRow(message: m,
                                    retry: { connection.retry(chatId: session.chatId, id: m.id) },
                                    discard: { connection.discard(chatId: session.chatId, id: m.id) })
                    }
                    if !report, messages.isEmpty, unsent.isEmpty { Text("Nothing yet.").superFont(13).foregroundStyle(Theme.textTertiary) }
                }
                .padding(14)
            }
            // A message that waits or failed stands at the end, where the eye is after sending.
            .defaultScrollAnchor(unsent.isEmpty ? nil : .bottom, for: .sizeChanges)
            .onChange(of: unsent.count) { _, _ in Task { await load() } }
            Divider()
            if !pictures.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pictures) { a in
                            Image(uiImage: a.thumbnail).resizable().scaledToFill()
                                .frame(width: 52, height: 52)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    Button { pictures.removeAll { $0.id == a.id } } label: {
                                        Image(systemName: "xmark.circle.fill").font(.system(size: 16))
                                            .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                                    }
                                    .accessibilityLabel("Remove picture")
                                    .offset(x: 5, y: -5)
                                }
                        }
                    }
                    .padding(.horizontal, 12).padding(.top, 10)
                }
                .accessibilityIdentifier("card-pictures")
            }
            HStack(spacing: 6) {
                if connection.conductorTakesPictures {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 6, matching: .images) {
                        Image(systemName: "photo").font(.system(size: 17)).foregroundStyle(Theme.textSecondary)
                            .frame(width: 30, height: 30).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Attach photos")
                    .accessibilityIdentifier("card-attach")
                }
                TextField("Write to this agent", text: $text, selection: $selection, axis: .vertical)
                    .lineLimit(1...3).padding(10)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .focused($typing)
                    // Return sends and Shift+Return breaks the line, as in a chat's composer.
                    .hardwareReturn(text: $text, selection: $selection, focused: $typing) { sendText($0) }
                FieldMic(connection: connection, text: $text)
                Button {
                    sendText()
                } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)) }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pictures.isEmpty)
                    .accessibilityLabel("Send")
            }
            .padding(12)
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                pickerItems = []
                Task {
                    for item in items where pictures.count < 6 {
                        if let a = await ChatView.attachment(from: item) { pictures.append(a) }
                    }
                }
            }
        }
        .confirmationDialog("Merge “\(session.titleWithoutKey)” into main?", isPresented: $confirmMerge, titleVisibility: .visible) {
            Button("Merge into main") { merge() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its \(session.unmerged ?? 0) \(session.unmerged == 1 ? "commit lands" : "commits land") in the project's main branch. You will be asked for Face ID.")
        }
        .task {
            while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(3)) }
        }
        // A message that failed may have arrived all the same, and only the chat itself says so: watched
        // while one is here, so the row goes when the Mac's own copy shows.
        .onChange(of: unsent.contains { if case .failed = $0.status { true } else { false } }, initial: true) { _, failed in
            watch(failed)
        }
        .onDisappear { watch(false) }
        // Looking at an agent for a few seconds is reading its report (the Mac closes a finished agent
        // only after that).
        .task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { await connection.conductorSeen(chatId: session.chatId) }
        }
    }

    /// Written here and not with the Mac yet.
    private var unsent: [Outgoing] { (connection.transcripts[session.chatId]?.outbox ?? []).filter { $0.status != .sent } }

    private func watch(_ on: Bool) {
        guard on != watchingChat else { return }
        watchingChat = on
        if on { connection.subscribe(chatId: session.chatId) } else { connection.unsubscribe(chatId: session.chatId) }
    }

    /// `typed`: the words in the field when that is known to be ahead of `text`, as with Return.
    /// Whether the words were taken out of the box.
    @discardableResult private func sendText(_ typed: String? = nil) -> Bool {
        let t = (typed ?? text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty || !pictures.isEmpty else { return false }
        // One relay frame carries the whole message: the pictures share the chat's own budget.
        let each = Attachment.messageBudget / max(1, pictures.count)
        let imgs = pictures.map { (mediaType: "image/jpeg", data: $0.jpeg(maxBytes: each)) }
        // In the outbox before the box is emptied: it shows above the box until the Mac has it.
        connection.sendToAgent(chatId: session.chatId, text: t, images: imgs,
                               workspaceId: workspaceId.isEmpty ? nil : workspaceId)
        text = ""; pictures = []; Haptics.tap()
        return true
    }

    private func answer(_ approve: Bool) {
        guard let a = session.approval, answerRest.takesAnswer(session.chatId) else { return }
        Haptics.tap()
        Task { approvalProblem = await AgentApproval.answer(a, approve: approve, on: connection); changed() }
    }

    private func act(_ action: String) {
        Haptics.tap()
        if action == "close" || action == "delete" {
            Task { macAsk = await connection.openMacAsk(action, workspaceId: workspaceId, chatId: session.chatId); changed() }
            return
        }
        Task { try? await connection.conductorSession(workspaceId: workspaceId, chatId: session.chatId, action: action); changed() }
    }

    /// Only after the explicit yes in the dialog above, and then Face ID or the passcode.
    private func merge() {
        merging = true
        Task {
            switch await FaceID.confirm(connection: connection, reason: "Merge this agent's work into main") {
            case .ok, .unavailable:
                // A phone with no passcode cannot prove who is holding it; the dialog's yes stands.
                do {
                    try await connection.conductorMerge(workspaceId: workspaceId, chatId: session.chatId)
                    mergeNote = "Merged into main"; Haptics.tap(); changed()
                } catch { mergeNote = "Could not merge: \(error.localizedDescription)" }
            case .cancelled: mergeNote = "Not merged"
            case let .failed(why): mergeNote = "Could not confirm: \(why)"
            }
            merging = false
        }
    }

    private func load() async {
        if let m = try? await connection.conductorMessages(chatId: session.chatId), m != messages { messages = m }
    }
}

/// What an agent waits for, in its words, and the way to where it is answered (RequestSheet): nothing here is an answer.
struct AskPointer: View {
    let session: WireConductorSession
    let open: () -> Void

    private var words: String {
        if let a = session.approval { return a.words }
        let q = session.ask?.choices?.question ?? ""
        return q.isEmpty ? "Needs your answer" : q
    }

    var body: some View {
        Button { Haptics.tap(); open() } label: {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(words).superFont(13, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if let risk = session.approval?.risk, !risk.isEmpty { CarefulTag(risk: risk) }
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    Text("Decide").superFont(13, weight: .semibold)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).opacity(0.7)
                }
                .foregroundStyle(CD.needsYou).fixedSize()
            }
            .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(CD.needsYou.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens what waits for you. Nothing is answered yet.")
        .accessibilityIdentifier("agent-decide")
    }
}

/// What an agent that needs you wants, on its card: its question with the options to tap, the way
/// the Mac's card shows it (ConductorCardAsk). One tap sends the answer; the card says what went.
/// For a question it asked in plain words there is always a Reply to write your own.
struct AgentAskBox: View {
    let connection: Connection
    let chatId: String
    let choices: AskChoices
    let answer: ([String]) -> Void
    let reply: () -> Void
    /// The pictures the agent showed with the question, above it (nil when there are none).
    var pictures: AskPictures? = nil
    var plain: String? = nil

    var body: some View {
        if AskDismissals.shared.isDismissed(chatId, choices) {
            // Put aside with "Not now": nothing was sent, the agent still waits. One tap brings it back.
            Button { AskDismissals.shared.restore(chatId, choices) } label: {
                HStack(spacing: 6) {
                    Text("Question set aside").superFont(13).foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: 4)
                    Text("Show").superFont(13, weight: .semibold).foregroundStyle(CD.needsYou)
                }
                .frame(minHeight: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the agent's question again")
            .accessibilityIdentifier("agent-ask-restore")
        } else { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let pictures { pictures }
            ChoicesView(choices: choices, shown: AskShown(hold: connection.askCardHold(chatId: chatId, choices)),
                        retry: { connection.retryAsk(chatId: chatId, choices: choices) }, choose: answer,
                        dismiss: { AskDismissals.shared.dismiss(chatId, choices) }, plain: plain)
                .id("\(chatId):\(choices.question):\(choices.options.count)")
            if choices.fromText {
                Button(action: reply) {
                    Text("Reply…").superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary)
                        .frame(minHeight: 34)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("agent-ask-reply")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CD.needsYou.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CD.needsYou.opacity(0.35)))
        .padding(.top, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-ask")
    }
}

extension EnvironmentValues {
    /// The agents list sits beside the Conductor's chat (the split): its cards can be dropped on the chat.
    @Entry var conductorChatBeside: Bool = false
}

/// A card lifted to be dropped on the Conductor's chat: it carries the agent's chip, and the finger holds a
/// compact copy of the card (tile, id, title, state) rather than the whole row. Every card shown beside or above
/// that chat has it: the wide list, the slim column and the strip (MiniAgents).
struct AgentCardDrag: ViewModifier {
    let session: WireConductorSession
    var on = true
    var small = false
    func body(content: Content) -> some View {
        if on, let chip = AgentChips.chip(for: session) {
            content.onDrag {
                AgentChips.dragging = chip
                Haptics.tap()
                return AgentChips.itemProvider(chip)
            } preview: {
                AgentDragPreview(session: session, small: small)
            }
        } else {
            content
        }
    }
}

/// What the finger carries: the agent as a small floating card.
struct AgentDragPreview: View {
    let session: WireConductorSession
    /// Lifted off a mini card: two lines at that card's width. iOS shrinks a preview to the width of what it was
    /// lifted from, and the one-line card came out too small to read.
    var small = false
    private var dot: some View { Circle().fill(CD.color(session)).frame(width: 8, height: 8) }
    var body: some View {
        Group {
            if small {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        AgentTile(topic: session.topic, size: 20)
                        AgentRefPill(session: session)
                        Spacer(minLength: 0)
                        dot
                    }
                    Text(MiniAgents.title(session)).superFont(12.5, weight: .semibold)
                        .foregroundStyle(Theme.textPrimary).lineLimit(2).multilineTextAlignment(.leading)
                }
                .frame(width: 144, alignment: .leading)
            } else {
                HStack(spacing: 8) {
                    AgentTile(topic: session.topic, size: 24)
                    AgentRefPill(session: session)
                    Text(session.titleWithoutKey).superFont(14, weight: .semibold)
                        .foregroundStyle(Theme.textPrimary).lineLimit(1)
                        .frame(maxWidth: 240, alignment: .leading)
                    dot
                }
            }
        }
        .padding(.horizontal, small ? 10 : 12).padding(.vertical, small ? 8 : 10)
        .background(Theme.content, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border))
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
