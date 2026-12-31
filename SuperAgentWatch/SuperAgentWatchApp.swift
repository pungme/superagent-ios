import SwiftUI
import WatchKit

@main
struct SuperAgentWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchBackground.self) private var background
    @State private var store = WatchStore()
    @Environment(\.scenePhase) private var phase
    @Environment(\.isLuminanceReduced) private var dimmed
    var body: some Scene {
        WindowGroup {
            WatchHome(store: store)
                .id(store.demo)
                .privacySensitive()
                .redacted(reason: phase != .active || dimmed ? .privacy : [])
                .allowsHitTesting(phase == .active && !dimmed)
                .onChange(of: phase) { _, value in
                    if value == .active { Task { await store.refresh() } }
                    else { store.hidePrivateText() }
                }
        }
    }
}

struct WatchHome: View {
    @Bindable var store: WatchStore
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var phase
    @State private var now = Date()
    private var fresh: Bool { !store.summary.machines.isEmpty && store.summary.machines.allSatisfy { $0.isFresh(at: max(now, Date())) } }
    private let order: [CompanionSummary.WorkState] = [.needsYou, .working, .ready, .done, .waiting]
    private var hidden: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-dimmed") { return true }
        #endif
        return dimmed || phase != .active
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                        Text(store.summary.machines.isEmpty ? "Welcome" : (!fresh ? "Last known: \(store.summary.needsYouCount)" : (store.summary.needsYouCount == 0 ? "All quiet" : "\(store.summary.needsYouCount) \(store.summary.needsYouCount == 1 ? "needs" : "need") you")))
                            .font(.headline).foregroundStyle(!fresh ? Color.secondary : (store.summary.needsYouCount == 0 ? CardLook.done : CardLook(dark: true).ask))
                        if store.summary.machines.isEmpty { Text("Open iPhone to connect").font(.footnote) }
                        else { Text("As of \(WatchDates.label(store.summary.watchObservedAt))").font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer(minLength: 4)
                        if !hidden {
                            NavigationLink { WatchTalk(store: store) } label: {
                                Image(systemName: "mic.fill").font(.title3).frame(width: 44, height: 44)
                            }.buttonStyle(.plain).accessibilityLabel("Talk to Conductor")
                        }
                    }.padding(.vertical, 4)
                    if !store.phoneReachable { Label("iPhone unavailable", systemImage: "iphone.slash").font(.footnote) }
                    else if store.summary.machines.contains(where: { $0.connection == .offline }) { Label("Mac offline", systemImage: "desktopcomputer.trianglebadge.exclamationmark").font(.footnote) }
                }
                WatchLeaveDemo(store: store)
                if !hidden {
                    ForEach(order, id: \.self) { state in
                        let rows = rows(state)
                        if !rows.isEmpty {
                            Section(state.word) {
                                ForEach(rows) { row in
                                    NavigationLink {
                                        WatchAgent(store: store, machine: row.machine, itemId: row.item.id)
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Label(row.project, systemImage: row.symbol)
                                                .font(.caption2).foregroundStyle(state.tint).lineLimit(1)
                                            Text(row.item.title).font(.body).lineLimit(3)
                                        }.padding(.vertical, 3).privacySensitive()
                                    }
                                }
                            }
                        }
                    }
                    if fresh && store.summary.machines.flatMap(\.items).isEmpty {
                        Text("Nothing needs your attention. Your agents will appear here.").font(.footnote).foregroundStyle(.secondary)
                    } else if !fresh {
                        Text("Open to refresh").font(.footnote).foregroundStyle(.secondary)
                    }
                    Section {
                        Button { Task { await store.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        if store.summary.machines.isEmpty && !store.demo { Button("Explore demo") { store.useDemo() } }
                    }
                } else { Text("Raise your wrist to view agents").font(.footnote).foregroundStyle(.secondary) }
            }
            .navigationTitle(store.demo ? "Demo · Superagent" : "Superagent")
            .toolbarTitleDisplayMode(.inline)
            .task {
                while !Task.isCancelled {
                    now = Date()
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                }
            }
            .modifier(WatchFixtureTextSize())
        }
    }
    struct Row: Identifiable {
        var machine: String
        var item: CompanionSummary.Item
        var project: String
        var symbol: String
        var id: String { machine + ":" + item.id }
    }
    private func rows(_ state: CompanionSummary.WorkState) -> [Row] {
        // A Mac that is away hides its own agents, not those of another Mac.
        store.summary.machines.filter { $0.isFresh(at: max(now, Date())) }.flatMap { m in
            m.items.filter { $0.state == state }.map { item in
                let project = m.projects.first { $0.id == item.projectId }
                return Row(machine: m.id, item: item, project: project?.name ?? "Project", symbol: project?.symbol ?? "folder")
            }
        }
    }
}
extension CompanionSummary.WorkState {
    var word: String {
        switch self { case .needsYou: "Needs you"; case .working: "Working"; case .ready: "Ready to check"; case .done: "Done"; case .waiting: "Waiting" }
    }
    /// The Live Activity card's colours; the Watch is always dark. The card has none of its own for "Ready to check".
    var tint: Color {
        switch self { case .needsYou: CardLook(dark: true).ask; case .working: CardLook.working; case .ready, .done: CardLook.done; case .waiting: .secondary }
    }
}
struct WatchAgent: View {
    @Bindable var store: WatchStore
    let machine: String
    let itemId: String
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var phase
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { tick in
            List {
                if !dimmed && phase == .active {
                    if let mac = store.summary.machines.first(where: { $0.id == machine }),
                       let item = mac.items.first(where: { $0.id == itemId }) {
                        if mac.isFresh(at: tick.date) {
                            Text(item.state.word).foregroundStyle(item.state.tint).font(.headline)
                            Text(item.title).font(.headline).privacySensitive()
                            Text("Updated \(WatchDates.label(item.updatedAt, now: tick.date))").font(.footnote)
                            if item.state == .needsYou { Text("Questions and approvals stay on iPhone.").font(.footnote) }
                            else { NavigationLink("Talk to agent") { WatchComposer(store: store, machine: machine, project: item.projectId, chat: item.id) } }
                            Button("Open on iPhone") {
                                Task { await store.send(.init(operation: .openOnPhone, id: UUID(), machineId: machine, projectId: item.projectId, chatId: item.id, createdAt: Date())) }
                            }
                        } else {
                            Text("Open to refresh")
                            Text("As of \(WatchDates.label(mac.observedAt, now: tick.date))").font(.footnote)
                            Button("Refresh") { Task { await store.refresh() } }
                        }
                    } else { Text("This agent is no longer available.") }
                    if let note = store.note { Text(note).font(.footnote) }
                } else { Text("Raise your wrist to read").font(.footnote) }
                WatchLeaveDemo(store: store)
            }
        }.navigationTitle(store.demo ? "Demo · Agent" : "Agent")
    }
}
struct WatchTalk: View {
    @Bindable var store: WatchStore
    var body: some View {
        List {
            ForEach(store.summary.machines) { machine in
                ForEach(machine.projects) { project in
                    NavigationLink("\(project.name) · Conductor") {
                        WatchComposer(store: store, machine: machine.id, project: project.id, chat: "$conductor")
                    }.privacySensitive()
                }
            }
            if store.summary.machines.isEmpty { Text("Connect your iPhone to choose a project.") }
            WatchLeaveDemo(store: store)
        }.navigationTitle(store.demo ? "Demo · Talk" : "Talk")
    }
}
struct WatchComposer: View {
    @Bindable var store: WatchStore
    let machine: String
    let project: String
    let chat: String
    @State private var text = ""
    @State private var request: WatchRequest?
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var phase
    var body: some View {
        List {
            if !dimmed && phase == .active {
                if let request {
                    Text(request.text ?? "").privacySensitive()
                    Text("Review your message before sending.").font(.footnote).foregroundStyle(.secondary)
                    Button(store.busy ? "Sending…" : (store.pending == nil && store.note == "Sent" ? "Sent" : (store.pending == nil ? "Send" : "Check delivery"))) {
                        Task { await store.send(request) }
                    }.disabled(store.busy || (store.pending == nil && store.note == "Sent"))
                    if let note = store.note { Text(note).font(.footnote) }
                } else {
                    TextField("Say or type a message", text: $text).privacySensitive()
                    Text("Use the microphone on the keyboard to dictate.").font(.footnote).foregroundStyle(.secondary)
                    Button("Review") {
                        store.note = nil
                        request = .init(operation: .message, id: UUID(), machineId: machine, projectId: project, chatId: chat, text: text, createdAt: Date())
                    }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.utf8.count > 4000)
                }
                Text("For questions or approvals, open iPhone.").font(.footnote).foregroundStyle(.secondary)
            } else { Text("Raise your wrist to continue") }
            WatchLeaveDemo(store: store)
        }.navigationTitle(store.demo ? "Demo" : "Message")
    }
}

private struct WatchFixtureTextSize: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-largeText") { content.environment(\.dynamicTypeSize, .accessibility5) }
        else { content }
        #else
        content
        #endif
    }
}

/// The title of every demo screen says "Demo"; this row is on every one of them too.
private struct WatchLeaveDemo: View {
    @Bindable var store: WatchStore
    var body: some View {
        if store.demo {
            Button { store.leaveDemo() } label: { Label("Leave demo", systemImage: "xmark.circle") }
                .tint(CardLook(dark: true).ask).foregroundStyle(CardLook(dark: true).ask)
        }
    }
}
