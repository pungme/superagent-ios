import SwiftUI

/// What you shared, waiting to be aimed.
///
/// Appears when the app comes forward with something in the share inbox.
/// Each item goes wherever you point it — any project, any chat, or a new
/// chat — because a chat only knows its own project, so the app cannot guess.
/// Closing the sheet keeps the items; they will be here next time, so a share
/// made today can start a session next week.
struct ShareInboxSheet: View {
    let connection: Connection
    @State private var items: [ShareInbox.Item] = ShareInbox.items()
    @State private var aiming: ShareInbox.Item?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(items) { item in
                    Button { aiming = item } label: { row(item) }
                        .listRowBackground(Theme.card)
                }
                .onDelete { idx in
                    for i in idx { ShareInbox.remove(items[i]) }
                    items.remove(atOffsets: idx)
                    if items.isEmpty { dismiss() }
                }
                Section {
                    Text("Items stay here until you send or delete them — you can decide in a later session.")
                        .superFont(12.5).foregroundStyle(Theme.textTertiary)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Shared with Superagent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            }
            .sheet(item: $aiming) { item in
                ShareDestinationSheet(connection: connection, item: item) { sent in
                    items = ShareInbox.items()
                    if sent {
                        ShareInbox.remove(item)
                        items.removeAll { $0.id == item.id }
                        if items.isEmpty { dismiss() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ item: ShareInbox.Item) -> some View {
        HStack(spacing: 10) {
            if let data = ShareInbox.imageData(item), let img = UIImage(data: data) {
                Image(uiImage: img)
                    .resizable().scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.words(item))
                    .superFont(14.5).foregroundStyle(Theme.textPrimary)
                    .lineLimit(3)
                if let gone = item.gone {
                    Text("\(gone) was deleted on your Mac. Choose another place.")
                        .superFont(12.5).foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("share-inbox-gone")
                } else if let maybe = item.maybeIn {
                    Text("Your Mac didn't answer. It may already be in \(maybe).")
                        .superFont(12.5).foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("share-inbox-maybe")
                }
            }
            Spacer()
            Image(systemName: "arrow.forward.circle").foregroundStyle(Theme.accent)
        }
    }
}

extension ShareInboxSheet {
    static func words(_ item: ShareInbox.Item) -> String {
        if !item.text.isEmpty { return item.text }
        if let n = item.note, !n.isEmpty { return n }
        if let f = item.files, let first = f.first { return f.count == 1 ? first.name : "\(f.count) files" }
        let n = item.imageFiles?.count ?? 1
        return n > 1 ? "\(n) pictures" : "Image"
    }
}

/// Pick the project, then the chat — existing or new — and off it goes.
private struct ShareDestinationSheet: View {
    let connection: Connection
    let item: ShareInbox.Item
    let onDone: (Bool) -> Void
    @State private var sending = false
    @State private var error: String?
    /// It went out by itself meanwhile: nothing left to choose.
    @State private var over = false
    /// The user's own words, sent above the shared thing — "summarize this",
    /// "build one like it". Optional; the share alone is a fine message.
    @State private var note: String
    @Environment(\.dismiss) private var dismiss

    init(connection: Connection, item: ShareInbox.Item, onDone: @escaping (Bool) -> Void) {
        self.connection = connection
        self.item = item
        self.onDone = onDone
        // Typed in the share sheet already, when its first destination was deleted.
        _note = State(initialValue: item.note ?? "")
    }

    private var workspaces: [WireWorkspace] {
        connection.listed.tree.filter { $0.id != "computer" }.flatMap(\.workspaces)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(alignment: .top, spacing: 6) {
                        TextField("Add a message (optional)", text: $note, axis: .vertical)
                            .lineLimit(1...4)
                        FieldMic(connection: connection, text: $note, size: 28)
                    }
                    .listRowBackground(Theme.card)
                }
                if !recentChats.isEmpty {
                    Section("Recent") {
                        ForEach(recentChats) { chat in
                            Button { send(to: chat.id, in: workspace(of: chat)) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(chat.title ?? "Untitled chat")
                                        .superFont(14.5).foregroundStyle(Theme.textPrimary).lineLimit(1)
                                    Text(workspaceName(chat.workspaceId))
                                        .superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1)
                                }
                            }
                            .listRowBackground(Theme.card)
                        }
                    }
                }
                ForEach(workspaces) { ws in
                    Section(ws.name) {
                        Button { send(to: nil, in: ws) } label: {
                            Label("New chat", systemImage: "plus.bubble")
                                .foregroundStyle(Theme.accent)
                        }
                        .listRowBackground(Theme.card)
                        ForEach(chats(in: ws)) { chat in
                            Button { send(to: chat.id, in: ws) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(chat.title ?? "Untitled chat")
                                        .superFont(14.5).foregroundStyle(Theme.textPrimary).lineLimit(1)
                                    if let p = chat.preview, !p.isEmpty {
                                        Text(p).superFont(12).foregroundStyle(Theme.textTertiary).lineLimit(1)
                                    }
                                }
                            }
                            .listRowBackground(Theme.card)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Send to…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() } }
            }
            .overlay { if sending { ProgressView() } }
            .disabled(sending)
            .alert("Could not send", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { if over { dismiss(); onDone(true) } }
            } message: { Text(error ?? "") }
        }
    }

    private func chats(in ws: WireWorkspace) -> [WireChat] {
        connection.listed.chats.filter { $0.workspaceId == ws.id }.sorted {
            $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned
        }
    }

    /// Across every project, so the chat you were just in is one tap away —
    /// finding it by opening the right project first is what this skips.
    private var recentChats: [WireChat] {
        let ids = Set(workspaces.map(\.id))
        return Array(
            connection.listed.chats.filter { ids.contains($0.workspaceId) }.sorted {
                $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned
            }
            .prefix(6)
        )
    }

    private func workspace(of chat: WireChat) -> WireWorkspace {
        workspaces.first { $0.id == chat.workspaceId } ?? workspaces[0]
    }

    private func workspaceName(_ workspaceId: String) -> String {
        workspaces.first { $0.id == workspaceId }?.name ?? ""
    }

    private func send(to chatId: String?, in ws: WireWorkspace) {
        sending = true
        // The way every other share goes: files too, once, and into one new chat however often it is tried.
        var aimed = item
        aimed.machineId = connection.machine.id
        aimed.workspaceId = ws.id
        aimed.chatId = chatId
        aimed.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        aimed.gone = nil
        aimed.place = chatId.flatMap { id in connection.chats.first { $0.id == id } }.map { connection.place(of: $0).words }
            ?? connection.newChatPlace(in: ws).words
        Task {
            let outcome = await ShareDelivery.redirect(aimed, via: connection)
            if outcome == .sent {
                Haptics.tap()
                dismiss()
                onDone(true)
                return
            }
            // Still undecided: it stays in this list, with what is known of it now.
            if outcome == .already { over = true } else { onDone(false) }
            let place = aimed.place ?? "that chat"
            error = switch outcome {
            case .failed(let why): why
            case .gone: "\(aimed.place ?? "That chat") was deleted on your Mac. Choose another place."
            case .unconfirmed: "Your Mac didn't answer. It may already be in \(place). Choosing \(place) again won't send it twice."
            case .already: "This isn't waiting any more, so nothing was sent again."
            default: "Your Mac isn't connected. It's still here for when it is."
            }
            sending = false
        }
    }
}
