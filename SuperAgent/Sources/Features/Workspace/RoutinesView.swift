import SwiftUI

/// The project's routines, or every project's with no `workspace` (Settings): what runs on a schedule, when it last ran, and a
/// switch. "Run now" starts one on the Mac immediately. Written, changed and deleted here too,
/// where the Mac answers for it (`macSettingsLevel`).
struct RoutinesView: View {
    let connection: Connection
    var workspace: WireWorkspace?
    @State private var routines: [WireRoutine] = []
    @State private var loading = true
    @State private var selected: WireRoutine?
    @State private var error: String?
    @State private var adding = false
    private var canChange: Bool { connection.macSettingsLevel >= 1 }

    private var mine: [WireRoutine] { workspace.map { w in routines.filter { $0.workspaceId == w.id } } ?? routines }
    /// One part per project, by name, or the one project's alone.
    private var parts: [(id: String, name: String?, routines: [WireRoutine])] {
        guard workspace == nil else { return mine.isEmpty ? [] : [("", nil, mine)] }
        return Dictionary(grouping: mine, by: \.workspaceId)
            .map { id, list in (id, connection.tree.flatMap(\.workspaces).first { $0.id == id }?.name ?? "Another workspace", list) }
            .sorted { ($0.1, $0.0) < ($1.1, $1.0) }.map { ($0.0, $0.1, $0.2) }
    }

    var body: some View {
        List {
            if loading {
                HStack { ProgressView(); Text("Loading routines…").foregroundStyle(.secondary) }.listRowBackground(Theme.card)
            } else if mine.isEmpty {
                ContentUnavailableView("No routines", systemImage: "clock.arrow.2.circlepath",
                                       description: Text(canChange ? "Tap + to have something done on a schedule: “check the build and tell me what broke”, every day."
                                                         : "Ask the agent on the Mac to set one up: “every morning, check the build”."))
                    .listRowBackground(Color.clear)
            }
            ForEach(parts, id: \.id) { part in
                Section {
                    ForEach(part.routines) { r in
                        RoutineRow(routine: r,
                                   toggle: { on in setEnabled(r, on) },
                                   runNow: { run(r) },
                                   open: { selected = r })
                            .listRowBackground(Theme.card)
                    }
                } header: { if let name = part.name { Text(name).textCase(nil) } }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Routines")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let workspace { ToolbarItem(placement: .principal) { PanelTitle(title: "Routines", subtitle: workspace.name) } }
            if canChange, workspace?.isComputer != true {
                ToolbarItem(placement: .primaryAction) {
                    Button { adding = true } label: { Label("Add routine", systemImage: "plus") }
                        .disabled(connection.state != .connected).accessibilityIdentifier("routine-add")
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $selected) { r in RoutineSheet(connection: connection, routine: r) { Task { await load() } } }
        .sheet(isPresented: $adding) {
            NavigationStack { RoutineEditor(connection: connection, workspaceId: workspace?.id, routine: nil) { Task { await load() } } }
        }
        .alert("Routines", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func load() async {
        do { routines = try await connection.listRoutines() } catch { self.error = error.localizedDescription }
        loading = false
    }

    private func setEnabled(_ r: WireRoutine, _ on: Bool) {
        routines = routines.map { var x = $0; if x.id == r.id { x.enabled = on ? 1 : 0 }; return x }
        Task {
            do { try await connection.setRoutineEnabled(id: r.id, enabled: on); Haptics.tap() }
            catch { self.error = error.localizedDescription; await load() }
        }
    }

    private func run(_ r: WireRoutine) {
        routines = routines.map { var x = $0; if x.id == r.id { x.lastRunStatus = "running" }; return x }
        Task {
            do { try await connection.runRoutineNow(id: r.id); Haptics.success() }
            catch { self.error = error.localizedDescription }
            try? await Task.sleep(for: .seconds(3))
            await load()
        }
    }
}

private struct RoutineRow: View {
    let routine: WireRoutine
    let toggle: (Bool) -> Void
    let runNow: () -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Button(action: open) {
                    Text(routine.prompt).superFont(15).foregroundStyle(Theme.textPrimary).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.hoverPlain)
                Spacer()
                Toggle("Enabled", isOn: Binding(get: { routine.isEnabled }, set: { toggle($0) })).labelsHidden().tint(Theme.working)
            }
            HStack(spacing: 6) {
                Image(systemName: statusIcon).foregroundStyle(statusColor)
                Text(summary).superFont(12).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Spacer()
                Button(action: runNow) {
                    Label("Run now", systemImage: "play.fill").superFont(12, weight: .semibold)
                }
                .buttonStyle(.bordered).controlSize(.small).tint(Theme.textPrimary)
                .disabled(routine.lastRunStatus == "running")
            }
        }
        .padding(.vertical, 4)
    }

    private var statusIcon: String {
        switch routine.lastRunStatus {
        case "ok": "checkmark.circle.fill"
        case "error": "xmark.circle.fill"
        case "running": "circle.dotted"
        default: "clock"
        }
    }
    private var statusColor: Color {
        switch routine.lastRunStatus {
        case "ok": Theme.working
        case "error": Theme.danger
        case "running": Theme.needsYou
        default: Theme.textTertiary
        }
    }
    private var summary: String {
        var parts = ["every \(interval)"]
        if routine.lastRunStatus == "running" { parts.append("running now") }
        else if let at = routine.lastRunAt {
            parts.append("last \(Date(timeIntervalSince1970: at / 1000).formatted(.relative(presentation: .named)))")
        } else { parts.append("never run") }
        if let n = routine.runCount, n > 0 { parts.append("\(n) run\(n == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
    private var interval: String { RoutineEvery.label(routine.minutes) }
}

private extension WireRoutine {
    var minutes: Int { Int((intervalMs / 60_000).rounded()) }
}

/// One routine: what it does, how its runs went, and (where the Mac answers for it) Edit and Delete.
private struct RoutineSheet: View {
    let connection: Connection
    @State var routine: WireRoutine
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var runs: [WireRoutineRun]?
    @State private var askDelete = false
    @State private var wholePrompt = false
    @State private var error: String?
    private var canChange: Bool { connection.macSettingsLevel >= 1 }

    var body: some View {
        NavigationStack {
            List {
                Section("Prompt") {
                    // A long one folded: its runs are under it.
                    Text(routine.prompt).lineLimit(wholePrompt ? nil : 6).textSelection(.enabled)
                    if routine.prompt.count > 240 || routine.prompt.split(separator: "\n").count > 6 {
                        Button(wholePrompt ? "Show less" : "Show all") { withAnimation(AppMotion.animation(.change)) { wholePrompt.toggle() } }.superFont(14)
                    }
                }
                    .listRowBackground(Theme.card)
                Section {
                    LabeledContent("Runs every", value: RoutineEvery.label(routine.minutes))
                    LabeledContent("Next run", value: routine.isEnabled ? Date(timeIntervalSince1970: routine.nextRunAt / 1000).formatted(.relative(presentation: .named)) : "Paused")
                } footer: { Text("Routines run while Superagent is open on the Mac.") }
                    .listRowBackground(Theme.card)
                if canChange { pastRuns } else { lastRun }
                if canChange {
                    Section { Button("Delete routine", role: .destructive) { askDelete = true }.accessibilityIdentifier("routine-delete") }
                        .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if canChange {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink("Edit") {
                            RoutineEditor(connection: connection, workspaceId: routine.workspaceId, routine: routine) { changed(); Task { await reload() } }
                        }
                        .disabled(connection.state != .connected).accessibilityIdentifier("routine-edit")
                    }
                }
            }
            .task { await reload() }
            .refreshable { await reload() }
            .alert("Delete this routine?", isPresented: $askDelete) {
                Button("Delete", role: .destructive, action: remove)
                Button("Cancel", role: .cancel) {}
            } message: { Text("It stops running, and its past runs are deleted with it, on the Mac too.") }
            .alert("That didn’t work", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
    }

    private func reload() async {
        guard canChange else { return }
        if let now = try? await connection.listRoutines().first(where: { $0.id == routine.id }) { routine = now }
        do { runs = try await connection.routineRuns(routine.id) } catch { if runs == nil { runs = [] } }
    }

    private func remove() {
        Task {
            do { try await connection.removeRoutine(routine.id); Haptics.success(); changed(); dismiss() } catch { self.error = error.plainWords }
        }
    }

    private var pastRuns: some View {
        Section("Past runs") {
            if let runs {
                if runs.isEmpty { Text("It has not run yet").foregroundStyle(.secondary) }
                ForEach(runs) { r in
                    NavigationLink { RunView(run: r) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            RunMark(status: r.status)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(RunView.when(r)).superFont(14).foregroundStyle(Theme.textPrimary)
                                Text(r.summary.flatMap { $0.isEmpty ? nil : $0 } ?? RunMark.words(r.status)).superFont(12.5).foregroundStyle(Theme.textSecondary).lineLimit(2)
                            }
                        }
                    }
                    .accessibilityIdentifier("routine-run")
                }
            } else { ProgressView() }
        }
        .listRowBackground(Theme.card)
    }

    private var lastRun: some View {
        Section("Last run") {
            if let s = routine.lastRunSummary, !s.isEmpty { Text(s).textSelection(.enabled) }
            else { Text("Nothing recorded yet").foregroundStyle(.secondary) }
            if let at = routine.lastRunAt {
                LabeledContent("When", value: Date(timeIntervalSince1970: at / 1000).formatted(date: .abbreviated, time: .shortened))
            }
            if let t = routine.lastRunTokens, t > 0 { LabeledContent("Tokens", value: t.formatted(.number.notation(.compactName))) }
        }
        .listRowBackground(Theme.card)
    }
}

private struct RunMark: View {
    let status: String
    static func words(_ s: String) -> String {
        switch s { case "ok": "Done"; case "error": "Failed"; case "running": "Running now"; default: "Skipped" }
    }
    var body: some View {
        let (icon, tint): (String, Color) = switch status {
        case "ok": ("checkmark.circle.fill", Theme.working)
        case "error": ("xmark.circle.fill", Theme.danger)
        case "running": ("circle.dotted", Theme.needsYou)
        default: ("forward.circle", Theme.textTertiary)
        }
        Image(systemName: icon).foregroundStyle(tint).superFont(13).accessibilityLabel(Self.words(status))
    }
}

/// One past run in full.
private struct RunView: View {
    let run: WireRoutineRun
    static func when(_ r: WireRoutineRun) -> String {
        Date(timeIntervalSince1970: r.startedAt / 1000).formatted(date: .abbreviated, time: .shortened)
    }
    var body: some View {
        List {
            Section {
                LabeledContent("Result") { HStack(spacing: 6) { RunMark(status: run.status).accessibilityHidden(true); Text(RunMark.words(run.status)) } }
                LabeledContent("Started", value: Self.when(run))
                if let end = run.endedAt, end > run.startedAt { LabeledContent("Took", value: StatWords.span(end - run.startedAt)) }
                if run.tokens > 0 { LabeledContent("Tokens", value: StatWords.tokens(Double(run.tokens))) }
            }
            .listRowBackground(Theme.card)
            Section("What it said") {
                if let s = run.summary, !s.isEmpty { Text(s).textSelection(.enabled) } else { Text("Nothing recorded").foregroundStyle(.secondary) }
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Run")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Write a routine, or change its words and how often it runs. Pushed from its sheet, or a sheet's own first page.
private struct RoutineEditor: View {
    let connection: Connection
    /// nil: a new one, whose project is picked here.
    let workspaceId: String?
    let routine: WireRoutine?
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    /// This new routine's own name: a second try after a lost answer does not make two.
    @State private var key = UUID().uuidString
    @State private var picked: String?
    @State private var prompt = ""
    @State private var minutes = 1440
    @State private var read = false
    @State private var working = false
    @State private var error: String?
    @FocusState private var typing: Bool
    private var words: String { prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var project: String? { workspaceId ?? picked }
    private var unchanged: Bool { routine.map { $0.prompt == words && $0.minutes == minutes } ?? false }

    var body: some View {
        Form {
            if workspaceId == nil {
                Section {
                    Picker("Project", selection: $picked) {
                        if picked == nil { Text("Choose").tag(String?.none) }
                        ForEach(connection.visibleTree.flatMap(\.workspaces).filter { !$0.isComputer }) { Text($0.name).tag(String?.some($0.id)) }
                    }
                    .accessibilityIdentifier("routine-project")
                }
                .listRowBackground(Theme.card)
            }
            Section("What it does") {
                TextField("Check the build and tell me what broke", text: $prompt, axis: .vertical).lineLimit(5...16)
                    .focused($typing).accessibilityIdentifier("routine-prompt")
            }
            .listRowBackground(Theme.card)
            Section {
                Picker("Every", selection: $minutes) {
                    ForEach(RoutineEvery.choices(with: routine?.minutes ?? 1440), id: \.minutes) { Text($0.label).tag($0.minutes) }
                }
                .accessibilityIdentifier("routine-every")
            } footer: {
                Text("It runs by itself in this project, without asking you, while Superagent is open on the Mac. \(routine == nil ? "The first run is one interval from now." : "A new interval counts from now.")")
            }
            .listRowBackground(Theme.card)
            if let error { Section { Text(error).foregroundStyle(Theme.danger) }.listRowBackground(Theme.card) }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle(routine == nil ? "New routine" : "Edit routine")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if routine == nil { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                if working { ProgressView() } else {
                    Button(routine == nil ? "Add" : "Save", action: save).disabled(words.isEmpty || unchanged || project == nil).accessibilityIdentifier("routine-save")
                }
            }
        }
        .interactiveDismissDisabled(working || (routine == nil ? !words.isEmpty : !unchanged))
        .onAppear {
            guard !read else { return }
            read = true
            if let routine { prompt = routine.prompt; minutes = routine.minutes } else { typing = true }
        }
    }

    private func save() {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                if let routine { try await connection.changeRoutine(routine.id, prompt: words == routine.prompt ? nil : words, minutes: minutes == routine.minutes ? nil : minutes) }
                else if let project { try await connection.addRoutine(key: key, workspaceId: project, prompt: words, minutes: minutes) }
                Haptics.success(); done(); dismiss()
            } catch { self.error = error.plainWords }
        }
    }
}

/// "Routines" in the chat's ⋯ menu, where the project's Files and Todo are.
struct RoutinesEntry: View {
    let connection: Connection
    let workspace: WireWorkspace
    let open: (WorkspacePanel) -> Void
    var body: some View {
        if connection.macSettingsLevel >= 1, !workspace.isComputer {
            Button { open(WorkspacePanel(kind: .routines, workspace: workspace)) } label: { Label("Routines", systemImage: "clock.arrow.2.circlepath") }
        }
    }
}
