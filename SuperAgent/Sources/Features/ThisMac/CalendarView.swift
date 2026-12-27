import SwiftUI

/// The Mac's calendar: a month to pick a day in, and that day's events under it (beside it where there is room).
struct CalendarView: View {
    let connection: Connection
    /// The day to open on.
    @State var day = Date()
    @State private var month = Date()
    @State private var events: [WireCalendarEvent]?
    @State private var error: String?
    @State private var editing: EventDraft?
    @State private var removing: WireCalendarEvent?
    @State private var width: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var cell: CGFloat = 44

    private var cal: Calendar { MacDay.calendar }
    private var live: Bool { connection.state == .connected }
    private var wide: Bool { width >= 700 }

    var body: some View {
        Group {
            if wide {
                HStack(alignment: .top, spacing: 0) {
                    ScrollView { grid.padding(16) }.frame(width: min(width * 0.52, 520))
                    Divider()
                    agenda(header: false)
                }
            } else {
                agenda(header: true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $1 }
        .background(Theme.panel)
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = EventDraft(on: day) } label: { Label("Add event", systemImage: "plus") }
                    .disabled(!live).accessibilityIdentifier("calendar-add")
            }
        }
        .task(id: "\(MacDay.day(month).prefix(7)) \(live)") { await load() }
        .sheet(item: $editing) { d in
            EventEditor(connection: connection, draft: d) { saved in
                if let saved { go(to: saved) }
                Task { await load() }
            }
        }
        .confirmationDialog("Delete “\(removing?.title ?? "")”?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { e in
            Button("Delete event", role: .destructive) { remove(e) }
        } message: { _ in Text("It is deleted on the Mac too.") }
    }

    private func go(to d: Date) {
        day = d
        if !cal.isDate(d, equalTo: month, toGranularity: .month) { month = d }
    }

    private func load() async {
        guard live else { if events == nil { error = "Not connected to the Mac." }; return }
        let g = MacDay.grid(month)
        guard let from = g.first, let last = g.last, let to = cal.date(byAdding: .day, value: 1, to: last) else { return }
        do { events = try await connection.calendar(from: from, to: to); error = nil }
        catch { if !Task.isCancelled { self.error = error.plainWords } }
    }

    private func remove(_ e: WireCalendarEvent) {
        Task {
            do { try await connection.removeEvent(e.id); Haptics.success(); events?.removeAll { $0.id == e.id } }
            catch { self.error = error.plainWords }
            await load()
        }
    }

    // MARK: The month

    private var grid: some View {
        let today = Date()
        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text(month, format: .dateTime.month(.wide).year()).superFont(17, weight: .semibold).foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("calendar-month")
                Spacer()
                if !cal.isDate(day, inSameDayAs: today) || !cal.isDate(month, equalTo: today, toGranularity: .month) {
                    Button("Today") { withAnimation(.snappy(duration: 0.2)) { go(to: today) } }.superFont(14).frame(minHeight: 44)
                }
                step(-1, "chevron.left", "Previous month")
                step(1, "chevron.right", "Next month")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                let names = cal.veryShortStandaloneWeekdaySymbols
                ForEach(0..<7, id: \.self) { i in
                    Text(names[(i + cal.firstWeekday - 1) % 7]).superFont(11, weight: .medium).foregroundStyle(Theme.textTertiary).accessibilityHidden(true)
                }
                ForEach(MacDay.grid(month), id: \.self) { d in dayCell(d, today: today) }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { g in
            if abs(g.translation.width) > 60, abs(g.translation.width) > abs(g.translation.height) * 2 { turn(g.translation.width < 0 ? 1 : -1) }
        })
    }

    private func step(_ by: Int, _ icon: String, _ label: String) -> some View {
        Button { turn(by) } label: { Image(systemName: icon).superFont(14, weight: .semibold).frame(width: 40, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.hoverPlain).foregroundStyle(Theme.textSecondary).accessibilityLabel(label)
    }

    private func turn(_ by: Int) {
        guard let first = cal.date(from: cal.dateComponents([.year, .month], from: month)), let m = cal.date(byAdding: .month, value: by, to: first) else { return }
        withAnimation(.snappy(duration: 0.2)) { month = m }
    }

    private func dayCell(_ d: Date, today: Date) -> some View {
        let key = MacDay.day(d)
        let on = (events ?? []).filter { $0.isOn(key) }
        let picked = cal.isDate(d, inSameDayAs: day), isToday = cal.isDate(d, inSameDayAs: today)
        let inMonth = cal.isDate(d, equalTo: month, toGranularity: .month)
        return Button { Haptics.tap(); day = d } label: {
            VStack(spacing: 3) {
                Text("\(cal.component(.day, from: d))").superFont(15, weight: isToday ? .bold : .regular).monospacedDigit()
                    .foregroundStyle(picked ? Theme.panel : isToday ? Theme.accent : inMonth ? Theme.textPrimary : Theme.textTertiary)
                HStack(spacing: 3) {
                    ForEach(on.prefix(3)) { e in Circle().fill(Color(eventColour: e.color)).frame(width: 5, height: 5) }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: cell)
            .background { if picked { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.textPrimary).padding(.horizontal, 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.hoverPlain)
        .accessibilityLabel(d.formatted(.dateTime.weekday(.wide).day().month(.wide)) + (on.isEmpty ? "" : ", \(on.count) event\(on.count == 1 ? "" : "s")"))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .accessibilityIdentifier("day-\(key)")
    }

    // MARK: The day

    private func agenda(header: Bool) -> some View {
        let key = MacDay.day(day)
        let list = (events ?? []).filter { $0.isOn(key) }
            .sorted { ($0.allDay ? 0 : 1, $0.start, $0.title) < ($1.allDay ? 0 : 1, $1.start, $1.title) }
        return List {
            if header { grid.listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 8, trailing: 12)) }
            Section {
                if let error { Text(error).superFont(13).foregroundStyle(Theme.danger).listRowBackground(Color.clear) }
                if events == nil, error == nil { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                else if list.isEmpty, events != nil { Text("Nothing on this day.").superFont(14).foregroundStyle(Theme.textTertiary).listRowBackground(Color.clear) }
                ForEach(list) { e in
                    Button { editing = EventDraft(e) } label: { EventRowLabel(event: e, day: key) }
                        .buttonStyle(.hoverPlain).disabled(!live)
                        .accessibilityHint("Opens it to change")
                        .accessibilityIdentifier("calendar-event")
                        .swipeActions { Button { removing = e } label: { Label("Delete", systemImage: "trash") }.tint(Theme.danger) }
                        .contextMenu { Button(role: .destructive) { removing = e } label: { Label("Delete event", systemImage: "trash") } }
                        .listRowBackground(Theme.card)
                }
            } header: {
                Text(day, format: .dateTime.weekday(.wide).day().month(.wide)).superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary).textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }
}

struct EventRowLabel: View {
    let event: WireCalendarEvent
    let day: String
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(Color(eventColour: event.color)).frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).superFont(15, weight: .medium).foregroundStyle(Theme.textPrimary).lineLimit(2)
                Text(([event.hours(on: day)] + event.notes.split(separator: "\n").prefix(1).map(String.init)).joined(separator: " · "))
                    .superFont(12.5).monospacedDigit().foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension Color {
    /// An event's "#3b82f6"; the Mac's own blue for one without.
    init(eventColour hex: String?) {
        let v = UInt32((hex ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x3b82f6
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// Write a new event, or change or delete one.
struct EventEditor: View {
    let connection: Connection
    @State var draft: EventDraft
    /// Closed after a change; the day of the saved event, nil when it was deleted.
    let done: (Date?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var before: EventDraft?
    @State private var working = false
    @State private var error: String?
    @State private var askDelete = false
    @State private var askDiscard = false
    @FocusState private var typing: Bool

    private var changed: Bool { before.map { $0 != draft } ?? false }
    private var colours: [String] {
        draft.colour.map { c in EventDraft.colours.contains(c) ? EventDraft.colours : [c] + EventDraft.colours } ?? EventDraft.colours
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.title).focused($typing).accessibilityIdentifier("event-title")
                }
                .listRowBackground(Theme.card)
                Section {
                    Toggle("All day", isOn: $draft.allDay)
                    DatePicker("Starts", selection: Binding(get: { draft.start }, set: { draft.move(start: $0) }), displayedComponents: draft.allDay ? .date : [.date, .hourAndMinute])
                    DatePicker("Ends", selection: $draft.end, displayedComponents: draft.allDay ? .date : [.date, .hourAndMinute])
                } footer: {
                    if draft.endsBeforeItStarts { Text("It ends before it starts.").foregroundStyle(Theme.danger) } else { Text("In your Mac's time.") }
                }
                .listRowBackground(Theme.card)
                Section("Colour") {
                    HStack(spacing: 0) {
                        ForEach(colours, id: \.self) { c in
                            Button { draft.colour = c } label: {
                                Circle().fill(Color(eventColour: c)).frame(width: 24, height: 24)
                                    .overlay { if draft.colour == c { Circle().strokeBorder(Theme.textPrimary, lineWidth: 2).padding(-4) } }
                                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.hoverPlain)
                            .accessibilityLabel(EventDraft.colourNames[c] ?? "Its own colour").accessibilityAddTraits(draft.colour == c ? .isSelected : [])
                        }
                    }
                }
                .listRowBackground(Theme.card)
                Section("Notes") { TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(3...10) }
                    .listRowBackground(Theme.card)
                if let error { Section { Text(error).foregroundStyle(Theme.danger) }.listRowBackground(Theme.card) }
                if !draft.isNew {
                    Section { Button("Delete event", role: .destructive) { askDelete = true }.accessibilityIdentifier("event-delete") }
                        .listRowBackground(Theme.card)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.panel)
            .navigationTitle(draft.isNew ? "New event" : "Event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if changed { askDiscard = true } else { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    if working { ProgressView() } else {
                        Button(draft.isNew ? "Add" : "Save") { run(draft.start) { try await connection.saveEvent(draft) } }
                            .disabled(!draft.canSave || (!draft.isNew && !changed)).accessibilityIdentifier("event-save")
                    }
                }
            }
            .alert("Delete “\(draft.title)”?", isPresented: $askDelete) {
                Button("Delete", role: .destructive) { run(nil) { try await connection.removeEvent(draft.id) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("It is deleted on the Mac too.") }
            .confirmationDialog("Discard your changes?", isPresented: $askDiscard, titleVisibility: .visible) { Button("Discard", role: .destructive) { dismiss() } }
        }
        .interactiveDismissDisabled(changed || working)
        .onAppear { if before == nil { before = draft; typing = draft.isNew } }
    }

    private func run(_ day: Date?, _ work: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do { try await work(); Haptics.success(); done(day); dismiss() } catch { self.error = error.plainWords }
        }
    }
}
