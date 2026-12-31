import SwiftUI

/// Settings → the Mac's own settings, kept on the Mac: a waiting update, notifications, and the doors to the rest.
/// Nothing of it shows with a Mac from before (`macSettingsLevel` 0).
struct MacSettingsSections: View {
    let connection: Connection

    private var state: MacSettingsState { connection.macSettingsState }
    private var mac: String { connection.machine.name }
    private var live: Bool { connection.state == .connected }

    var body: some View {
        if connection.macSettingsLevel >= 1 {
            updateSection
            Section {
                notification("Agent finished", "done", \.done)
                notification("Agent needs you", "needsYou", \.needsYou)
            } header: {
                Text("Notifications")
            } footer: {
                Text("For banners on \(mac) and for pushes on every paired phone.")
            }
            .listRowBackground(Theme.card)
            Section {
                door("Routines", "clock.arrow.2.circlepath", "settings-routines") { RoutinesView(connection: connection) }
                door("Power and limits", "bolt", "settings-power") { PowerLimitsView(connection: connection) }
                door("Statistics", "chart.bar", "settings-statistics") { StatisticsView(connection: connection) }
                door("Connections", "link", "settings-connections") { ConnectionsView(connection: connection) }
                door("Skills", "wand.and.stars", "settings-skills") { SkillsView(connection: connection) }
            } header: {
                Text(mac)
            } footer: {
                Text("These are the Mac's own settings: a change here shows there. Computer use, remote control, saved logins, keys and new accounts are set on the Mac.")
            }
            .listRowBackground(Theme.card)
        }
    }

    private func door(_ title: String, _ icon: String, _ id: String, @ViewBuilder _ to: @escaping () -> some View) -> some View {
        NavigationLink { to() } label: { Label(title, systemImage: icon) }.accessibilityIdentifier(id)
    }

    private func notification(_ title: String, _ key: String, _ path: WritableKeyPath<WireNotifications, Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { state.notifications?[keyPath: path] ?? true }, set: { on in
            let before = state.notifications
            state.notifications?[keyPath: path] = on
            Task {
                do { try await connection.setNotifications([key: .bool(on)]) }
                catch { state.notifications = before; state.error = error.plainWords }
            }
        }))
        .disabled(state.notifications == nil || !live)
        .accessibilityIdentifier("notify-\(key)")
    }

    // MARK: The update

    @ViewBuilder
    private var updateSection: some View {
        if let r = state.restarting {
            Section {
                TimelineView(.periodic(from: r.since, by: 5)) { t in
                    let late = t.date.timeIntervalSince(r.since) > 180
                    HStack(spacing: 12) {
                        if late { Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.needsYou) } else { ProgressView() }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(late ? "Not back yet" : "Restarting into \(r.version)")
                            Text(late ? "\(mac) has not come back with \(r.version). If this lasts, look at the Mac." : "The link comes back by itself.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("Update") }
            .listRowBackground(Theme.card)
            .task(id: live) { while live, state.restarting != nil, !Task.isCancelled { await connection.loadUpdate(); try? await Task.sleep(for: .seconds(4)) } }
        } else if connection.macSettingsLevel >= 2 {
            let u = state.update
            Section {
                // A waiting update names the version the Mac has itself.
                if u?.ready == nil || u?.busy == true {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Superagent \(u?.current ?? connection.info?.appVersion ?? "")")
                        Text(u?.state == "upToDate" ? "Up to date on \(mac)." : "On \(mac).").font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("update-current")
                }
                notInstalledRow
                // Asking again is on the row that shows the wait: a task on the Section would run once per row.
                if let u, u.busy || u.state == "failed" {
                    updateProgress(u).task(id: "\(live) \(u.busy)") {
                        while live, state.update?.busy == true, !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(1.5))
                            await connection.loadUpdate()
                        }
                    }
                }
                if let v = u?.ready { waiting(v) }
                if u?.busy != true {
                    Button("Check for updates") {
                        Haptics.tap()
                        Task { do { try await connection.checkForUpdate() } catch { state.error = error.plainWords } }
                    }
                    .disabled(!live)
                    .accessibilityIdentifier("update-check")
                }
            } header: { Text("Update") }
            .listRowBackground(Theme.card)
            .id(Self.updateAnchor)
        } else if state.update?.ready != nil || state.notInstalled != nil {
            Section {
                notInstalledRow
                if let v = state.update?.ready { waiting(v) }
            } header: { Text("Update") }
            .listRowBackground(Theme.card)
            .id(Self.updateAnchor)
        }
    }

    static let updateAnchor = "mac-update"

    @ViewBuilder
    private var notInstalledRow: some View {
        if let v = state.notInstalled {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.needsYou)
                Text("The update did not install. \(mac) is still on \(v).")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("update-not-installed")
        }
    }

    @ViewBuilder
    private func updateProgress(_ u: WireUpdate) -> some View {
        switch u.state {
        case "checking":
            HStack(spacing: 12) { ProgressView(); Text("Checking for updates…") }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("update-checking")
        case "downloading":
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Downloading \(u.next ?? "the update")…")
                    Spacer()
                    if let p = u.percent { Text("\(Int(p))%").monospacedDigit().foregroundStyle(.secondary) }
                }
                ProgressView(value: min(max(u.percent ?? 0, 0), 100), total: 100).tint(Theme.accent)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("update-downloading")
        case "failed":
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.needsYou)
                Text(u.problem ?? "The update did not work. Try again.")
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("update-failed")
        default:
            EmptyView()
        }
    }

    /// A downloaded update: what it is, and the restart that installs it (asked about first).
    @ViewBuilder
    private func waiting(_ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Superagent \(v) is ready")
            Text("\(mac) has \(state.update?.current ?? "an older one") and installs it when it restarts.").font(.footnote).foregroundStyle(.secondary)
        }
        Button("Restart and update…") {
            // Who works now, not when Settings opened.
            Task { await connection.loadUpdate(); state.confirming = state.update?.ready == nil ? nil : state.update }
        }
        .disabled(!live)
        .accessibilityIdentifier("update-install")
    }
}

/// What the sections above ask and say, and their loading, for the whole Settings list. Hung on one of the sections
/// they did nothing while that one was still below the edge: in the iPad's short sheet, Restart and update… was dead.
struct MacSettingsAsks: ViewModifier {
    let connection: Connection?

    private var state: MacSettingsState? { connection?.macSettingsState }
    private var mac: String { connection?.machine.name ?? "" }
    private var live: Bool { connection?.state == .connected && (connection?.macSettingsLevel ?? 0) >= 1 }

    func body(content: Content) -> some View {
        content
            .task(id: "\(connection?.machine.id ?? "") \(live)") { if live, let connection { await connection.loadMacSettings(); await connection.loadUpdate() } }
            .alert("That didn’t work", isPresented: Binding(get: { state?.error != nil }, set: { if !$0 { state?.error = nil } })) {
                Button("OK") {}
            } message: { Text(state?.error ?? "") }
            .alert("Restart Superagent on \(mac)?", isPresented: Binding(get: { state?.confirming != nil }, set: { if !$0 { state?.confirming = nil } }), presenting: state?.confirming) { u in
                Button("Restart and update") { install(u) }
                Button("Cancel", role: .cancel) {}
            } message: { u in Text(u.warning(mac: mac, device: thisDevice)) }
            .onDisappear { state?.confirming = nil; state?.error = nil }
    }

    private func install(_ u: WireUpdate) {
        guard let connection, let v = u.ready else { return }
        Task {
            do { try await connection.installUpdate(v); Haptics.success() }
            catch { state?.error = error.plainWords; await connection.loadUpdate() }
        }
    }
}

/// Keep working with the lid closed, the battery level that ends it, and the limits of a busy Mac.
struct PowerLimitsView: View {
    let connection: Connection
    @State private var error: String?
    @State private var askOff = false
    @State private var busy = false

    private var state: MacSettingsState { connection.macSettingsState }

    var body: some View {
        List {
            if let a = state.awake, a.hasLid { lid(a) }
            if let l = state.limits { limits(l) }
            if state.awake == nil && state.limits == nil {
                Section { HStack { Spacer(); if connection.state == .connected { ProgressView() } else { Text("Not connected to the Mac.").foregroundStyle(.secondary) }; Spacer() } }
                    .listRowBackground(Color.clear)
            }
        }
        .disabled(busy || connection.state != .connected)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Power and limits")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: connection.state == .connected) { await connection.loadMacSettings() }
        .refreshable { await connection.loadMacSettings() }
        .alert("That didn’t work", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
        .alert("Let the Mac sleep when it is closed?", isPresented: $askOff) {
            Button("Turn off", role: .destructive) { change { try await connection.setAwake(["on": .bool(false)]) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("If its lid is closed now, it sleeps, and \(thisDevice) can't reach it until somebody opens it. Turning this on again needs the Mac's password, at the Mac.")
        }
    }

    private func change(_ work: @escaping () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await work(); Haptics.tap() } catch { self.error = error.plainWords; await connection.loadMacSettings() }
        }
    }

    private func lid(_ a: WireAwake) -> some View {
        Section {
            Toggle("Keep working with the lid closed", isOn: Binding(get: { a.on }, set: { on in
                if on { change { try await connection.setAwake(["on": .bool(true)]) } } else { askOff = true }
            }))
            .disabled(a.needsMac)
            .accessibilityIdentifier("lid-awake")
            if a.on {
                Picker("Sleep when the battery is low", selection: Binding(get: { a.floor }, set: { n in change { try await connection.setAwake(["floor": .number(Double(n))]) } })) {
                    ForEach(a.floors, id: \.self) { Text($0 == 0 ? "Never" : "Under \($0)%").tag($0) }
                }
                .accessibilityIdentifier("battery-floor")
            }
        } header: {
            Text("Power")
        } footer: {
            Text(a.needsMac ? "Turn this on at the Mac: Settings → General → Power. macOS asks for its password there."
                 : a.on ? "Agents carry on with the lid closed. On battery, under this level a closed Mac sleeps."
                 : "Agents carry on with the lid closed.")
        }
        .listRowBackground(Theme.card)
    }

    private func limits(_ l: WireLimits) -> some View {
        Section {
            Toggle("Hold back agents when the Mac is busy", isOn: Binding(get: { l.holdBack }, set: { on in change { try await connection.setLimits(["holdBack": .bool(on)]) } }))
                .accessibilityIdentifier("hold-back")
            Picker("Most agents working at once", selection: Binding(get: { l.maxAgents }, set: { v in change { try await connection.setLimits(["maxAgents": v.json]) } })) {
                ForEach(numbers(l.maxAgentChoices, l.maxAgents), id: \.self) { Text("\($0)").tag(WireLimit.count($0)) }
                Text("No limit").tag(WireLimit.none)
            }
            .accessibilityIdentifier("max-agents")
            Picker("Heavy jobs at once", selection: Binding(get: { l.slots }, set: { v in change { try await connection.setLimits(["slots": v.json]) } })) {
                Text("Automatic (\(l.autoSlots))").tag(WireLimit.auto)
                ForEach(numbers(l.slotChoices, l.slots), id: \.self) { Text("\($0)").tag(WireLimit.count($0)) }
                Text("No limit").tag(WireLimit.none)
            }
        } header: {
            Text("Busy Mac")
        } footer: {
            Text("Heavy jobs are builds, test suites and installs. The rest wait their turn.")
        }
        .listRowBackground(Theme.card)
    }

    /// The Mac's choices, and what is set now when it is none of them.
    private func numbers(_ choices: [Int], _ now: WireLimit) -> [Int] {
        if case let .count(n) = now, !choices.contains(n) { return (choices + [n]).sorted() }
        return choices
    }
}

/// Which account comes first: smart or by hand, each agent's own order, and the one line used when one runs out.
struct AccountsOrderView: View {
    let connection: Connection
    @State private var error: String?
    private static let agents = [("claude", "Claude"), ("codex", "Codex"), ("antigravity", "Antigravity")]
    private var order: WireAccountsOrder? { connection.macSettingsState.order }

    var body: some View {
        List {
            if let o = order { content(o) }
            else if let error { Text(error).foregroundStyle(.secondary).listRowBackground(Theme.card) }
            else { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear) }
        }
        // The handles are always there: arranging is all this screen is for.
        .environment(\.editMode, .constant(.active))
        .disabled(connection.state != .connected)
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Account order")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: connection.state == .connected) { await load() }
        .alert("That didn’t work", isPresented: Binding(get: { error != nil && order != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func load() async {
        do { try await connection.loadAccountsOrder(); error = nil } catch { if order == nil { self.error = error.plainWords } }
    }

    private func change(_ params: [String: JSONValue]) {
        Task { do { try await connection.setAccountsOrder(params); Haptics.tap() } catch { self.error = error.plainWords; await load() } }
    }

    @ViewBuilder
    private func content(_ o: WireAccountsOrder) -> some View {
        Section {
            Picker("Which account comes first", selection: Binding(get: { o.order }, set: { v in
                connection.macSettingsState.order?.order = v
                change(["order": .string(v)])
            })) {
                Text("Smart").tag("smart")
                Text("Manual order").tag("manual")
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            .accessibilityIdentifier("account-order-mode")
        } footer: {
            Text(o.order == "smart" ? "Smart uses the account with the most allowance left. Your order below decides ties."
                 : "Accounts are used in your order below, top first.")
        }
        ForEach(Self.agents, id: \.0) { id, name in
            let list = o.places(id)
            if list.count > 1 {
                Section {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                        HStack {
                            row(a)
                            Spacer()
                            if i == 0 {
                                Text("Default").superFont(12).foregroundStyle(Theme.textSecondary)
                            } else {
                                Button("Make default") { change(["provider": .string(id), "ids": .ids([a.id] + list.map(\.id).filter { $0 != a.id })]) }
                                    .buttonStyle(.borderless).superFont(13)
                                    .accessibilityLabel("Make \(a.name) the default")
                            }
                        }
                    }
                    .onMove { from, to in
                        var ids = list.map(\.id)
                        ids.move(fromOffsets: from, toOffset: to)
                        connection.macSettingsState.order?.accounts[id] = ids
                        change(["provider": .string(id), "ids": .ids(ids)])
                    }
                } header: { Text(name) } footer: { Text("New \(name) chats start on the default.") }
                .listRowBackground(Theme.card)
            }
        }
        if o.line.count > 1 {
            Section {
                ForEach(Array(o.line.enumerated()), id: \.element.id) { i, a in
                    HStack(spacing: 10) {
                        Text("\(i + 1)").superFont(13).monospacedDigit().foregroundStyle(Theme.textTertiary).frame(minWidth: 18, alignment: .trailing)
                        ProviderMark(provider: a.provider, size: 14)
                        row(a)
                    }
                }
                .onMove { from, to in
                    connection.macSettingsState.order?.line.move(fromOffsets: from, toOffset: to)
                    change(["line": .ids(connection.macSettingsState.order?.line.map(\.id) ?? [])])
                }
                if o.custom { Button("Back to each agent in turn") { change(["line": .array([])]) } }
            } header: { Text("When one runs out") } footer: {
                Text("The chat moves to the next account in this line, whichever agent it belongs to, and carries on.\(o.custom ? "" : " Now: each agent's accounts in turn.")")
            }
            .listRowBackground(Theme.card)
        }
    }

    private func row(_ a: WireAccountsOrder.Place) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(a.name).superFont(15).lineLimit(1)
            if a.needsAuth { Text("Needs sign-in").superFont(12).foregroundStyle(Theme.danger) }
        }
    }
}

extension JSONValue {
    static func ids(_ v: [String]) -> JSONValue { .array(v.map { .string($0) }) }
}

/// What the agents on the Mac are connected to. Status only: connecting is done on the Mac.
struct ConnectionsView: View {
    let connection: Connection
    @State private var found: WireConnections?
    @State private var error: String?
    private static let groups = [("mac", "This Mac"), ("claude", "claude.ai connectors"), ("cloud", "Cloud tools")]

    var body: some View {
        List {
            if let found {
                ForEach(Self.groups, id: \.0) { id, title in
                    let items = found.items.filter { $0.group == id }
                    if !items.isEmpty {
                        Section(title) { ForEach(items) { row($0) } }.listRowBackground(Theme.card)
                    }
                }
                if found.checking {
                    HStack(spacing: 10) { ProgressView(); Text("Asking the others…").foregroundStyle(.secondary) }.listRowBackground(Color.clear)
                }
                Section {} footer: { Text("Connect, sign in and disconnect on the Mac: Settings → Connections, and Settings → Agents for claude.ai.") }
            } else if let error {
                Text(error).foregroundStyle(.secondary).listRowBackground(Theme.card)
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Connections")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: connection.state == .connected) { await load(again: false) }
        .refreshable { await load(again: true) }
    }

    private func load(again: Bool) async {
        do {
            var r = try await connection.connections(again: again)
            found = r
            error = nil
            while r.checking {
                try await Task.sleep(for: .seconds(2))
                r = try await connection.connections()
                found = r
            }
        } catch is CancellationError {} catch { if found == nil { self.error = error.plainWords } }
    }

    private func row(_ c: WireConnections.Item) -> some View {
        let (words, tint): (String, Color) = switch c.status {
        case "connected": ("Connected", Theme.working)
        case "sign-in": ("Needs sign-in", Theme.needsYou)
        case "missing": ("Not installed", Theme.textTertiary)
        case "off": ("Not connected", Theme.textTertiary)
        default: ("Problem", Theme.danger)
        }
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.name)
                if let d = c.detail { Text(d).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
            }
            Spacer()
            Circle().fill(tint).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(words).font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
