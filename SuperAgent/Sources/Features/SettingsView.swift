import SwiftUI

/// The line under a paired Mac: whether it is connected, and which way, for whoever wonders.
enum MacLinkLine {
    static func showsWiFi(state: Connection.State?, route: Connection.Route?) -> Bool {
        state == .connected && route == .sameWiFi
    }

    static func symbol(state: Connection.State?, route: Connection.Route?) -> String? {
        guard state == .connected, let route else { return nil }
        return route == .sameWiFi ? "wifi" : "network"
    }

    static func text(state: Connection.State?, route: Connection.Route?, relay: String) -> String {
        guard state == .connected else { return "Not connected · \(relay)" }
        return route == .sameWiFi ? "Connected · same Wi-Fi" : "Connected · through the relay"
    }
}

struct SettingsView: View {
    @ScaledMetric(relativeTo: .caption) private var routeSymbolWidth = 18
    @State private var diagnosticsCopied = false
    @State private var showPlus = RelayUsage.debugOpensPlus
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// As a sheet (the iPad) there is a Done to close it; as a tab there is
    /// nothing to close and the button dismissed nothing.
    var showsDone = true
    @AppStorage("accent") private var accentChoice = ""
    @AppStorage(DictationCues.key) private var dictationSounds = true

    var onPair: () -> Void

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            List {
                Section("Appearance") {
                    // The same seven as the desktop, so one product, one pink. The accent colours the app;
                    // the icon is a choice of its own below (2026-12-23), as on the Mac.
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Accent colour")
                        HStack(spacing: 12) {
                            ForEach(Theme.Accent.allCases, id: \.rawValue) { a in
                                Button {
                                    UserDefaults.standard.set(a.rawValue, forKey: "accent")
                                    accentChoice = a.rawValue
                                } label: {
                                    Circle()
                                        .fill(a.colour.map(Color.init) ?? Theme.textPrimary)
                                        .frame(width: 26, height: 26)
                                        .overlay {
                                            if accentChoice == a.rawValue || (accentChoice.isEmpty && a == .standard) {
                                                Circle().strokeBorder(Theme.textPrimary, lineWidth: 2).padding(-4)
                                            }
                                        }
                                }
                                .buttonStyle(.hoverPlain)
                                .accessibilityLabel(a == .standard ? "Default accent" : "\(a.rawValue) accent")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    if UIApplication.shared.supportsAlternateIcons { AppIconPicker() }
                }
                .listRowBackground(Theme.card)

                Section {
                    Toggle("Dictation sounds", isOn: $dictationSounds)
                        .accessibilityIdentifier("dictation-sounds-toggle")
                } header: {
                    Text("Dictation")
                } footer: {
                    Text("A soft tone and a light tap when listening starts and when it stops. Silent when the ring/silent switch is down. The mic button shows the same moment either way. Your voice is turned into text on this phone; your Mac tidies the words (no \"um\", your corrections, your project names) and only the text goes.")
                }
                .listRowBackground(Theme.card)

                Section("Paired Macs") {
                    ForEach(app.machines) { m in
                        let c = app.connections[m.id]
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.name)
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Image(systemName: MacLinkLine.symbol(state: c?.state, route: c?.route) ?? "wifi")
                                        .frame(width: routeSymbolWidth)
                                        .opacity(MacLinkLine.symbol(state: c?.state, route: c?.route) == nil ? 0 : 1)
                                        .accessibilityHidden(true)
                                    Text(MacLinkLine.text(state: c?.state, route: c?.route, relay: m.relay))
                                }
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                                .accessibilityElement(children: .combine)
                            }
                            Spacer()
                            if app.selectedMachineId == m.id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                        // Tapping the Mac in use reconnects it now; another Mac switches.
                        .onTapGesture {
                            if app.selectedMachineId == m.id { c?.retryNow() } else { app.switchTo(m.id) }
                        }
                        .swipeActions {
                            Button(role: .destructive) { app.remove(m) } label: { Label("Remove", systemImage: "trash") }
                        }
                    }
                    Button { onPair() } label: { Label(app.machines.allSatisfy { $0.id == "harness" } ? "Pair a Mac" : "Pair another Mac", systemImage: "plus") }
                    if app.machines.contains(where: { $0.id == "harness" }) {
                        Button(role: .destructive) {
                            if let m = app.machines.first(where: { $0.id == "harness" }) { app.leaveDemo(m) }
                        } label: { Label("Leave the demo", systemImage: "xmark.circle") }
                            .accessibilityIdentifier("leave-demo")
                    }
                }
                // Every section on the one card colour: these four fell back to the system's grouped colour, a
                // near-black beside the grey of Appearance and Dictation in dark mode.
                .listRowBackground(Theme.card)
                WidgetSettingsSection()
                if let c = app.connections[app.selectedMachineId ?? ""] {
                    MacSettingsSections(connection: c)
                    // Its row is among the Mac's own settings above, where the Mac answers for those.
                    if c.macSettingsLevel < 1 {
                        Section {
                            NavigationLink {
                                SkillsView(connection: c)
                            } label: {
                                Label("Skills", systemImage: "wand.and.stars")
                            }
                            .accessibilityIdentifier("settings-skills")
                        } footer: {
                            Text("What the agents on \(c.machine.name) can run, your claude.ai skills included.")
                        }
                        .listRowBackground(Theme.card)
                    }
                    AccountsUsageSection(connection: c)
                    // What the phone sees of this Mac's Conductor, so a missing section can be explained.
                    Section {
                        ForEach(ConductorGate.facts(machine: c.info, rows: c.conductorRowsFromChats(), reachable: c.state == .connected), id: \.0) { fact in
                            LabeledContent(fact.0) { Text(fact.1).multilineTextAlignment(.trailing) }
                                .accessibilityIdentifier("conductor-fact")
                        }
                    } header: {
                        Text("Conductor on this Mac")
                    } footer: {
                        Text("The Mac installs updates when it restarts. This phone: \(Bundle.main.shortVersion) (\(Bundle.main.buildNumber)).")
                    }
                    .listRowBackground(Theme.card)
                    ConductorAnswersSection(connection: c)
                }
                // What today has cost on the relay. It has a daily ceiling per Mac,
                // and when it runs out everything simply stops reaching the Mac —
                // worth being able to watch rather than meet as an outage.
                if let usage = app.connections[app.selectedMachineId ?? ""]?.relayUsage {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(usage.isPlus ? "Data used · Plus" : "Data used")
                                Spacer()
                                Text(usage.summary).foregroundStyle(.secondary)
                            }
                            ProgressView(value: usage.fraction)
                                .tint(usage.isNearLimit ? Theme.danger : Theme.accent)
                        }
                        .padding(.vertical, 2)
                        // The way up sits right under the number, always: not in a menu,
                        // and not only once the day is nearly spent.
                        Group {
                            Button { showPlus = true } label: {
                                HStack {
                                    Label(usage.isPlus ? "Superagent Plus" : "Upgrade to Plus", systemImage: "sparkles")
                                        .foregroundStyle(Theme.accent)
                                    Spacer()
                                    // "On" only from the relay's own word; everything else is an offer.
                                    Text(usage.isPlus ? "On" : "5 GB a day").foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .accessibilityIdentifier("upgrade-to-plus")
                        }
                    } header: {
                        Text("Relay")
                    } footer: {
                        Text(usage.note)
                    }
                    .id("relay-section")
                    .listRowBackground(Theme.card)
                }
                Section {
                    LabeledContent("Version", value: "\(Bundle.main.shortVersion) (\(Bundle.main.buildNumber))")
                    LabeledContent("Device id", value: String(DeviceIdentity.id.prefix(8)))
                    Button {
                        UIPasteboard.general.string = PhoneDiagnostics.report()
                        diagnosticsCopied = true
                    } label: {
                        Label(diagnosticsCopied ? "Copied" : "Copy Freeze & Crash Report",
                              systemImage: diagnosticsCopied ? "checkmark" : "doc.on.doc")
                    }
                } footer: {
                    Text("Everything between \(thisDevice) and your Mac is end-to-end encrypted; the relay only forwards. Remove a Mac here or from the Mac's Settings → Phone.")
                }
                .listRowBackground(Theme.card)
            }
            .scrollContentBackground(.hidden)
            // The sidebar's "update is ready" leads here: straight to it.
            .task(id: app.connections[app.selectedMachineId ?? ""]?.macSettingsState.showUpdate == true) {
                guard let s = app.connections[app.selectedMachineId ?? ""]?.macSettingsState, s.showUpdate else { return }
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation { proxy.scrollTo(MacSettingsSections.updateAnchor, anchor: .center) }
                s.showUpdate = false
            }
            #if DEBUG
            // `-scrollToRelay`: screenshots of the Relay section without swiping to it.
            .onAppear {
                if ProcessInfo.processInfo.arguments.contains("-scrollToRelay") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { proxy.scrollTo("relay-section", anchor: .center) }
                }
            }
            #endif
            }
            .background(Theme.panel)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if showsDone { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
            .modifier(MacSettingsAsks(connection: app.connections[app.selectedMachineId ?? ""]))
            .sheet(isPresented: $showPlus) { PlusSheet(connection: app.connections[app.selectedMachineId ?? ""]) }
        }
    }
}

/// Settings → Skills: what an agent on the Mac can run, as the Mac's Settings →
/// Skills lists it. The claude.ai ones are synced from the account and managed
/// there; the rest is added from a link and removed here (with a Mac from before: on the Mac).
struct SkillsView: View {
    let connection: Connection
    @State private var provider = "claude"
    @State private var skills: [WireSkill]?
    @State private var error: String?
    /// The project whose own skills are listed too; nil: only what every project has.
    @State private var workspace: WireWorkspace?
    @State private var adding = false
    @State private var removing: WireSkill?
    @State private var refused: String?
    private var canChange: Bool { connection.macSettingsLevel >= 1 && connection.state == .connected }

    private var groups: [(title: String, items: [WireSkill])] {
        let all = skills ?? []
        return [
            ("From claude.ai", all.filter { $0.scope == "claude.ai" }),
            ("Skills", all.filter { $0.scope != "claude.ai" && $0.kind == "skill" }),
            ("Commands", all.filter { $0.scope != "claude.ai" && $0.kind == "command" })
        ].filter { !$0.items.isEmpty }
    }

    var body: some View {
        List {
            Section {
                Picker("Agent", selection: $provider) {
                    Text("Claude").tag("claude")
                    Text("Codex").tag("codex")
                    Text("Antigravity").tag("antigravity")
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if connection.macSettingsLevel >= 1 {
                Section {
                    Picker("Project", selection: $workspace) {
                        Text("All projects").tag(WireWorkspace?.none)
                        ForEach(connection.visibleTree.flatMap(\.workspaces).filter { !$0.isComputer && !$0.isBrowser }) { Text($0.name).tag(WireWorkspace?.some($0)) }
                    }
                    .accessibilityIdentifier("skills-project")
                }
                .listRowBackground(Theme.card)
            }
            if let error {
                Section { Text(error).foregroundStyle(Theme.danger) }
            } else if skills == nil {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
            } else if groups.isEmpty {
                Section { Text("No skills yet.").foregroundStyle(.secondary) }
            }
            ForEach(groups, id: \.title) { g in
                Section(g.title) {
                    ForEach(g.items, id: \.self) { s in
                        VStack(alignment: .leading, spacing: 3) {
                            Text("/" + s.name).font(.body.monospaced())
                            if !s.description.isEmpty {
                                Text(s.description).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                            }
                            if s.scope == "project" {
                                Text("This project").font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 2)
                        .accessibilityElement(children: .combine)
                        .swipeActions {
                            // A project's commands are its own files: the Mac does not remove those either.
                            if canChange, s.scope != "claude.ai", !(s.scope == "project" && s.kind == "command") {
                                Button { removing = s } label: { Label("Remove", systemImage: "trash") }.tint(Theme.danger)
                            }
                        }
                    }
                }
                .listRowBackground(Theme.card)
            }
            Section {
            } footer: {
                Text(connection.macSettingsLevel >= 1
                     ? "Type / in a chat to use one. Swipe to remove one; the claude.ai ones are managed at claude.ai."
                     : "Type / in a chat to use one. Add or remove skills on the Mac in Settings → Skills; the claude.ai ones are managed at claude.ai.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Skills")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: provider + (workspace?.id ?? "")) { await load() }
        .toolbar {
            if connection.macSettingsLevel >= 1 {
                ToolbarItem(placement: .primaryAction) {
                    Button { adding = true } label: { Label("Add a skill", systemImage: "plus") }.disabled(!canChange).accessibilityIdentifier("skill-add")
                }
            }
        }
        .sheet(isPresented: $adding) {
            AddSkillSheet(connection: connection, provider: provider, workspace: workspace) { Task { await load() } }
        }
        .confirmationDialog("Remove /\(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { s in
            Button("Remove", role: .destructive) { remove(s) }
        } message: { s in
            Text("Agents \(s.scope == "project" ? "in this project" : "on this Mac") can no longer use it. It goes to the Mac's Trash.")
        }
        .alert("That didn’t work", isPresented: Binding(get: { refused != nil }, set: { if !$0 { refused = nil } })) {
            Button("OK") {}
        } message: { Text(refused ?? "") }
    }

    private func remove(_ s: WireSkill) {
        Task {
            do { try await connection.removeSkill(s, provider: provider, workspaceId: workspace?.id); Haptics.success() }
            catch { refused = error.plainWords }
            await load()
        }
    }

    private func load() async {
        do {
            skills = try await connection.skills(provider: provider, workspaceId: workspace?.id)
            error = nil
        } catch {
            self.error = connection.state == .connected
                ? "The Mac could not list them. It may need a newer Superagent."
                : "Not connected to the Mac."
        }
    }
}

/// Every Conductor on this Mac with its Answers switch: the Mac's Settings → Conductor list and the same
/// per-Conductor value as the Answers pill in each Conductor's composer (here and on the Mac).
private struct ConductorAnswersSection: View {
    let connection: Connection

    var body: some View {
        let rows = connection.conductorRowsFromChats(allSpaces: true)
        if connection.conductorAnswersSupported, !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    Toggle(isOn: Binding(
                        get: { connection.conductorAnswers[row.workspaceId] ?? false },
                        set: { on in
                            Haptics.tap()
                            Task { await connection.conductorSetSelfAnswer(workspaceId: row.workspaceId, on: on) }
                        })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).lineLimit(1)
                            Text(connection.conductorAnswers[row.workspaceId] == true ? "Answers obvious questions" : "Asks you every time")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("answers-switch-\(row.workspaceId)")
                }
            } header: {
                Text("Conductor answers")
            } footer: {
                Text("On, a Conductor answers its agents' obvious, low-risk questions and tells you in one line. Never releases, merges, deleting, mail, tickets, payments or permissions.")
            }
            .listRowBackground(Theme.card)
            .task(id: rows.map(\.workspaceId)) {
                for row in rows { await connection.conductorSelfAnswer(workspaceId: row.workspaceId) }
            }
        }
    }
}

/// Always occupies the same space; only an authenticated, live direct route is announced.
struct SameWiFiIndicator: View {
    let state: Connection.State
    let route: Connection.Route

    var body: some View {
        let visible = MacLinkLine.showsWiFi(state: state, route: route)
        Image(systemName: "wifi")
            .font(.caption)
            .foregroundStyle(Theme.textSecondary)
            .opacity(visible ? 1 : 0)
            .accessibilityLabel("Connected on the same Wi-Fi")
            .accessibilityHidden(!visible)
            .accessibilityIdentifier("same-wifi-indicator")
            .transaction { $0.animation = nil }
    }
}
