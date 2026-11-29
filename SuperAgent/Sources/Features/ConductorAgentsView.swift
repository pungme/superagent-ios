import SwiftUI

/// A project's Conductor as the Mac's Agents list shows it: compact rows grouped by status
/// (Needs you, Working, Idle, Done, Closed folded), a topic icon, the tracker key and #number,
/// what each is doing right now, thumbnails of the pictures it sent. Tap one to read it and write
/// to it. Main, the routing switch and Main's memory sit on top.
struct ConductorAgentsView: View {
    let connection: Connection
    let workspace: WireWorkspace
    @Environment(AppState.self) private var app

    @State private var state: WireConductorState?
    @State private var error: String?
    @State private var query = ""
    @State private var closedOpen = false
    @State private var inspecting: WireConductorSession?
    @State private var showMemory = false
    @State private var shownCommands: Set<String> = []
    @State private var lastNeeding = -1

    private var sessions: [WireConductorSession] { state?.sessions ?? [] }
    private var groups: [(group: AgentGroup, items: [WireConductorSession])] { groupAgents(sessions, query: query) }
    private var liveCount: Int { sessions.filter { $0.status != "closed" }.count }
    private var needing: Int { sessions.filter { $0.status == "needs-you" }.count }
    private var working: Int { sessions.filter { $0.status == "working" }.count }

    var body: some View {
        List {
            if let state {
                mainSection(state)
                if sessions.isEmpty {
                    emptySection
                } else if groups.isEmpty {
                    Section { Text("No agent matches “\(query)”.").superFont(13).foregroundStyle(Theme.textTertiary)
                        .listRowBackground(Theme.card) }
                }
                ForEach(groups, id: \.group) { g in group(g.group, g.items) }
            } else if let error {
                Text(error).superFont(13).foregroundStyle(Theme.textSecondary).listRowBackground(Color.clear)
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.content)
        .navigationTitle("Conductor")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search agents")
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(workspace.name).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                    Text(summaryLine).superFont(11).foregroundStyle(needing > 0 ? Theme.needsYou : Theme.textSecondary)
                }
            }
        }
        .sheet(isPresented: $showMemory) {
            ConductorMemorySheet(connection: connection, workspaceId: workspace.id)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $inspecting) { s in
            SessionInspectorSheet(connection: connection, session: s, workspaceId: workspace.id,
                                  open: { id in inspecting = nil; app.openChatId = id },
                                  changed: { Task { await load() } })
                .presentationDetents([.medium, .large])
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .accessibilityIdentifier("conductor-agents")
    }

    private var summaryLine: String {
        if liveCount == 0 { return "No agents yet" }
        var bits = ["\(liveCount) \(liveCount == 1 ? "agent" : "agents")"]
        if needing > 0 { bits.append("\(needing) \(needing == 1 ? "needs" : "need") you") }
        if working > 0 { bits.append("\(working) working") }
        return bits.joined(separator: " · ")
    }

    // MARK: Main

    private func mainSection(_ state: WireConductorState) -> some View {
        Section {
            Button { Haptics.tap(); app.openChatId = state.chatId } label: {
                HStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.text.bubble.right").superFont(16).foregroundStyle(Theme.textSecondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Main").superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary)
                        Text("Tell it what you want done").superFont(12).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(Theme.card)
            .accessibilityIdentifier("conductor-talk-to-main")
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.branch").superFont(16).foregroundStyle(Theme.textSecondary).frame(width: 28)
                    Text("Routing").superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Picker("Routing", selection: Binding(get: { state.routing }, set: { setRouting($0) })) {
                        Text("Confirm").tag("confirm")
                        Text("Auto").tag("auto")
                    }
                    .pickerStyle(.segmented).frame(width: 160)
                    .accessibilityIdentifier("conductor-routing")
                }
                Text(state.routing == "auto"
                     ? "Auto: Main starts and routes agents itself."
                     : "Confirm: Main asks before starting or routing.")
                    .superFont(11.5).foregroundStyle(Theme.textTertiary).padding(.leading, 40)
            }
            .frame(minHeight: 44).padding(.vertical, 2)
            .listRowBackground(Theme.card)
            Button { showMemory = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "brain").superFont(16).foregroundStyle(Theme.textSecondary).frame(width: 28)
                    Text("Main's memory").superFont(16, weight: .medium).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Image(systemName: "chevron.right").superFont(13, weight: .semibold).foregroundStyle(Theme.textTertiary.opacity(0.7))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowBackground(Theme.card)
            .accessibilityIdentifier("conductor-memory")
        }
    }

    private var emptySection: some View {
        Section {
            VStack(spacing: 8) {
                Image(systemName: "square.stack.3d.up").superFont(26).foregroundStyle(Theme.textTertiary)
                Text("Tell Main what you want done").superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
                Text("It starts an agent for each piece of work, and they show up here.")
                    .superFont(13).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 24)
            .listRowBackground(Theme.card)
        }
    }

    // MARK: Groups

    @ViewBuilder
    private func group(_ g: AgentGroup, _ items: [WireConductorSession]) -> some View {
        // Closed ones stay folded until asked for (a search shows them, so a hit is never hidden).
        let folded = g == .closed && !closedOpen && query.trimmingCharacters(in: .whitespaces).isEmpty
        Section {
            if !folded {
                ForEach(items) { s in
                    AgentRow(connection: connection, workspaceId: workspace.id, session: s,
                             showCommand: shownCommands.contains(s.chatId),
                             toggleCommand: { toggle(s.chatId) },
                             answer: { approve in answer(s, approve) })
                        .contentShape(Rectangle())
                        .onTapGesture { Haptics.tap(); inspecting = s }
                        .listRowBackground(Theme.card)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if s.status == "closed" {
                                Button { act(s, "reopen") } label: { Label("Reopen", systemImage: "arrow.uturn.backward") }.tint(Theme.working)
                            } else {
                                Button(role: .destructive) { act(s, "close") } label: { Label("Close", systemImage: "xmark.circle") }
                            }
                        }
                        .contextMenu {
                            Button { inspecting = s } label: { Label("Read and write to it", systemImage: "text.alignleft") }
                            Button { app.openChatId = s.chatId } label: { Label("Open the conversation", systemImage: "arrow.right") }
                            if s.status == "closed" {
                                Button { act(s, "reopen") } label: { Label("Reopen", systemImage: "arrow.uturn.backward") }
                            } else {
                                Button { act(s, "disconnect") } label: { Label("Disconnect from Main", systemImage: "link.badge.minus") }
                                Button(role: .destructive) { act(s, "close") } label: { Label("Close", systemImage: "xmark.circle") }
                            }
                        }
                }
            }
        } header: {
            if g == .closed {
                Button { withAnimation(.snappy(duration: 0.2)) { closedOpen.toggle() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").superFont(10, weight: .bold)
                            .rotationEffect(.degrees(folded ? 0 : 90))
                        SmallCapsHeader(title: "\(g.label) · \(items.count)")
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conductor-closed-toggle")
            } else {
                SmallCapsHeader(title: "\(g.label) · \(items.count)")
                    .foregroundStyle(g == .needsYou ? Theme.needsYou : Theme.textSecondary)
            }
        }
    }

    // MARK: Actions

    private func toggle(_ id: String) {
        if shownCommands.contains(id) { shownCommands.remove(id) } else { shownCommands.insert(id) }
    }

    private func answer(_ s: WireConductorSession, _ approve: Bool) {
        guard let id = s.approval?.requestId else { return }
        Haptics.tap()
        Task { try? await connection.answerApproval(id: id, approve: approve); await load() }
    }

    private func act(_ s: WireConductorSession, _ action: String) {
        Haptics.tap()
        Task {
            try? await connection.conductorSession(workspaceId: workspace.id, chatId: s.chatId, action: action)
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
            if next != state { withAnimation(.snappy(duration: 0.25)) { state = next } }
            error = nil
            // An agent that starts to need you taps the phone, as a chat that needs you does.
            let now = next.sessions.filter { $0.status == "needs-you" }.count
            if lastNeeding >= 0, now > lastNeeding { Haptics.tap() }
            lastNeeding = now
        } catch {
            if state == nil { self.error = "Could not load the agents." }
        }
    }
}

// MARK: - A row

/// One agent: topic icon in its status colour, title with the tracker key, the #number, what it is
/// doing now, thumbnails of what it sent. A needs-you agent says what it wants in a human line with
/// Approve / Deny under it; the raw command is behind "Show command", never the line.
struct AgentRow: View {
    let connection: Connection
    let workspaceId: String
    let session: WireConductorSession
    var showCommand = false
    var toggleCommand: () -> Void = {}
    var answer: (Bool) -> Void = { _ in }

    var body: some View {
        let look = SessionLook(session)
        let needs = session.status == "needs-you"
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(look.tint.opacity(0.14))
                Image(systemName: session.topic.symbol).superFont(14, weight: .medium).foregroundStyle(look.tint)
            }
            .frame(width: 32, height: 32)
            .overlay(alignment: .bottomTrailing) {
                if session.status == "working" { Circle().fill(Theme.working).frame(width: 9, height: 9).overlay(Circle().stroke(Theme.card, lineWidth: 2)) }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(session.titleWithoutKey.isEmpty ? "Untitled" : session.titleWithoutKey)
                        .superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(Self.age(session.updatedAt)).superFont(11.5).foregroundStyle(Theme.textTertiary)
                }
                chips
                let line = session.contextLine
                if !line.isEmpty {
                    Text(line).superFont(13).lineLimit(2)
                        .foregroundStyle(needs ? Theme.needsYou : Theme.textSecondary)
                }
                if needs, let a = session.approval {
                    let human = HumanApproval.of(a.preview)
                    if let command = human.command {
                        Button(action: toggleCommand) {
                            Text(showCommand ? "Hide command" : "Show command").superFont(12, weight: .medium)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        if showCommand {
                            Text(command).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                                .lineLimit(12).textSelection(.enabled)
                                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    HStack(spacing: 8) {
                        Button { answer(false) } label: {
                            Text("Deny").superFont(14, weight: .semibold).frame(maxWidth: .infinity, minHeight: 36)
                                .background(Theme.panel, in: Capsule()).foregroundStyle(Theme.textPrimary)
                        }
                        .accessibilityIdentifier("agent-deny")
                        Button { answer(true) } label: {
                            Text("Approve").superFont(14, weight: .semibold).frame(maxWidth: .infinity, minHeight: 36)
                                .background(Theme.needsYou, in: Capsule()).foregroundStyle(.black)
                        }
                        .accessibilityIdentifier("agent-approve")
                    }
                    .buttonStyle(.plain).padding(.top, 2)
                }
                if !session.localImages.isEmpty {
                    AgentThumbs(connection: connection, workspaceId: workspaceId, chatId: session.chatId, paths: session.localImages)
                        .padding(.top, 2)
                }
            }
        }
        .frame(minHeight: 44)
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agent-row")
    }

    /// WD-284 · #101 · ⎇ branch · 3 files — quiet, one line.
    private var chips: some View {
        HStack(spacing: 6) {
            if let k = session.trackerKey { chip(k, strong: true) }
            if let n = session.numberChip { chip(n) }
            if let b = session.branch, session.status != "closed" {
                HStack(spacing: 3) { Image(systemName: "arrow.triangle.branch"); Text(b).lineLimit(1) }
                    .superFont(11.5).foregroundStyle(Theme.textTertiary)
            }
            if let u = session.unmerged, u > 0 { Text("\(u) to merge").superFont(11.5).foregroundStyle(Theme.textTertiary) }
            if let a = session.account { chip(a) }
        }
    }

    private func chip(_ text: String, strong: Bool = false) -> some View {
        Text(text).superFont(11.5, weight: strong ? .semibold : .medium).monospacedDigit()
            .foregroundStyle(strong ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Theme.panel, in: Capsule())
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

/// Up to three pictures an agent sent, as small thumbnails, and "+N" for the rest.
struct AgentThumbs: View {
    let connection: Connection
    let workspaceId: String
    let chatId: String
    let paths: [String]
    @State private var shown: String?

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(paths.prefix(3)), id: \.self) { path in
                AgentThumb(connection: connection, workspaceId: workspaceId, chatId: chatId, path: path) { shown = path }
            }
            if paths.count > 3 {
                Text("+\(paths.count - 3)").superFont(12, weight: .semibold).foregroundStyle(Theme.textSecondary)
                    .frame(width: 44, height: 44).background(Theme.panel, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Spacer(minLength: 0)
        }
        .fullScreenCover(item: Binding(get: { shown.map { Shown(path: $0) } }, set: { shown = $0?.path })) { s in
            AgentPicture(connection: connection, workspaceId: workspaceId, chatId: chatId, path: s.path)
        }
    }
    private struct Shown: Identifiable { var path: String; var id: String { path } }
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
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.panel)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if tried {
                    Image(systemName: "photo").foregroundStyle(Theme.textTertiary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Picture from this agent")
        .task {
            if let d = await connection.conductorImage(workspaceId: workspaceId, chatId: chatId, path: path) { image = UIImage(data: d) }
            tried = true
        }
    }
}

/// A picture an agent sent, full screen.
private struct AgentPicture: View {
    let connection: Connection
    let workspaceId: String
    let chatId: String
    let path: String
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image { Image(uiImage: image).resizable().scaledToFit().ignoresSafeArea(edges: .bottom) } else { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 30)).foregroundStyle(.white.opacity(0.85)).padding(16)
            }
            .accessibilityLabel("Close")
        }
        .task {
            if let d = await connection.conductorImage(workspaceId: workspaceId, chatId: chatId, path: path) { image = UIImage(data: d) }
        }
    }
}

// MARK: - Inspector

/// What an agent has been doing, and a box to write to it: the Mac's inspector. Merging asks first,
/// then Face ID (or the passcode) — landing work in main is not one stray tap.
struct SessionInspectorSheet: View {
    let connection: Connection
    let session: WireConductorSession
    var workspaceId: String = ""
    let open: (String) -> Void
    var changed: () -> Void = {}
    @State private var messages: [Connection.ConductorMessage] = []
    @State private var text = ""
    @State private var mergeNote: String?
    @State private var merging = false
    @State private var confirmMerge = false
    @State private var showCommand = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SessionMark(status: session.status, tint: SessionLook(session).tint, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.titleWithoutKey.isEmpty ? "Untitled" : session.titleWithoutKey).superFont(16, weight: .semibold).lineLimit(2)
                    Text([session.trackerKey, session.numberChip, SessionLook(session).word].compactMap { $0 }.joined(separator: " · "))
                        .superFont(12).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button { open(session.chatId) } label: { Text("Open").superFont(14, weight: .semibold) }
            }
            .padding(14)
            if let a = session.approval {
                let human = HumanApproval.of(a.preview)
                VStack(alignment: .leading, spacing: 8) {
                    Text(human.line).superFont(14, weight: .semibold).foregroundStyle(Theme.needsYou)
                    if let c = human.command {
                        Button { showCommand.toggle() } label: {
                            Text(showCommand ? "Hide command" : "Show command").superFont(12, weight: .medium).foregroundStyle(Theme.textSecondary)
                        }
                        if showCommand {
                            Text(c).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                                .lineLimit(14).textSelection(.enabled)
                        }
                    }
                    HStack(spacing: 8) {
                        Button { answer(false) } label: {
                            Text("Deny").superFont(14, weight: .semibold).frame(maxWidth: .infinity, minHeight: 38)
                                .background(Theme.panel, in: Capsule())
                        }
                        Button { answer(true) } label: {
                            Text("Approve").superFont(14, weight: .semibold).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 38)
                                .background(Theme.needsYou, in: Capsule())
                        }
                    }
                    .buttonStyle(.plain)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.needsYou.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    Button(role: .destructive) { act("close") } label: { Label("Close", systemImage: "xmark.circle").superFont(13, weight: .medium) }
                }
                Spacer()
            }
            .padding(.horizontal, 14).padding(.bottom, 10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(messages) { m in
                        Text(m.text)
                            .superFont(m.role == "tool" ? 12 : 14)
                            .foregroundStyle(m.failed == true ? Theme.needsYou : m.role == "tool" ? Theme.textTertiary : Theme.textPrimary)
                            .padding(m.role == "tool" ? 0 : 10)
                            .frame(maxWidth: .infinity, alignment: m.role == "user" ? .trailing : .leading)
                            .background(m.role == "agent" ? Theme.panel : m.role == "user" ? Theme.accentSoft : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if messages.isEmpty { Text("Nothing yet.").superFont(13).foregroundStyle(Theme.textTertiary) }
                }
                .padding(14)
            }
            Divider()
            HStack(spacing: 8) {
                TextField("Write to this agent", text: $text, axis: .vertical)
                    .lineLimit(1...3).padding(10)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button {
                    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty else { return }
                    text = ""; Haptics.tap()
                    Task { try? await connection.conductorSend(chatId: session.chatId, text: t); await load() }
                } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 30)) }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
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
    }

    private func answer(_ approve: Bool) {
        guard let id = session.approval?.requestId else { return }
        Haptics.tap()
        Task { try? await connection.answerApproval(id: id, approve: approve); changed() }
    }

    private func act(_ action: String) {
        Haptics.tap()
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
