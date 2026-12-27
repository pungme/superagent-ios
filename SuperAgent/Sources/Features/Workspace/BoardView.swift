import SwiftUI

/// The project's board, one column at a time. Tap a card to read or move it;
/// the Mac's board redraws as you do.
struct BoardView: View {
    let connection: Connection
    let workspace: WireWorkspace
    @Environment(AppState.self) private var app
    @State private var cards: [WireCard] = []
    @State private var loading = true
    @State private var column: CardStatus = .todo
    @State private var selected: WireCard?
    @State private var adding = false
    @State private var error: String?

    private var shown: [WireCard] { cards.filter { $0.status == column }.sorted { $0.position < $1.position } }

    /// The column switcher, named to keep `body` quick to type-check.
    @ViewBuilder
    private var columnPicker: some View {
        Picker("Column", selection: $column) {
            ForEach(CardStatus.allCases, id: \.self) { s in
                let n = cards.filter { $0.status == s }.count
                Text(n > 0 ? "\(s.label) \(n)" : s.label).tag(s)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func boardRow(_ card: WireCard) -> some View {
        Button { selected = card } label: { CardRow(card: card) }
            .listRowBackground(Theme.card)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                if let next = next(after: card.status) {
                    Button { move(card, to: next) } label: { Label(next.label, systemImage: "arrow.right") }
                        .tint(Theme.working)
                }
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            columnPicker
            List {
                if loading {
                    HStack { ProgressView(); Text("Loading the board…").foregroundStyle(.secondary) }.listRowBackground(Theme.card)
                } else if shown.isEmpty {
                    Text("Nothing in \(column.label)").foregroundStyle(.secondary).listRowBackground(Theme.card)
                }
                ForEach(shown) { card in
                    boardRow(card)
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            if let prev = previous(before: card.status) {
                                Button { move(card, to: prev) } label: { Label(prev.label, systemImage: "arrow.left") }.tint(Theme.textSecondary)
                            }
                        }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .background(Theme.panel)
        .navigationTitle("Todo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { PanelTitle(title: "Todo", subtitle: workspace.name) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Label("Add", systemImage: "plus") }
                    .disabled(connection.state != .connected)
                    .accessibilityLabel("New card")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $selected) { card in
            CardSheet(connection: connection, card: card, onMove: { move(card, to: $0) }, onSave: { title, body in save(card, title: title, body: body) },
                      onChange: { c in cards = cards.map { $0.id == c.id ? c : $0 } },
                      onDelete: { id in withAnimation { cards.removeAll { $0.id == id } } },
                      onOpenChat: { app.openChatId = $0 })
        }
        .sheet(isPresented: $adding) {
            NewCardSheet(column: column) { title, body in
                Task {
                    do { _ = try await connection.addCard(workspaceId: workspace.id, title: title, body: body, status: column); Haptics.tap(); await load() }
                    catch { self.error = error.localizedDescription }
                }
            }
        }
        .alert("Board", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private func next(after s: CardStatus) -> CardStatus? {
        let all = CardStatus.allCases
        guard let i = all.firstIndex(of: s), i + 1 < all.count else { return nil }
        return all[i + 1]
    }
    private func previous(before s: CardStatus) -> CardStatus? {
        let all = CardStatus.allCases
        guard let i = all.firstIndex(of: s), i > 0 else { return nil }
        return all[i - 1]
    }

    private func load() async {
        do { cards = try await connection.listCards(workspaceId: workspace.id) } catch { self.error = error.localizedDescription }
        loading = false
    }

    private func move(_ card: WireCard, to status: CardStatus) {
        // Optimistic: the row jumps columns now; the Mac's answer confirms it.
        cards = cards.map { var c = $0; if c.id == card.id { c.status = status }; return c }
        Task {
            do { let updated = try await connection.moveCard(id: card.id, to: status); cards = cards.map { $0.id == updated.id ? updated : $0 }; Haptics.tap() }
            catch { self.error = error.localizedDescription; await load() }
        }
    }

    private func save(_ card: WireCard, title: String, body: String) {
        Task {
            do { let updated = try await connection.updateCard(id: card.id, title: title, body: body); cards = cards.map { $0.id == updated.id ? updated : $0 } }
            catch { self.error = error.localizedDescription }
        }
    }
}

private struct CardRow: View {
    let card: WireCard
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.title).superFont(15.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
            if !card.body.isEmpty {
                Text(card.body).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(2)
            }
            if !card.tags.isEmpty || card.branch != nil || !card.images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(card.tags, id: \.self) { t in
                        Text(t).superFont(11, weight: .medium).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Theme.accentSoft, in: Capsule()).foregroundStyle(Theme.textSecondary)
                    }
                    if let b = card.branch, !b.isEmpty { BranchChip(branch: b) }
                    if !card.images.isEmpty { Label("\(card.images.count)", systemImage: "photo").superFont(11).foregroundStyle(Theme.textTertiary) }
                }
            }
        }
        .padding(.vertical, 3)
    }
}

/// Read a card, edit its words, tags and pictures, send it to another column, hand it to an agent, or delete it.
private struct CardSheet: View {
    let connection: Connection
    @State private var card: WireCard
    let onMove: (CardStatus) -> Void
    let onSave: (String, String) -> Void
    let onChange: (WireCard) -> Void
    let onDelete: (String) -> Void
    let onOpenChat: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var body_: String

    @State private var working = false
    @State private var deleting = false
    @State private var error: String?

    init(connection: Connection, card: WireCard, onMove: @escaping (CardStatus) -> Void, onSave: @escaping (String, String) -> Void,
         onChange: @escaping (WireCard) -> Void, onDelete: @escaping (String) -> Void, onOpenChat: @escaping (String) -> Void) {
        self.connection = connection; self.onMove = onMove; self.onSave = onSave
        self.onChange = onChange; self.onDelete = onDelete; self.onOpenChat = onOpenChat
        _card = State(initialValue: card)
        _title = State(initialValue: card.title)
        _body_ = State(initialValue: card.body)
    }

    private var dirty: Bool { title != card.title || body_ != card.body }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                    TextField("Details", text: $body_, axis: .vertical).lineLimit(3...12)
                }
                Section("Column") {
                    Picker("Column", selection: Binding(get: { card.status }, set: { onMove($0); dismiss() })) {
                        ForEach(CardStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if connection.panelsLevel >= 1 {
                    agent
                    CardPictures(connection: connection, card: $card) { error = $0 }
                    CardTags(tags: card.tags) { setTags($0) }
                } else if !card.tags.isEmpty {
                    Section("Tags") { Text(card.tags.joined(separator: " · ")).foregroundStyle(.secondary) }
                }
                Section {
                    LabeledContent("Updated", value: Date(timeIntervalSince1970: card.updatedAt / 1000).formatted(date: .abbreviated, time: .shortened))
                    if let b = card.branch, !b.isEmpty { LabeledContent("Branch", value: b) }
                }
                if connection.panelsLevel >= 1 {
                    Section { Button("Delete card…", role: .destructive) { deleting = true }.accessibilityIdentifier("card-delete") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(title.trimmingCharacters(in: .whitespaces), body_); dismiss() }
                        .disabled(!dirty || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .disabled(working)
        }
        .onChange(of: card) { _, c in onChange(c) }
        .alert("Delete “\(card.title)”?", isPresented: $deleting) {
            Button("Delete", role: .destructive, action: remove)
            Button("Cancel", role: .cancel) {}
        } message: { Text(CardLoss.words(pictures: card.images.count, hasChat: conversation != nil)) }
        .alert("Card", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    private var conversation: WireChat? { card.chatId.flatMap { id in connection.chats.first { $0.id == id } } }

    @ViewBuilder
    private var agent: some View {
        Section("Agent") {
            if let conversation {
                Button { dismiss(); onOpenChat(conversation.id) } label: { Label("Open “\(conversation.displayTitle)”", systemImage: "bubble.left") }
                    .accessibilityIdentifier("card-open-chat")
            } else {
                Button(action: hand) {
                    HStack {
                        Label("Hand to an agent", systemImage: "sparkles")
                        Spacer()
                        if working { ProgressView() }
                    }
                }
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("card-hand")
            }
        }
    }

    /// What was typed goes with it: saved first, then a new conversation starts on the card.
    private func hand() {
        run {
            if dirty { card = try await connection.updateCard(id: card.id, title: title.trimmingCharacters(in: .whitespaces), body: body_) }
            let chat = try await connection.handToAgent(card: card)
            card.chatId = chat
            card.status = .doing
            Haptics.success()
            onChange(card)
            dismiss()
            onOpenChat(chat)
        }
    }

    private func setTags(_ tags: [String]) {
        run { card = try await connection.setTags(card: card.id, tags) }
    }

    private func remove() {
        run {
            try await connection.removeCard(id: card.id)
            Haptics.tap()
            onDelete(card.id)
            dismiss()
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        Task {
            defer { working = false }
            do { try await work() } catch { self.error = error.localizedDescription }
        }
    }
}

/// What deleting a card takes with it, said before.
enum CardLoss {
    static func words(pictures: Int, hasChat: Bool) -> String {
        let what = pictures == 0 ? "The card is" : pictures == 1 ? "The card and its picture are" : "The card and its \(pictures) pictures are"
        return what + " deleted on the Mac too, and can’t be brought back." + (hasChat ? " Its conversation stays." : "")
    }
}

private struct NewCardSheet: View {
    let column: CardStatus
    let onAdd: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var body_ = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                TextField("What needs doing?", text: $title).focused($focused)
                TextField("Details (optional)", text: $body_, axis: .vertical).lineLimit(3...10)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle("New card in \(column.label)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { onAdd(title.trimmingCharacters(in: .whitespaces), body_); dismiss() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
    }
}
