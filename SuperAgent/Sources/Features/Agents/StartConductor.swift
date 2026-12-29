import SwiftUI

/// Package A's sheets that a menu asks for, over the whole app.
struct AgentsLayer: ViewModifier {
    let connection: Connection
    /// Put a conversation on screen.
    let open: (WireChat) -> Void

    func body(content: Content) -> some View {
        @Bindable var state = connection.agentsState
        content.sheet(item: $state.starting) { ws in
            StartConductorSheet(connection: connection, workspace: ws, open: open)
                .presentationDetents([.medium, .large])
        }
    }
}

/// Starting a Conductor, as the Mac's own window asks it: clean, or with the project's chats as its first agents.
struct StartConductorSheet: View {
    let connection: Connection
    let workspace: WireWorkspace
    let open: (WireChat) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chats: [WireLooseChat]?
    @State private var busy = false
    @State private var failed: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Start a Conductor for \(workspace.name)").superFont(19, weight: .semibold)
                Text("One chat for this project. It starts an agent for each piece of work, sends your follow-ups to the right one and asks when it is not sure.")
                    .superFont(14).foregroundStyle(Theme.textSecondary).padding(.bottom, 6)
                choice("Start clean", "It starts with no agents. Your chats stay as they are.", id: "start-clean") { start([]) }
                if let chats, !chats.isEmpty {
                    choice(chats.count == 1 ? "Connect the existing chat" : "Connect the \(chats.count) existing chats",
                           "They become the Conductor’s agents, and it gets a record of each.", id: "start-adopt") { start(chats.map(\.chatId)) }
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(chats.prefix(4)) { c in Text(c.title).superFont(13).foregroundStyle(Theme.textTertiary).lineLimit(1) }
                        if chats.count > 4 { Text("and \(chats.count - 4) more").superFont(13).foregroundStyle(Theme.textTertiary) }
                    }
                    .padding(.horizontal, 16)
                }
                if let failed { Text(failed).superFont(13).foregroundStyle(Theme.danger) }
                Button("Cancel") { dismiss() }.superFont(15).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(20)
        }
        .background(Theme.content)
        .disabled(busy)
        .task { chats = (try? await connection.connectableChats(workspaceId: workspace.id)) ?? [] }
    }

    private func choice(_ title: String, _ sub: String, id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).superFont(16, weight: .semibold).foregroundStyle(Theme.textPrimary)
                Text(sub).superFont(13).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func start(_ adopt: [String]) {
        busy = true
        Haptics.tap()
        Task {
            do {
                try await connection.conductorEnable(workspaceId: workspace.id, adopt: adopt)
                dismiss()
                if let main = connection.visibleChats.first(where: { $0.workspaceId == workspace.id && $0.isConductorMain }) { open(main) }
            } catch { failed = error.localizedDescription }
            busy = false
        }
    }
}

/// The project's chats that are not the Conductor's yet: tap one and it becomes an agent.
struct ConnectChatsSheet: View {
    let connection: Connection
    let workspaceId: String
    var changed: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var chats: [WireLooseChat]?
    @State private var connected: Set<String> = []
    @State private var busy: Set<String> = []
    @State private var failed: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let chats {
                        ForEach(chats) { c in
                            HStack(spacing: 10) {
                                Text(c.title).superFont(15).lineLimit(2)
                                Spacer(minLength: 8)
                                if connected.contains(c.chatId) {
                                    Label("Connected", systemImage: "checkmark").superFont(13, weight: .medium).foregroundStyle(Theme.textSecondary)
                                } else {
                                    Button("Connect") { connect(c) }.superFont(14, weight: .semibold).buttonStyle(.borderless)
                                        .disabled(busy.contains(c.chatId)).accessibilityIdentifier("connect-\(c.chatId)")
                                }
                            }
                            .frame(minHeight: 34)
                        }
                        if chats.isEmpty { Text("Every chat of this project is connected already.").superFont(14).foregroundStyle(Theme.textSecondary) }
                    } else if failed == nil { ProgressView().frame(maxWidth: .infinity) }
                } footer: {
                    Text(failed ?? "A connected chat keeps everything in it. The Conductor sees where it stands and can send it work.")
                }
            }
            .navigationTitle("Connect chats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            do { chats = try await connection.connectableChats(workspaceId: workspaceId) } catch { failed = error.localizedDescription }
        }
    }

    private func connect(_ c: WireLooseChat) {
        busy.insert(c.chatId)
        Haptics.tap()
        Task {
            do {
                try await connection.conductorSession(workspaceId: workspaceId, chatId: c.chatId, action: "connect")
                withAnimation { _ = connected.insert(c.chatId) }
                failed = nil
                changed()
            } catch { failed = error.localizedDescription }
            busy.remove(c.chatId)
        }
    }
}

/// "main is 5 commits behind origin." with Pull, over the agents.
struct MainBehindBar: View {
    let connection: Connection
    let workspaceId: String
    let behind: WireMainBehind
    var changed: () async -> Void = {}
    @State private var pulling = false
    @State private var failed: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle").superFont(13).foregroundStyle(Theme.textSecondary)
                Text(behind.words).superFont(13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button(action: pull) {
                    Text(pulling ? "Pulling…" : "Pull").superFont(13, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 12).frame(minHeight: 34).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(pulling).accessibilityIdentifier("conductor-pull")
            }
            if let failed {
                Text(failed).superFont(12.5).foregroundStyle(CD.problemsText).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 8).padding(.trailing, 10).accessibilityIdentifier("conductor-pull-failed")
            }
        }
        .padding(.leading, 12).padding(.trailing, 2)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conductor-main-behind")
    }

    private func pull() {
        pulling = true
        Haptics.tap()
        Task {
            do { try await connection.pullMain(workspaceId: workspaceId); failed = nil; Haptics.success() }
            catch { failed = error.localizedDescription }
            await changed()
            pulling = false
        }
    }
}
