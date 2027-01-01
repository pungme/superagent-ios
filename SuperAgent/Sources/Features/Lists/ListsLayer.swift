import SwiftUI

/// Package C's sheets, questions and notes, over whatever is open: a menu asks for them (`connection.listsState`).
struct ListsLayer: ViewModifier {
    let connection: Connection
    /// Put a conversation on screen.
    let open: (WireChat) -> Void

    func body(content: Content) -> some View {
        @Bindable var state = connection.listsState
        content
            .sheet(item: $state.sheet) { sheet in
                switch sheet {
                case .archive: ArchiveSheet(connection: connection, open: open)
                case let .changes(chatId): ChangesSheet(connection: connection, chatId: chatId, open: open)
                case .arrange: ArrangeSheet(connection: connection)
                case let .branch(ws, name): NavigationStack { BranchLossView(connection: connection, workspaceId: ws, branch: name) }
                case let .removeConductor(p): RemoveConductorSheet(preview: p) { await remove(p) }
                case .shortcuts: ShortcutsSheet()
                }
            }
            .alert("Clear “\(state.clearing?.displayTitle ?? "")”?", isPresented: Binding(get: { state.clearing != nil }, set: { if !$0 { state.clearing = nil } }), presenting: state.clearing) { chat in
                Button("Clear", role: .destructive) { clear(chat) }
                Button("Cancel", role: .cancel) {}
            } message: { chat in
                Text("Every message in it is deleted, here and on the Mac, and can't be brought back. \(chat.live ? "Its agent stops. " : "")The chat and its files stay.")
            }
            // Not while a sheet is up: the archive says it itself.
            .alert("That didn’t work", isPresented: Binding(get: { state.error != nil && state.sheet == nil }, set: { if !$0 { state.error = nil } })) {
                Button("OK") {}
            } message: { Text(state.error ?? "") }
            .overlay(alignment: .bottom) {
                if let n = state.note {
                    note(n).transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: n.at) {
                            try? await Task.sleep(for: .seconds(n.undo == nil ? 3 : 6))
                            if !Task.isCancelled, state.note == n { state.note = nil }
                        }
                }
            }
            .animation(AppMotion.animation(.navigation), value: state.note)
            #if DEBUG
            // `-listsSheet archive|arrange|shortcuts|changes:<chat>|branch:<project>:<branch>`: open on it, to look at.
            .task(id: connection.machine.id) {
                guard let want = UserDefaults.standard.string(forKey: "listsSheet") else { return }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                let p = want.split(separator: ":").map(String.init)
                switch p[0] {
                case "archive": state.sheet = .archive
                case "arrange": state.sheet = .arrange
                case "shortcuts": state.sheet = .shortcuts
                case "changes" where p.count == 2: state.sheet = .changes(chatId: p[1])
                case "branch" where p.count == 3: state.sheet = .branch(workspaceId: p[1], name: p[2])
                default: break
                }
            }
            #endif
    }

    private func note(_ n: ListsNote) -> some View {
        HStack(spacing: 14) {
            Text(n.text).superFont(14, weight: .medium).lineLimit(2)
            if let u = n.undo {
                Button("Undo") { connection.undo(u) }.superFont(14, weight: .semibold).accessibilityIdentifier("lists-undo")
            }
        }
        .foregroundStyle(Theme.accentFg)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.accent, in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .padding(.horizontal, 20).padding(.bottom, 64)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lists-note")
    }

    private func clear(_ chat: WireChat) {
        Task {
            do { try await connection.clearChat(chat.id); Haptics.tap() }
            catch { connection.listsState.error = error.localizedDescription }
        }
    }

    private func remove(_ p: WireRemovePreview) async -> String? {
        do {
            try await connection.conductorRemove(workspaceId: p.workspaceId)
            connection.listsState.note = ListsNote(text: ConductorRemove.words(name: p.name, agents: p.agents, running: p.running.count).done,
                                                   undo: .conductor(p.workspaceId))
            return nil
        } catch { return error.localizedDescription }
    }
}
