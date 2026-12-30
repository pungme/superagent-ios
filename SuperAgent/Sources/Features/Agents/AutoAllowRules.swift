import SwiftUI

/// The projects whose agents work without asking: each is that Conductor's Auto-allow. Taking one away is free;
/// adding one, or letting it last, asks for Face ID, Touch ID or the passcode every time.
struct AutoAllowRulesSheet: View {
    let connection: Connection
    @Environment(\.dismiss) private var dismiss
    @State private var rules: [WireAutoAllowRule] = []
    @State private var loaded = false
    @State private var ask: SecureAsk?
    @State private var problem: String?
    @State private var removed: WireAutoAllowRule?

    private var on: [WireAutoAllowRule] { rules.filter(\.on) }
    private var off: [WireAutoAllowRule] { rules.filter { !$0.on } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(on) { r in row(r) }
                    if loaded && on.isEmpty {
                        Text("None. Every agent asks before it runs a command or edits a file.").superFont(14).foregroundStyle(Theme.textSecondary)
                    }
                    if let removed {
                        HStack {
                            Text("Auto-allow is off for \(removed.project)").superFont(14).foregroundStyle(Theme.textSecondary)
                            Spacer()
                            Button("Undo") { change(removed, on: true, keep: removed.keep) }.superFont(14, weight: .semibold)
                                .accessibilityIdentifier("auto-allow-undo")
                        }
                    }
                } header: { Text("Allowed without asking") } footer: {
                    Text("Computer use, saved logins, keys, sending mail and the phone remote still ask, always.")
                }
                if !off.isEmpty {
                    Section {
                        Menu {
                            ForEach(off) { r in
                                Menu(r.project) {
                                    Button("Until Superagent restarts") { change(r, on: true, keep: false) }
                                    Button("Also after a restart") { change(r, on: true, keep: true) }
                                }
                            }
                        } label: { Label("Add a project", systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                            .accessibilityIdentifier("auto-allow-add")
                    } footer: { Text("Asks for \(ApprovalKey.check) each time.") }
                }
            }
            .navigationTitle("Auto-allow")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .modifier(AutoAllowAsk(connection: connection, ask: $ask, problem: $problem) { rules = $0; removed = nil })
        .task { await load() }
    }

    private func row(_ r: WireAutoAllowRule) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield.fill").foregroundStyle(ConductorSidebarRow.amberEdge)
            VStack(alignment: .leading, spacing: 1) {
                Text(r.project).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary)
                Text(r.lasts).superFont(12.5).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            Menu {
                Toggle("Until Superagent restarts", isOn: Binding(get: { !r.keep }, set: { if $0 { change(r, on: true, keep: false) } }))
                Toggle("Also after a restart", isOn: Binding(get: { r.keep }, set: { if $0 { change(r, on: true, keep: true) } }))
                Divider()
                Button(role: .destructive) { change(r, on: false, keep: false) } label: { Label("Turn off", systemImage: "xmark.shield") }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.textSecondary).frame(width: 44, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("Change Auto-allow for \(r.project)").accessibilityIdentifier("auto-allow-edit-\(r.workspaceId)")
        }
        .accessibilityElement(children: .contain)
        .swipeActions { Button(role: .destructive) { change(r, on: false, keep: false) } label: { Label("Turn off", systemImage: "xmark.shield") } }
    }

    private func load() async {
        do { rules = try await connection.autoAllowRules() } catch { problem = error.localizedDescription }
        loaded = true
    }

    private func change(_ r: WireAutoAllowRule, on: Bool, keep: Bool) {
        Haptics.tap()
        Task {
            do {
                let c = try await connection.changeAutoAllow(workspaceId: r.workspaceId, on: on, keep: keep)
                withAnimation { rules = c.rules; if !on { removed = r } }
                ask = c.ask
            } catch { problem = error.localizedDescription }
        }
    }
}

/// The Mac's card for turning Auto-allow on: all its words, then Face ID, and what went wrong if it did.
struct AutoAllowAsk: ViewModifier {
    let connection: Connection
    @Binding var ask: SecureAsk?
    @Binding var problem: String?
    /// How the rules stand after a yes.
    let done: ([WireAutoAllowRule]) -> Void

    func body(content: Content) -> some View {
        content
            .alert(ask?.title ?? "", isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } }), presenting: ask) { a in
                Button("Cancel", role: .cancel) {}
                Button("Turn on with \(ApprovalKey.check)") { sign(a) }
            } message: { a in Text("\(a.command)\n\n\(a.note)") }
            // Its own view: two alerts on one view, and the second never shows.
            .background {
                Color.clear.alert("Auto-allow was not changed", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                    Button("OK") {}
                } message: { Text(problem ?? "") }
            }
    }

    private func sign(_ a: SecureAsk) {
        Task {
            do { done(try await connection.signAutoAllow(a)); Haptics.success() }
            catch ApprovalKey.Problem.cancelled { return }
            catch { problem = error.localizedDescription }
        }
    }
}
