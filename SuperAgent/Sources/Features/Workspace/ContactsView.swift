import SwiftUI

/// A project's contacts, as on the Mac's Contacts tab: who, what was asked, where it stands, and when to follow up.
struct ContactsView: View {
    let connection: Connection
    let workspace: WireWorkspace
    @State private var contacts: [WireContact] = []
    @State private var fields: [WireContactField] = []
    @State private var loading = true
    @State private var query = ""
    @State private var filter = ContactFilter.all
    @State private var editing: Edit?
    @State private var deleting: WireContact?
    /// The list could not be read: said in its place, with a way to try again.
    @State private var unread: String?
    @State private var error: String?
    @Environment(\.scenePhase) private var scenePhase

    private struct Edit: Identifiable {
        var contact: WireContact?
        var id: String { contact?.id ?? "new" }
    }

    var body: some View {
        let today = ContactDay.today
        let shown = ContactFilter.list(contacts, filter: filter, query: query, today: today)
        List {
            if !contacts.isEmpty {
                Section { filters(today).listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden) }
            }
            Section {
                ForEach(shown) { c in
                    Button { editing = Edit(contact: c) } label: { ContactRow(contact: c, today: today) }
                        .listRowBackground(Theme.card)
                        .accessibilityIdentifier("contact-row")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button { deleting = c } label: { Label("Delete", systemImage: "trash") }.tint(.red)
                        }
                }
                if !contacts.isEmpty, shown.isEmpty {
                    Text(query.isEmpty ? "No one here right now." : "No contact matches “\(query)”.")
                        .foregroundStyle(Theme.textSecondary).listRowBackground(Theme.card)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(6)
        .scrollContentBackground(.hidden)
        .overlay { if contacts.isEmpty { empty } }
        .background(Theme.panel)
        .searchable(text: $query, prompt: "Search contacts")
        .navigationTitle("Contacts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { PanelTitle(title: "Contacts", subtitle: workspace.name) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { editing = Edit() } label: { Label("New contact", systemImage: "plus") }
                    .disabled(connection.state != .connected)
                    .accessibilityIdentifier("contact-add")
            }
        }
        // Read again when the app comes back: an agent may have changed them.
        .task(id: scenePhase == .active && connection.state == .connected) { if scenePhase == .active { await load() } }
        .refreshable { await load() }
        .sheet(item: $editing) { e in
            ContactSheet(connection: connection, workspaceId: workspace.id, contact: e.contact, fields: fields) { saved in
                if let i = contacts.firstIndex(where: { $0.id == saved.id }) { contacts[i] = saved } else { contacts.append(saved) }
                // A new field of its own belongs to every contact.
                Task { await load() }
            } onDeleted: { id in contacts.removeAll { $0.id == id } }
        }
        .modifier(DeleteContact(connection: connection, contact: $deleting) { id in withAnimation { contacts.removeAll { $0.id == id } } })
        .alert("Contacts", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    @ViewBuilder
    private var empty: some View {
        if loading {
            ProgressView()
        } else if let unread {
            ContentUnavailableView {
                Label("Couldn’t load the contacts", systemImage: "exclamationmark.triangle")
            } description: { Text(unread) } actions: { Button("Try again") { Task { await load() } } }
        } else {
            ContentUnavailableView {
                Label("No contacts yet", systemImage: "person.2")
            } description: {
                Text("The people this project reaches out to. Add one, or ask an agent to.")
            } actions: { Button("New contact") { editing = Edit() }.disabled(connection.state != .connected) }
        }
    }

    private func filters(_ today: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ContactFilter.every, id: \.self) { f in
                    let n = contacts.filter { f.takes($0, today: today) }.count
                    if n > 0 || f == .all || f == filter {
                        Button { filter = f; Haptics.tap() } label: {
                            Text("\(f.label) \(n)").superFont(13, weight: .medium)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(filter == f ? Theme.accent : Theme.hover, in: Capsule())
                                .foregroundStyle(filter == f ? Theme.accentFg : Theme.textPrimary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == f ? .isSelected : [])
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func load() async {
        do {
            let r = try await connection.contacts(workspaceId: workspace.id)
            contacts = r.contacts
            fields = r.fields
            unread = nil
        } catch is CancellationError {
            return
        } catch {
            if contacts.isEmpty { unread = error.localizedDescription } else { self.error = error.localizedDescription }
        }
        loading = false
    }
}

/// The question before a contact is deleted, naming what goes with it.
private struct DeleteContact: ViewModifier {
    let connection: Connection
    @Binding var contact: WireContact?
    let done: (String) -> Void
    @State private var error: String?

    func body(content: Content) -> some View {
        content
            .alert("Delete “\(contact?.name ?? "")”?", isPresented: Binding(get: { contact != nil }, set: { if !$0 { contact = nil } }), presenting: contact) { c in
                Button("Delete", role: .destructive) {
                    Task {
                        do { try await connection.removeContact(id: c.id); Haptics.tap(); done(c.id) }
                        catch { self.error = error.localizedDescription }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The contact, its notes and its history are deleted on the Mac too, and can’t be brought back.")
            }
            .alert("Couldn’t delete it", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
    }
}

private struct ContactRow: View {
    let contact: WireContact
    let today: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(contact.name).superFont(15.5, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(1)
                Spacer(minLength: 6)
                ContactStatusPill(status: contact.status)
            }
            let line = [contact.org, contact.ask].filter { !$0.isEmpty }.joined(separator: " · ")
            if !line.isEmpty { Text(line).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(2) }
            if !contact.followUp.isEmpty, contact.status == .sent || contact.status == .notSent {
                let due = contact.isDue(today)
                HStack(spacing: 5) {
                    Image(systemName: due ? "bell.fill" : "bell").foregroundStyle(due ? Theme.needsYou : Theme.textTertiary)
                    Text(ContactDay.words(contact.followUp, today: today)).foregroundStyle(due ? Theme.textPrimary : Theme.textTertiary)
                }
                .superFont(12, weight: due ? .semibold : .regular)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct ContactStatusPill: View {
    let status: ContactStatus
    private var dot: Color {
        switch status {
        case .notSent: Theme.textTertiary
        case .sent: Theme.needsYou
        case .replied: Color.blue
        case .yes: Theme.working
        case .no: Theme.danger
        }
    }
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(status.label).superFont(12, weight: .medium).foregroundStyle(Theme.textSecondary)
        }
        .fixedSize()
    }
}

/// One contact, to read, change or write new.
private struct ContactSheet: View {
    let connection: Connection
    let workspaceId: String
    let onSaved: (WireContact) -> Void
    let onDeleted: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var contact: WireContact?
    @State private var defs: [WireContactField]
    @State private var base: ContactDraft
    @State private var draft: ContactDraft
    @State private var note = ""
    /// This sheet's save, by name: pressed again after a lost answer, the Mac does it once.
    @State private var saveKey = UUID().uuidString
    /// Fields added here, not yet the project's.
    @State private var added: [String] = []
    @State private var naming = false
    @State private var newField = ""
    @State private var saving = false
    @State private var discarding = false
    @State private var deleting: WireContact?
    @State private var said: (title: String, text: String)?
    @FocusState private var nameFocused: Bool

    init(connection: Connection, workspaceId: String, contact: WireContact?, fields: [WireContactField],
         onSaved: @escaping (WireContact) -> Void, onDeleted: @escaping (String) -> Void) {
        self.connection = connection; self.workspaceId = workspaceId; self.onSaved = onSaved; self.onDeleted = onDeleted
        let d = contact.map { ContactDraft($0, fields: fields) } ?? ContactDraft()
        _contact = State(initialValue: contact)
        _defs = State(initialValue: fields)
        _base = State(initialValue: d)
        _draft = State(initialValue: d)
    }

    private var dirty: Bool { !draft.change(from: base).isEmpty || !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canSave: Bool { dirty && !saving && !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && connection.state == .connected }

    var body: some View {
        NavigationStack {
            Form {
                who
                stands
                Section("Notes") {
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(2...10)
                    TextField("What happened? Goes in the history", text: $note, axis: .vertical).lineLimit(1...4)
                        .accessibilityIdentifier("contact-note")
                }
                own
                if let contact, !contact.history.isEmpty { history(contact) }
                if let contact {
                    Section { Button("Delete contact…", role: .destructive) { deleting = contact } }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle(contact == nil ? "New contact" : "Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(dirty ? "Cancel" : "Close") { if dirty { discarding = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button("Save") { save() }.disabled(!canSave).accessibilityIdentifier("contact-save")
                    }
                }
            }
            .onAppear { if contact == nil { nameFocused = true } }
        }
        .interactiveDismissDisabled(dirty)
        .alert("Discard your changes?", isPresented: $discarding) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .alert("New field", isPresented: $naming) {
            TextField("Budget, country…", text: $newField)
            Button("Add") { addField() }
            Button("Cancel", role: .cancel) { newField = "" }
        } message: { Text("Every contact of this project gets it.") }
        .alert(said?.title ?? "", isPresented: Binding(get: { said != nil }, set: { if !$0 { said = nil } })) {
            Button("OK") {}
        } message: { Text(said?.text ?? "") }
        .modifier(DeleteContact(connection: connection, contact: $deleting) { id in onDeleted(id); dismiss() })
    }

    private var who: some View {
        Section {
            TextField("Name", text: $draft.name).focused($nameFocused).textContentType(.name).accessibilityIdentifier("contact-name")
            TextField("Organisation or role", text: $draft.org)
            HStack {
                TextField("Email", text: $draft.email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                if let u = mail { Button { openURL(u) } label: { Image(systemName: "envelope") }.buttonStyle(.borderless).accessibilityLabel("Write an email") }
            }
            TextField("Phone, WhatsApp, in person…", text: $draft.channel)
            TextField("What you ask them for", text: $draft.ask, axis: .vertical).lineLimit(1...3)
        }
    }

    private var mail: URL? {
        let e = draft.email.trimmingCharacters(in: .whitespaces)
        guard e.contains("@"), let q = e.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "mailto:" + q)
    }

    private var stands: some View {
        Section {
            Picker("Status", selection: $draft.status) { ForEach(ContactStatus.allCases, id: \.self) { Text($0.label).tag($0) } }
                .accessibilityIdentifier("contact-status")
            Toggle("Follow up", isOn: Binding(get: { !draft.followUp.isEmpty }, set: { on in
                draft.followUp = on ? (base.followUp.isEmpty ? ContactDay.string(Date().addingTimeInterval(7 * 86_400)) : base.followUp) : ""
            }))
            if let day = ContactDay.date(draft.followUp) {
                DatePicker("On", selection: Binding(get: { day }, set: { draft.followUp = ContactDay.string($0) }), displayedComponents: .date)
            }
        }
    }

    private var own: some View {
        Section("Fields") {
            ForEach(defs.map(\.label) + added, id: \.self) { label in
                LabeledContent(label) {
                    TextField("None", text: Binding(get: { draft.fields[label] ?? "" }, set: { draft.fields[label] = $0 }))
                        .multilineTextAlignment(.trailing).autocorrectionDisabled()
                }
            }
            Button("Add a field…") { naming = true }
        }
    }

    private func history(_ c: WireContact) -> some View {
        Section("History") {
            ForEach(Array(c.history.reversed().enumerated()), id: \.offset) { _, e in
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.text).superFont(14).foregroundStyle(Theme.textPrimary)
                    Text(Date(timeIntervalSince1970: e.at / 1000).formatted(date: .abbreviated, time: .shortened)
                         + (e.by == "agent" ? " · an agent" : e.by == "mail" ? " · mail" : ""))
                        .superFont(12).foregroundStyle(Theme.textTertiary)
                }
            }
        }
    }

    private func addField() {
        let label = String(newField.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        newField = ""
        guard !label.isEmpty, !(defs.map(\.label) + added).contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) else { return }
        added.append(label)
    }

    private func save() {
        saving = true
        Task {
            defer { saving = false }
            do {
                let r = try await connection.saveContact(workspaceId: workspaceId, id: contact?.id, change: draft.change(from: base),
                                                         note: note.trimmingCharacters(in: .whitespacesAndNewlines), key: saveKey)
                onSaved(r.contact)
                if r.saved { Haptics.success(); dismiss(); return }
                let now = ContactDraft(r.contact, fields: defs)
                let both = draft.rebase(from: base, onto: now)
                base = now
                contact = r.contact
                said = ("Changed on the Mac", both.isEmpty
                    ? "This contact was changed on the Mac while you had it open. The new values are filled in and yours are kept. Look it over, then save again."
                    : "This contact was changed on the Mac while you had it open, and both of you changed: \(both.joined(separator: ", ")). Yours is kept here; saving again replaces what the Mac has.")
            } catch { said = ("Couldn’t save it", error.localizedDescription) }
        }
    }
}
