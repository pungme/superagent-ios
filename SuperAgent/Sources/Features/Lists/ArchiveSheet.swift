import SwiftUI

/// What was archived in this workspace: projects, then chats, newest first. Opened to read, or put back in the list.
struct ArchiveSheet: View {
    let connection: Connection
    let open: (WireChat) -> Void
    @Environment(\.dismiss) private var dismiss

    private var when: [String: Double] {
        let a = connection.listsState.archive
        return Dictionary((a?.chats.map { ($0.id, $0.archivedAt) } ?? []) + (a?.projects.map { ($0.id, $0.archivedAt) } ?? []), uniquingKeysWith: { x, _ in x })
    }

    var body: some View {
        let when = when
        let projects = connection.archivedProjects.sorted { (when[$0.id] ?? 0) > (when[$1.id] ?? 0) }
        let chats = connection.archivedChats.sorted { (when[$0.id] ?? $0.updatedAt) > (when[$1.id] ?? $1.updatedAt) }
        NavigationStack {
            List {
                if !projects.isEmpty {
                    Section {
                        ForEach(projects) { ws in
                            row(glyph: AnyView(ProjectGlyph(connection: connection, workspace: ws)), title: ws.name,
                                detail: detail(ws, when[ws.id]), canRestore: connection.listsLevel >= 1) { connection.archive(ws, false, quiet: true) }
                        }
                    } header: { SmallCapsHeader(title: "Projects") }
                }
                if !chats.isEmpty {
                    Section {
                        ForEach(chats) { chat in
                            row(glyph: AnyView(SearchHitGlyph(connection: connection, workspaceId: chat.workspaceId)), title: chat.displayTitle,
                                detail: detail(chat, when[chat.id]), canRestore: true) { connection.archive(chat, false, quiet: true) }
                                .onTapGesture { dismiss(); open(chat) }
                                .accessibilityAction(named: "Open") { dismiss(); open(chat) }
                        }
                    } header: { SmallCapsHeader(title: "Chats") }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .overlay {
                if projects.isEmpty, chats.isEmpty {
                    ContentUnavailableView("Nothing archived", systemImage: "archivebox",
                                           description: Text("Archive a chat or a project from its menu. It leaves the lists and keeps everything."))
                }
            }
            .animation(AppMotion.animation(.navigation), value: projects.count + chats.count)
            .navigationTitle("Archive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await connection.loadArchive() }
            .alert("That didn’t work", isPresented: Binding(get: { connection.listsState.error != nil }, set: { if !$0 { connection.listsState.error = nil } })) {
                Button("OK") {}
            } message: { Text(connection.listsState.error ?? "") }
        }
    }

    private func row(glyph: AnyView, title: String, detail: String, canRestore: Bool, restore: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            glyph
            VStack(alignment: .leading, spacing: 2) {
                Text(title).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                Text(detail).superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(2)
            }
            Spacer(minLength: 8)
            if canRestore {
                Button("Unarchive", action: restore)
                    .superFont(13, weight: .semibold).foregroundStyle(Theme.textPrimary)
                    .padding(.horizontal, 12).frame(minHeight: 32)
                    .background(Theme.hover, in: Capsule())
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Unarchive \(title)")
            }
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .listRowBackground(Theme.card)
    }

    private func since(_ at: Double?) -> String {
        at.map { "Archived " + Date(timeIntervalSince1970: $0 / 1000).formatted(.relative(presentation: .named)) } ?? "Archived"
    }

    private func detail(_ ws: WireWorkspace, _ at: Double?) -> String {
        if connection.listsLevel < 1 { return "Archived. Bring it back on the Mac." }
        let n = connection.listsState.archive?.projects.first { $0.id == ws.id }?.chats ?? 0
        return since(at) + (n > 0 ? " · \(ListsWords.count(n, "chat"))" : "")
    }

    private func detail(_ chat: WireChat, _ at: Double?) -> String {
        [connection.projectNames[chat.workspaceId], since(at)].compactMap { $0 }.joined(separator: " · ")
    }
}
