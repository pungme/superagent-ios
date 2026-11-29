import SwiftUI

/// Opens the Agents list with one agent's row pulsed: what a receipt in Main does when tapped.
private struct OpenAgentKey: EnvironmentKey { static let defaultValue: @Sendable (String) -> Void = { _ in } }
extension EnvironmentValues {
    var openAgent: @Sendable (String) -> Void {
        get { self[OpenAgentKey.self] }
        set { self[OpenAgentKey.self] = newValue }
    }
}

/// How a session reads: its colour, its word, and where it sorts (needs you, working, the rest).
struct SessionLook {
    let tint: Color
    let word: String
    init(_ s: WireConductorSession) {
        tint = CD.color(s.group)
        word = s.group.label
    }
    /// The colour of a raw status, for a dot that just left it.
    static func tint(forStatus status: String) -> Color {
        switch status {
        case "needs-you": CD.needsYou
        case "working": CD.working
        default: CD.idle
        }
    }
    static func rank(_ s: WireConductorSession) -> Int { s.status == "needs-you" ? 0 : s.status == "working" ? 1 : 2 }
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
                        Text("AGENTS").superFont(10.5, weight: .semibold).tracking(0.8).foregroundStyle(Theme.textTertiary)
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
                        Text("Tell the Conductor what you want done. It starts an agent for each piece of work and they appear here.")
                            .superFont(12.5).foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 14).padding(.bottom, 4)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 10) {
                                ForEach(live) { s in
                                    StripCard(session: s, answer: { approve in answer(s, approve) }) { open(s.chatId) }
                                        .contextMenu {
                                            Button { inspecting = s } label: { Label("Inspect", systemImage: "text.alignleft") }
                                            Button { open(s.chatId) } label: { Label("Open conversation", systemImage: "arrow.right") }
                                            Button { act(s, "disconnect") } label: { Label("Disconnect from Main", systemImage: "link.badge.minus") }
                                            Button(role: .destructive) { act(s, "close") } label: { Label("Close", systemImage: "xmark.circle") }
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
        Button(action: tap) {
            HStack(alignment: .top, spacing: 10) {
                AgentTile(topic: session.topic, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.titleWithoutKey.isEmpty ? "Untitled" : session.titleWithoutKey)
                        .superFont(13.5, weight: .semibold).foregroundStyle(Theme.textPrimary).lineLimit(1)
                    Text(line).superFont(11.5).foregroundStyle(session.status == "needs-you" ? CD.needsYou : Theme.textSecondary).lineLimit(2)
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
                            Text("Approve").superFont(12.5, weight: .semibold).foregroundStyle(CD.accentText).frame(maxWidth: .infinity).padding(.vertical, 6)
                                .background(CD.accent, in: Capsule())
                        }
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 10).padding(.bottom, 8)
                }
            }
            .frame(width: 232, alignment: .topLeading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(session.status == "needs-you" ? CD.needsYou.opacity(0.7) : Theme.border))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("conductor-strip-card")
    }

    private var line: String {
        if let a = session.approval { return HumanApproval.of(a.preview).line }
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
