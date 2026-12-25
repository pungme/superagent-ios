import SwiftUI

/// The Chat app's list, as on the desktop (DesktopChat.tsx): "+ New chat" on
/// top, then the conversations newest first — title, when it last moved, and
/// what was last said. Tap one to open it; swipe to rename or delete.
struct ChatsListView: View {
    let connection: Connection
    let workspace: WireWorkspace
    let open: (WireChat) -> Void

    @State private var creating = false
    @State private var renaming: WireChat?
    @State private var newTitle = ""
    @State private var deleting: WireChat?
    @State private var error: String?
    /// The system keeps a column at the right for itself (an iPhone Duo's status column).
    @State private var besideColumn = false

    private var chats: [WireChat] {
        connection.chats.filter { $0.workspaceId == workspace.id }.sorted {
            $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned
        }
    }

    /// Pinning used to only mean "sorts first" — a chat already near the top
    /// changed by nothing but a small glyph, which read as pinning having done
    /// nothing at all. A real section makes it visible.
    private var pinnedChats: [WireChat] { chats.filter(\.isPinned) }
    private var unpinnedChats: [WireChat] { chats.filter { !$0.isPinned } }

    /// "New chat" has an icon before its words; the titles below line up with the words.
    private static let iconWidth: CGFloat = 22
    private static let iconGap: CGFloat = 8
    private static let titleIndent = iconWidth + iconGap

    /// What was last said, in plain words: no Markdown marks. Nothing to say, no line.
    static func previewText(_ preview: String?) -> String? {
        guard let preview else { return nil }
        let plain = PlainText.of(preview)
        if !plain.isEmpty { return plain }
        // All of it was one code block, which PlainText drops: its own words, then, without the fences.
        let unfenced = PlainText.of(preview.replacingOccurrences(of: #"```[^\n`]*"#, with: " ", options: .regularExpression))
        return unfenced.isEmpty ? nil : unfenced
    }

    /// One conversation. Named rather than inline: this body was 296ms to
    /// type-check, and that limit is a time limit, so a slower machine gives up
    /// where this one does not — which is how it reached Xcode Cloud as errors
    /// in other files entirely.
    @ViewBuilder
    private func chatRow(_ chat: WireChat) -> some View {
        Button { open(chat) } label: {
            // No icon: every chat here is of the one project, so all rows would show the same.
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(chat.title ?? "New chat")
                        .superFont(14.5, weight: .medium)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if chat.isPinned { Image(systemName: "pin.fill").superFont(10).foregroundStyle(Theme.textTertiary) }
                    if chat.live { ProgressView().controlSize(.mini) }
                    UnreadDot(on: connection.unread.isUnread(chat))
                    Spacer()
                    Text(Date(timeIntervalSince1970: chat.updatedAt / 1000), format: .relative(presentation: .named))
                        .superFont(11)
                        .foregroundStyle(Theme.textTertiary)
                }
                if let p = Self.previewText(chat.preview) {
                    Text(p)
                        .superFont(12.5)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(2)
                }
            }
            .padding(.leading, Self.titleIndent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        // Beside a Duo's side column the list's own right margin is 0, and the time touched the edge.
        .listRowInsets(.trailing, besideColumn ? 16 : nil)
        .listRowBackground(Theme.card)
        .contextMenu {
            Button { duplicate(chat) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Button { togglePin(chat) } label: {
                Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
            }
            Button(role: .destructive) { deleting = chat } label: { Label("Delete", systemImage: "trash") }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deleting = chat } label: { Label("Delete", systemImage: "trash") }
            Button { newTitle = chat.title ?? ""; renaming = chat } label: { Label("Rename", systemImage: "pencil") }
                .tint(Theme.textSecondary)
        }
    }

    var body: some View {
        List {
            Button { newChat() } label: {
                // The titles under it start where its words do. Ink, not
                // grey — grey read as switched off.
                HStack(spacing: Self.iconGap) {
                    Image(systemName: "square.and.pencil").superFont(14).foregroundStyle(Theme.textSecondary)
                        .frame(width: Self.iconWidth)
                    Text("New chat").superFont(14.5, weight: .medium).foregroundStyle(Theme.textPrimary)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.hoverPlain)
            .disabled(creating || connection.state != .connected)
            .listRowBackground(Theme.card)

            if chats.isEmpty {
                Text("No conversations yet.").superFont(13).foregroundStyle(Theme.textTertiary)
                    .listRowBackground(Theme.card)
            }
            if !pinnedChats.isEmpty {
                Section {
                    ForEach(pinnedChats) { chat in chatRow(chat) }
                } header: { SmallCapsHeader(title: "Pinned") }
            }
            if !unpinnedChats.isEmpty {
                // With nothing pinned there is one list, and it starts right
                // under "New chat": an untitled section left an empty band
                // between the two.
                if pinnedChats.isEmpty {
                    ForEach(unpinnedChats) { chat in chatRow(chat) }
                } else {
                    Section {
                        ForEach(unpinnedChats) { chat in chatRow(chat) }
                    } header: { SmallCapsHeader(title: "Chats") }
                }
            }
        }
        .listStyle(.plain)
        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.trailing > 24 } action: { besideColumn = $0 }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .navigationTitle("Chats")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { PanelTitle(title: "Chats", subtitle: connection.machine.name) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { newChat() } label: { Label("New chat", systemImage: "square.and.pencil") }
                    .disabled(creating || connection.state != .connected)
                    .accessibilityLabel("New chat")
            }
        }
        .alert("Rename conversation", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let chat = renaming, !newTitle.trimmingCharacters(in: .whitespaces).isEmpty {
                    Task { do { try await connection.renameChat(chatId: chat.id, title: newTitle) } catch { self.error = error.localizedDescription } }
                }
                renaming = nil
            }
        }
        // An alert, not a confirmationDialog: on iOS 26 the dialog renders as a
        // floating card pinned to the row, which reads as something unfamiliar
        // asking an important question. Deleting work warrants the standard
        // centred alert everyone already knows, Cancel and all.
        .alert("Delete \"\(deleting?.title ?? "New chat")\"?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) {
                if let chat = deleting { Task { do { try await connection.deleteChat(chatId: chat.id) } catch { self.error = error.localizedDescription } } }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { Text("A conversation is work; this can't be undone.") }
        .alert("Something went wrong", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func newChat() {
        guard !creating else { return }
        creating = true
        Task {
            defer { creating = false }
            do {
                let id = try await connection.createChat(workspaceId: workspace.id)
                if let c = connection.chats.first(where: { $0.id == id }) { open(c) }
                Haptics.tap()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func duplicate(_ chat: WireChat) {
        Task {
            do {
                let id = try await connection.duplicateChat(chatId: chat.id)
                if let c = connection.chats.first(where: { $0.id == id }) { open(c) }
                Haptics.tap()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func togglePin(_ chat: WireChat) {
        Task {
            do { try await connection.pinChat(chatId: chat.id, pinned: !chat.isPinned); Haptics.tap() }
            catch { self.error = error.localizedDescription }
        }
    }
}
