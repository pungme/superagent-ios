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
        tint = CD.color(s)
        word = s.reviewOutcome?.label ?? s.group.label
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

/// What Main has saved to remember, as the Mac's Main keeps it: decisions, data structures, plans.
/// Swipe an entry to make Main forget it.
struct ConductorMemorySheet: View {
    let connection: Connection
    let workspaceId: String
    @Environment(\.dismiss) private var dismiss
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
                        Button(role: .destructive) { forget(e) } label: { Label("Forget", systemImage: "trash") }
                    }
                    // A pointer or a long press: a swipe is not the only way to reach it.
                    .contextMenu {
                        Button(role: .destructive) { forget(e) } label: { Label("Forget", systemImage: "trash") }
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
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            entries = (try? await connection.conductorMemory(workspaceId: workspaceId)) ?? []
            loaded = true
        }
    }

    private func forget(_ e: WireMemoryEntry) {
        Task { entries = (try? await connection.conductorMemory(workspaceId: workspaceId, forget: e.key)) ?? entries }
    }
}

/// The person's rules for how their Conductor works, as the Mac keeps them (Settings → Conductor →
/// Rules there). Switch one off, swipe to delete, add one for this project or all of them. The
/// Conductor itself changes them too when told in chat ("from now on…", "drop the rule about…").
struct ConductorRulesSheet: View {
    let connection: Connection
    let workspaceId: String
    let projectName: String
    @State private var rules: [WireConductorRule] = []
    @State private var loaded = false
    @State private var draft = ""
    @State private var draftScope = "project"
    @State private var failed: String?
    /// The rule whose words are being changed.
    @State private var editing: WireConductorRule?
    @Environment(\.dismiss) private var dismiss

    private func run(_ action: String? = nil, id: String? = nil, scope: String? = nil,
                     text: String? = nil, enabled: Bool? = nil) {
        Task {
            do {
                rules = try await connection.conductorRules(workspaceId: workspaceId, action: action, id: id,
                                                            scope: scope, text: text, enabled: enabled)
                failed = nil
            } catch let e as RpcError where e.code == "bad-params" { failed = e.message }
            catch { failed = "Could not reach the Mac's rules." }
            loaded = true
        }
    }

    @ViewBuilder private func section(_ title: String, _ scope: String, footer: String) -> some View {
        let list = rules.filter { $0.scope == scope }
        Section {
            ForEach(list) { r in
                HStack(spacing: 10) {
                    Button { editing = r } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.text).superFont(14).foregroundStyle(r.enabled ? Theme.textPrimary : Theme.textSecondary)
                                .multilineTextAlignment(.leading)
                            if r.source == "conductor" {
                                Text("Added in chat").superFont(11).foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityHint("Edits its words").accessibilityIdentifier("rule-\(r.id)")
                    Toggle(r.text, isOn: Binding(get: { r.enabled }, set: { v in
                        if let i = rules.firstIndex(of: r) { rules[i].enabled = v }
                        run("update", id: r.id, enabled: v)
                    }))
                    .labelsHidden()
                }
                .swipeActions {
                    Button(role: .destructive) { run("remove", id: r.id) } label: { Label("Delete", systemImage: "trash") }
                    Button { editing = r } label: { Label("Edit", systemImage: "pencil") }.tint(CD.working)
                }
                .contextMenu {
                    Button { editing = r } label: { Label("Edit words", systemImage: "pencil") }
                    Button(role: .destructive) { run("remove", id: r.id) } label: { Label("Delete", systemImage: "trash") }
                }
            }
            if loaded && list.isEmpty {
                Text("No rules yet.").superFont(13).foregroundStyle(Theme.textSecondary)
            }
        } header: { Text(title) } footer: { Text(footer) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("The Conductor always asks you before releases and deploys, merges to main, deleting or discarding work, sending mail and changing tickets, whatever a rule says.",
                          systemImage: "checkmark.shield")
                        .superFont(12).foregroundStyle(Theme.textSecondary)
                }
                section("All projects", "global", footer: "")
                section(projectName, "project", footer: "These win over the rules for all projects.")
                Section {
                    TextField("Add a rule, like “always ask before merging”", text: $draft)
                        .superFont(14)
                        .submitLabel(.done)
                        .onSubmit(add)
                        .accessibilityIdentifier("conductor-rules-add")
                    Picker("For", selection: $draftScope) {
                        Text(projectName).tag("project")
                        Text("All projects").tag("global")
                    }
                    .pickerStyle(.segmented)
                    Button("Add rule", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text(failed ?? "You can also tell the Conductor: “from now on, always…” or “drop the rule about…”.")
                }
            }
            .navigationTitle("Conductor rules")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task { run() }
        .sheet(item: $editing) { r in
            RuleWordsSheet(rule: r) { run("update", id: r.id, text: $0) }.presentationDetents([.medium, .large])
        }
    }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        draft = ""
        run("add", scope: draftScope, text: t)
    }
}

/// The words of one Conductor rule.
private struct RuleWordsSheet: View {
    let rule: WireConductorRule
    let save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var typing: Bool

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Rule", text: $text, axis: .vertical).lineLimit(3...12).focused($typing)
                    .accessibilityIdentifier("rule-words")
            }
            .navigationTitle("Edit rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(words); dismiss() }.disabled(words.isEmpty || words == rule.text)
                        .accessibilityIdentifier("rule-save")
                }
            }
        }
        .onAppear { text = rule.text; typing = true }
    }
}

/// One lasting `openAgent` for a chat. A closure made anew in each redraw never compares equal, so all the rows under it
/// were told their environment had changed and had their text worked out again: some 30 ms each time older rows came in.
@MainActor final class AgentOpener {
    private var go: (String) -> Void = { _ in }
    private var lasting: (@Sendable (String) -> Void)?

    /// The same closure every time; it does what was last asked for here.
    func open(_ go: @escaping (String) -> Void) -> @Sendable (String) -> Void {
        self.go = go
        if let lasting { return lasting }
        let made: @Sendable (String) -> Void = { [weak self] id in
            MainActor.assumeIsolated { self?.go(id) }
        }
        lasting = made
        return made
    }
}
