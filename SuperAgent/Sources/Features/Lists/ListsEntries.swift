import SwiftUI

/// A conversation's lines from package C, in every menu it has: its changes, unread, clear, archive. In an open chat's ⋯
/// and in the lists (`inList`). What a line needs to show or ask goes over the whole app (ListsLayer).
struct ListsChatEntries: View {
    let connection: Connection
    let chat: WireChat
    /// In the lists: marking the chat on screen unread would be undone by looking at it.
    var inList = false

    var body: some View {
        // The one this menu was opened on may be a snapshot; its archive mark must be the current one.
        let now = connection.chats.first { $0.id == chat.id } ?? chat
        if connection.listsLevel >= 1, now.conductor == nil {
            if now.hasOwnCopy {
                Button { connection.listsState.sheet = .changes(chatId: now.id) } label: { Label("Changes…", systemImage: "plus.forwardslash.minus") }
            }
            if inList, !connection.unread.isUnread(now) {
                Button { connection.unread.markUnread(now) } label: { Label("Mark as unread", systemImage: "message.badge") }
            }
            Button { connection.listsState.clearing = now } label: { Label("Clear chat…", systemImage: "eraser") }
        }
        if connection.canArchive(now) {
            Button { connection.archive(now, !now.isArchived) } label: {
                Label(now.isArchived ? "Unarchive" : "Archive", systemImage: now.isArchived ? "tray.and.arrow.up" : "archivebox")
            }
        }
    }
}

extension Connection {
    /// From a menu: done, said with Undo, or the reason why not.
    func archive(_ chat: WireChat, _ on: Bool, quiet: Bool = false) {
        Task {
            do {
                try await setArchived(chatId: chat.id, on)
                Haptics.tap()
                if !quiet { listsState.note = ListsNote(text: on ? "Archived “\(chat.displayTitle)”" : "“\(chat.displayTitle)” is back in the list", undo: on ? .chat(chat.id) : nil) }
            } catch { listsState.error = error.localizedDescription }
        }
    }

    func archive(_ ws: WireWorkspace, _ on: Bool, quiet: Bool = false) {
        Task {
            do {
                try await setArchived(projectId: ws.id, on)
                Haptics.tap()
                if !quiet { listsState.note = ListsNote(text: on ? "Archived \(ws.name)" : "\(ws.name) is back in the list", undo: on ? .project(ws.id) : nil) }
            } catch { listsState.error = error.localizedDescription }
        }
    }

    func undo(_ u: ListsNote.Undo) {
        listsState.note = nil
        Task {
            do {
                switch u {
                case let .chat(id): try await setArchived(chatId: id, false)
                case let .project(id): try await setArchived(projectId: id, false)
                case let .conductor(id):
                    if try await !conductorRestore(workspaceId: id) { listsState.error = "The Conductor can no longer be put back. Start a new one from the project." }
                }
            } catch { listsState.error = error.localizedDescription }
        }
    }

    /// ⌘K's actions.
    func act(_ a: PaletteAct) {
        switch a {
        case let .stop(chat):
            Task { do { try await interrupt(chatId: chat.id) } catch { listsState.error = error.localizedDescription } }
        case let .archiveChat(chat): archive(chat, true)
        case let .archiveProject(ws): archive(ws, true)
        case let .startConductor(ws) where agentsLevel >= 1: agentsState.starting = ws
        case let .startConductor(ws):
            Task {
                do {
                    try await conductorEnable(workspaceId: ws.id)
                    listsState.note = ListsNote(text: "Conductor started on \(ws.name)")
                } catch { listsState.error = error.localizedDescription }
            }
        case let .removeConductor(ws):
            Task {
                do { listsState.sheet = .removeConductor(try await conductorRemovePreview(workspaceId: ws.id)) }
                catch { listsState.error = error.localizedDescription }
            }
        }
    }
}

/// The last lines of the list: the order of projects, and what was archived.
struct ListsFootRows: View {
    let connection: Connection

    var body: some View {
        let n = connection.archivedProjects.count + connection.archivedChats.count
        if connection.listsLevel >= 1 {
            line("Arrange projects", "arrow.up.arrow.down") { connection.listsState.sheet = .arrange }
                .accessibilityIdentifier("lists-arrange")
        }
        // From an older Mac too, once something is archived there: it left the lists here.
        if connection.listsLevel >= 1 || n > 0 {
            line(n > 0 ? "Archive (\(n))" : "Archive", "archivebox") { connection.listsState.sheet = .archive }
                .accessibilityIdentifier("lists-archive")
        }
    }

    private func line(_ title: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(title, systemImage: icon).superFont(13.5).foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
    }
}
