import SwiftUI

/// Package D's sheets, over whatever is open: a menu asks for them (`connection.panelsState`).
struct PanelsLayer: ViewModifier {
    let connection: Connection
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        @Bindable var state = connection.panelsState
        content.sheet(item: $state.pickingSim) { SimulatorPicker(connection: connection, chatId: $0.id) }
            // Which projects have a Builds page, known before a menu opens.
            .task(id: scenePhase == .active && connection.state == .connected && connection.buildsLevel >= 1) {
                if scenePhase == .active, connection.state == .connected { await connection.followBuildsProjects() }
            }
    }
}

/// An open chat's own line from package D: a simulator for it, when it has none.
struct PanelsChatEntries: View {
    let connection: Connection
    let chat: WireChat

    var body: some View {
        if connection.panelsLevel >= 1, connection.simulators[chat.id]?.open != true {
            Button { connection.panelsState.pickingSim = SimPick(id: chat.id) } label: {
                Label("Start a simulator…", systemImage: "iphone")
            }
            .disabled(connection.state != .connected)
        }
    }
}

/// The Mac's simulators, one to turn on for this conversation. It closes by itself once the device is there.
struct SimulatorPicker: View {
    let connection: Connection
    let chatId: String
    @Environment(\.dismiss) private var dismiss
    @State private var list: WireSimDevices?
    @State private var asked: String?
    @State private var error: String?

    private var starting: String? { asked ?? list?.starting }

    var body: some View {
        NavigationStack {
            List {
                if let list {
                    if list.devices.isEmpty {
                        Text("This Mac has no simulators. Xcode adds them.").foregroundStyle(Theme.textSecondary).listRowBackground(Theme.card)
                    } else {
                        Section {
                            ForEach(sorted(list.devices)) { row($0) }
                        } footer: {
                            Text(starting == nil ? "It opens here and on the Mac, for this conversation and its agent." : "Turning it on can take a minute. You can close this; it opens in the chat.")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .overlay {
                if list == nil {
                    if let error {
                        ContentUnavailableView {
                            Label("Couldn’t ask the Mac", systemImage: "exclamationmark.triangle")
                        } description: { Text(error) } actions: { Button("Try again") { self.error = nil; Task { await load() } } }
                    } else { ProgressView() }
                }
            }
            .navigationTitle("Start a simulator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .alert("Couldn’t start it", isPresented: Binding(get: { error != nil && list != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
        }
        .presentationDetents([.medium, .large])
        .task {
            while !Task.isCancelled {
                await load()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        .onChange(of: connection.simulators[chatId]?.open == true) { _, there in if there { Haptics.success(); dismiss() } }
    }

    /// Yours and the ones free to take first.
    private func sorted(_ d: [WireSimDevices.Device]) -> [WireSimDevices.Device] {
        d.enumerated().sorted { a, b in
            func rank(_ x: WireSimDevices.Device) -> Int { x.mine ? 0 : x.busy ? 3 : x.on ? 1 : 2 }
            return (rank(a.element), a.offset) < (rank(b.element), b.offset)
        }.map(\.element)
    }

    private func row(_ d: WireSimDevices.Device) -> some View {
        Button { start(d) } label: {
            HStack(spacing: 12) {
                Image(systemName: d.name.contains("iPad") ? "ipad" : "iphone").superFont(18).foregroundStyle(Theme.textSecondary).frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name).superFont(15.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                    Text(d.busy ? "Another conversation is using it" : d.on ? "\(d.system) · on" : d.system)
                        .superFont(13).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 8)
                if starting == d.udid { ProgressView().accessibilityLabel("Turning on") }
            }
            .contentShape(Rectangle())
            .opacity(d.busy ? 0.55 : 1)
        }
        .disabled(d.busy || starting != nil)
        .listRowBackground(Theme.card)
        .accessibilityIdentifier("sim-device")
    }

    private func start(_ d: WireSimDevices.Device) {
        asked = d.udid
        connection.panelsState.simWanted = chatId
        Task {
            do { try await connection.startSim(chatId: chatId, udid: d.udid); Haptics.tap() }
            catch { self.error = error.localizedDescription; asked = nil; connection.panelsState.simWanted = nil }
        }
    }

    private func load() async {
        do {
            let r = try await connection.simDevices(chatId: chatId)
            guard !Task.isCancelled else { return }
            list = r
            // Asked for, and no longer on its way: it did not turn on.
            if asked != nil, r.starting == nil, let f = r.failed { asked = nil; connection.panelsState.simWanted = nil; error = f }
        } catch { if list == nil, !(error is CancellationError) { self.error = error.localizedDescription } }
    }
}
