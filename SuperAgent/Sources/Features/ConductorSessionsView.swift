import SwiftUI

/// A project's Conductor as the Mac's Sessions tab shows it: the numbered sessions with where each
/// stands, and the Confirm / Auto switch for how Main routes your messages.
struct ConductorSessionsView: View {
    let connection: Connection
    let workspace: WireWorkspace
    /// Open a conversation (a session, or Main).
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var state: WireConductorState?
    @State private var error: String?
    @State private var selected: String?

    private var live: [WireConductorSession] {
        (state?.sessions ?? [])
            .filter { $0.status != "closed" }
            .sorted { SessionLook.rank($0) != SessionLook.rank($1) ? SessionLook.rank($0) < SessionLook.rank($1) : ($0.ticket ?? 0) < ($1.ticket ?? 0) }
    }
    private var current: WireConductorSession? {
        live.first { $0.chatId == selected } ?? live.first
    }
    private var needing: Int { live.filter { $0.status == "needs-you" }.count }
    private var working: Int { live.filter { $0.status == "working" }.count }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 18)
            if let state {
                ScrollView {
                    VStack(spacing: 0) {
                        if live.isEmpty {
                            empty
                        } else {
                            dots
                            if let s = current { detail(s) }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                }
                .scrollBounceBehavior(.basedOnSize)
                // Talk to Main and the routing switch stay put under whatever scrolls.
                footer(state)
                    .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 12)
                    .background(Theme.content)
            } else if let error {
                Spacer()
                Text(error).superFont(13).foregroundStyle(Theme.textSecondary)
                Spacer()
            } else {
                Spacer(); ProgressView(); Spacer()
            }
        }
        .background(Theme.content)
        .presentationDetents([.fraction(0.8), .large])
        .presentationDragIndicator(.visible)
        // The Mac changes as agents work; look again while this is open.
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Conductor").superFont(20, weight: .bold).foregroundStyle(Theme.textPrimary)
                Text(summaryLine).superFont(12.5).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button("Done") { dismiss() }.superFont(15, weight: .semibold)
        }
        .padding(.top, 22).padding(.bottom, 14)
    }

    private var summaryLine: String {
        if live.isEmpty { return "No sessions yet" }
        var bits = ["\(live.count) \(live.count == 1 ? "session" : "sessions")"]
        if needing > 0 { bits.append("\(needing) \(needing == 1 ? "needs" : "need") you") }
        if working > 0 { bits.append("\(working) working") }
        return bits.joined(separator: " · ")
    }

    /// One dot per session: its number in a ring that says how it is doing. Tap one to see it below.
    private var dots: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52, maximum: 60), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(live) { s in
                SessionDot(session: s, selected: s.chatId == current?.chatId)
                    .onTapGesture { Haptics.tap(); withAnimation(.snappy(duration: 0.2)) { selected = s.chatId } }
                    .accessibilityIdentifier("conductor-dot-\(s.chatId)")
                    // Main spawned it: the dot pops in from nothing.
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.62), value: live.map(\.chatId))
        .onChange(of: live.map(\.chatId)) { old, new in
            if !old.isEmpty, new.count > old.count { Haptics.tap() }
        }
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private func detail(_ s: WireConductorSession) -> some View {
        let look = SessionLook(s)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let k = s.trackerKey {
                    Text(k).superFont(13, weight: .semibold).monospacedDigit().foregroundStyle(look.tint)
                }
                Text(s.titleWithoutKey.isEmpty ? "Untitled" : s.titleWithoutKey)
                    .superFont(17, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(2)
                Spacer(minLength: 4)
                Text(look.word).superFont(12, weight: .semibold).foregroundStyle(look.tint)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(look.tint.opacity(0.14), in: Capsule())
            }
            if let a = s.approval {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Wants to").superFont(11, weight: .medium).foregroundStyle(Theme.textSecondary)
                    Text(a.preview).superFont(13.5).foregroundStyle(Theme.textPrimary).lineLimit(3)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.needsYou.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if !s.summary.isEmpty {
                Text(s.summary).superFont(14).foregroundStyle(Theme.textSecondary).lineLimit(4)
            }
            chips(s)
            Button { open(s.chatId) } label: {
                Text(s.status == "needs-you" ? "Open to answer" : "Open session")
                    .superFont(15, weight: .semibold)
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .foregroundStyle(s.status == "needs-you" ? Color.black : Theme.textPrimary)
                    .background(s.status == "needs-you" ? Theme.needsYou : Theme.panel,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(s.status == "needs-you" ? Color.clear : Theme.border))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("conductor-open-session")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.border))
        .id(s.chatId)
        .transition(.opacity)
    }

    @ViewBuilder
    private func chips(_ s: WireConductorSession) -> some View {
        let files = s.files?.count ?? 0
        let unmerged = s.unmerged ?? 0
        if s.branch != nil || files > 0 || unmerged > 0 {
            HStack(spacing: 10) {
                if let b = s.branch { HStack(spacing: 4) { Image(systemName: "arrow.triangle.branch"); Text(b).lineLimit(1) } }
                if unmerged > 0 { Text("\(unmerged) unmerged") }
                if files > 0 { Text("\(files) \(files == 1 ? "file" : "files")") }
            }
            .superFont(12).foregroundStyle(Theme.textTertiary)
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up").superFont(26).foregroundStyle(Theme.textTertiary)
            Text("Tell Main what you want done").superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
            Text("It starts a session for each piece of work, and they show up here.")
                .superFont(13).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 36)
    }

    /// Talk to Main, and how it routes: one row.
    private func footer(_ state: WireConductorState) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { open(state.chatId) } label: {
                    Label("Talk to Main", systemImage: "bubble.left.and.text.bubble.right")
                        .superFont(14.5, weight: .semibold)
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(Theme.panel, in: Capsule())
                        .overlay(Capsule().stroke(Theme.border))
                        .foregroundStyle(Theme.textPrimary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conductor-talk-to-main")
                Picker("Routing", selection: Binding(get: { state.routing }, set: { setRouting($0) })) {
                    Text("Confirm").tag("confirm")
                    Text("Auto").tag("auto")
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                .accessibilityIdentifier("conductor-routing")
            }
            Text(state.routing == "auto"
                 ? "Auto: Main starts and routes sessions itself."
                 : "Confirm: Main asks before starting or routing.")
                .superFont(11.5).foregroundStyle(Theme.textTertiary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func load() async {
        do {
            state = try await connection.conductorState(workspaceId: workspace.id)
            error = nil
        } catch {
            if state == nil { self.error = "Could not load the sessions." }
        }
    }

    private func setRouting(_ mode: String) {
        state?.routing = mode
        Haptics.tap()
        Task { try? await connection.conductorSetRouting(workspaceId: workspace.id, routing: mode) }
    }
}

/// How a session reads: its colour, its word, and where it sorts (needs you, working, the rest).
private struct SessionLook {
    let tint: Color
    let word: String
    init(_ s: WireConductorSession) {
        switch s.status {
        case "needs-you": tint = Theme.needsYou; word = "Needs you"
        case "working": tint = Theme.working; word = "Working"
        default: tint = Theme.textTertiary; word = "Idle"
        }
    }
    static func rank(_ s: WireConductorSession) -> Int { s.status == "needs-you" ? 0 : s.status == "working" ? 1 : 2 }
}

/// A session as a dot: its number inside a ring. Green and turning while it works, amber and
/// breathing when it needs you, grey when it is idle. The chosen one is filled.
private struct SessionDot: View {
    let session: WireConductorSession
    let selected: Bool
    var body: some View {
        let look = SessionLook(session)
        SessionMark(status: session.status, tint: look.tint, size: 52, selected: selected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.title), \(look.word)")
        .accessibilityAddTraits(.isButton)
    }
}


/// The Conductor on the Main chat's own page: the sessions Main has started, as a strip of cards
/// across the top, above the conversation. Tap one to open it. A new session pops in as Main
/// starts it. Everything about the Conductor is on this one screen; the sheet is for the full list.
struct ConductorStrip: View {
    let connection: Connection
    let workspace: WireWorkspace
    let open: (String) -> Void
    var showAll: () -> Void = {}

    @State private var state: WireConductorState?

    @State private var inspecting: WireConductorSession?
    @State private var showMemory = false

    private func answer(_ s: WireConductorSession, _ approve: Bool) {
        guard let id = s.approval?.requestId else { return }
        Haptics.tap()
        Task { try? await connection.answerApproval(id: id, approve: approve) }
    }
    private func act(_ s: WireConductorSession, _ action: String) {
        Task {
            try? await connection.conductorSession(workspaceId: workspace.id, chatId: s.chatId, action: action)
            if let next = try? await connection.conductorState(workspaceId: workspace.id) { state = next }
        }
    }

    private var live: [WireConductorSession] {
        (state?.sessions ?? [])
            .filter { $0.status != "closed" }
            .sorted { SessionLook.rank($0) != SessionLook.rank($1) ? SessionLook.rank($0) < SessionLook.rank($1) : $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        // A real container: modifiers on an empty Group never run (the load never started).
        VStack(spacing: 0) {
            if state != nil {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("SESSIONS").superFont(10.5, weight: .semibold).tracking(0.8).foregroundStyle(Theme.textTertiary)
                        Text("\(live.count)").superFont(10.5, weight: .semibold).foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.panel, in: Capsule())
                        Spacer()
                        Button { showMemory = true } label: {
                            Label("Memory", systemImage: "brain").labelStyle(.titleAndIcon).superFont(11, weight: .medium)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .buttonStyle(.plain).padding(.trailing, 8)
                        .accessibilityIdentifier("conductor-memory")
                        Button(action: showAll) {
                            Text(state?.routing == "auto" ? "Auto" : "Confirm").superFont(11, weight: .medium)
                                .foregroundStyle(Theme.textSecondary)
                            Image(systemName: "chevron.right").superFont(8, weight: .bold).foregroundStyle(Theme.textTertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("conductor-strip-all")
                    }
                    .padding(.horizontal, 14)
                    if live.isEmpty {
                        Text("Tell Main what you want done. It starts a session for each piece of work and they appear here.")
                            .superFont(12.5).foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 14).padding(.bottom, 4)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(live) { s in
                                    StripCard(session: s, answer: { approve in answer(s, approve) }) { open(s.chatId) }
                                        .contextMenu {
                                            Button { inspecting = s } label: { Label("Inspect", systemImage: "text.alignleft") }
                                            Button { open(s.chatId) } label: { Label("Open session", systemImage: "arrow.right") }
                                            Button { act(s, "disconnect") } label: { Label("Disconnect from Main", systemImage: "link.badge.minus") }
                                            Button(role: .destructive) { act(s, "close") } label: { Label("Close session", systemImage: "xmark.circle") }
                                        }
                                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                                }
                            }
                            .padding(.horizontal, 14).padding(.vertical, 2)
                        }
                    }
                }
                .padding(.vertical, 8)
                .background(Theme.content)
                .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: live.map(\.chatId))
                .onChange(of: live.map(\.chatId)) { old, new in
                    if !old.isEmpty, new.count > old.count { Haptics.tap() }
                }
                .accessibilityIdentifier("conductor-strip")
            }
        }
        .sheet(isPresented: $showMemory) {
            ConductorMemorySheet(connection: connection, workspaceId: workspace.id)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $inspecting) { s in
            SessionInspectorSheet(connection: connection, session: s, workspaceId: workspace.id, open: { id in inspecting = nil; open(id) })
                .presentationDetents([.medium, .large])
        }
        .task {
            while !Task.isCancelled {
                if let next = try? await connection.conductorState(workspaceId: workspace.id), next != state { state = next }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}

private struct StripCard: View {
    let session: WireConductorSession
    var answer: (Bool) -> Void = { _ in }
    let tap: () -> Void

    var body: some View {
        let look = SessionLook(session)
        Button(action: tap) {
            HStack(alignment: .top, spacing: 10) {
                SessionMark(status: session.status, tint: look.tint, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.titleWithoutKey.isEmpty ? "Untitled" : session.titleWithoutKey)
                        .superFont(13.5, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Text(line).superFont(11.5).foregroundStyle(session.status == "needs-you" ? Theme.needsYou : Theme.textSecondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .padding(.bottom, session.approval != nil ? 34 : 0)
            .overlay(alignment: .bottom) {
                if session.approval != nil {
                    HStack(spacing: 8) {
                        Button { answer(false) } label: {
                            Text("Deny").superFont(12.5, weight: .semibold).frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background(Theme.panel, in: Capsule())
                        }
                        Button { answer(true) } label: {
                            Text("Approve").superFont(12.5, weight: .semibold).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background(Theme.needsYou, in: Capsule())
                        }
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 10).padding(.bottom, 8)
                }
            }
            .frame(width: 232, alignment: .topLeading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(session.status == "needs-you" ? Theme.needsYou.opacity(0.7) : Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("conductor-strip-card")
    }

    private var line: String {
        if let a = session.approval { return "Wants to: \(a.preview)" }
        if !session.summary.isEmpty { return session.summary }
        return SessionLook(session).word
    }
}


/// A session's avatar: the Superagent mark (the soft square) in a ring, in the session's colour.
/// Working: the square breathes and softens toward a circle while a comet runs round the ring.
/// Needs you: a halo pulses out. Idle: still and quiet.
struct SessionMark: View {
    let status: String
    let tint: Color
    var size: CGFloat = 40
    var selected = false
    @State private var on = false

    var body: some View {
        let working = status == "working"
        let needs = status == "needs-you"
        ZStack {
            if needs {
                Circle().stroke(tint.opacity(on ? 0 : 0.55), lineWidth: 2)
                    .scaleEffect(on ? 1.45 : 1)
            }
            Circle().fill(tint.opacity(selected ? 0.30 : 0.14))
            Circle().stroke(tint.opacity(working ? 0.28 : 0.85), lineWidth: size > 40 ? 2 : 1.5)
            if working {
                Circle().trim(from: 0, to: 0.3)
                    .stroke(AngularGradient(colors: [tint.opacity(0), tint], center: .center),
                            style: StrokeStyle(lineWidth: size > 40 ? 3 : 2.5, lineCap: .round))
                    .rotationEffect(.degrees(on ? 360 : 0))
                    .animation(.linear(duration: 1.2).repeatForever(autoreverses: false), value: on)
            }
            RoundedRectangle(cornerRadius: size * (working && on ? 0.19 : 0.1), style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .top, endPoint: .bottom))
                .frame(width: size * 0.36, height: size * 0.36)
                .scaleEffect(working ? (on ? 1.18 : 0.86) : 1)
                .rotationEffect(.degrees(working && on ? 90 : 0))
                .shadow(color: tint.opacity(working || needs ? 0.55 : 0), radius: on ? size * 0.16 : size * 0.05)
                .animation(working ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: on)
        }
        .frame(width: size, height: size)
        .animation(needs ? .easeOut(duration: 1.3).repeatForever(autoreverses: false) : .default, value: on)
        .onAppear { on = true }
        .accessibilityHidden(true)
    }
}


/// What a session has been doing, and a box to write to it: the Mac's inspector.
struct SessionInspectorSheet: View {
    let connection: Connection
    let session: WireConductorSession
    var workspaceId: String = ""
    let open: (String) -> Void
    @State private var messages: [Connection.ConductorMessage] = []
    @State private var text = ""
    @State private var mergeNote: String?
    @State private var merging = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SessionMark(status: session.status, tint: SessionLook(session).tint, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.titleWithoutKey.isEmpty ? "Untitled" : session.titleWithoutKey).superFont(16, weight: .semibold)
                    if let k = session.trackerKey { Text(k).superFont(12).foregroundStyle(Theme.textSecondary) }
                }
                Spacer()
                Button { open(session.chatId) } label: { Text("Open").superFont(14, weight: .semibold) }
            }
            .padding(14)
            if (session.unmerged ?? 0) > 0 {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.merge").foregroundStyle(Theme.textSecondary)
                    Text(mergeNote ?? "\(session.unmerged ?? 0) commits not in main").superFont(13).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Button {
                        merging = true
                        Task {
                            do {
                                try await connection.conductorMerge(workspaceId: workspaceId, chatId: session.chatId)
                                mergeNote = "Merged into main"; Haptics.tap()
                            } catch { mergeNote = "Could not merge: \(error.localizedDescription)" }
                            merging = false
                        }
                    } label: { Text(merging ? "Merging…" : "Merge into main").superFont(13, weight: .semibold) }
                        .disabled(merging || session.status == "working")
                }
                .padding(.horizontal, 14).padding(.bottom, 10)
                .accessibilityIdentifier("conductor-merge")
            }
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
                TextField("Write to this session", text: $text, axis: .vertical)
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
        .task {
            while !Task.isCancelled { await load(); try? await Task.sleep(for: .seconds(3)) }
        }
    }

    private func load() async {
        if let m = try? await connection.conductorMessages(chatId: session.chatId), m != messages { messages = m }
    }
}


/// What Main has saved to remember, as the Mac's Main keeps it: decisions, data structures, plans.
/// Swipe an entry to make Main forget it.
struct ConductorMemorySheet: View {
    let connection: Connection
    let workspaceId: String
    @State private var entries: [WireMemoryEntry] = []
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(entries) { e in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(e.key).superFont(14, weight: .semibold)
                            Text(e.kind).superFont(11, weight: .medium).foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Theme.panel, in: Capsule())
                        }
                        Text(e.text).superFont(13).foregroundStyle(Theme.textSecondary)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            Task { entries = (try? await connection.conductorMemory(workspaceId: workspaceId, forget: e.key)) ?? entries }
                        } label: { Label("Forget", systemImage: "trash") }
                    }
                }
                if loaded && entries.isEmpty {
                    Text("Nothing saved yet. Main keeps decisions, data structures and plans here as it learns them.")
                        .superFont(13).foregroundStyle(Theme.textSecondary)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Main's memory")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            entries = (try? await connection.conductorMemory(workspaceId: workspaceId)) ?? []
            loaded = true
        }
    }
}
