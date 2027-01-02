import SwiftUI

/// Every session behind the Live Activity's rows, as the Mac has it now (`activity.sessions`): its steps and its share of
/// the Mac. Over the encrypted link, so with titles.
struct WorkSessions: Codable, Equatable, Sendable {
    struct Session: Codable, Equatable, Sendable {
        var chat: String
        var project: String
        var title: String
        /// Not an enum: a word a later Mac adds must not make the list unreadable.
        var state: String
        var at: Double?
        var done: Int?
        var total: Int?
        var c: Double?
        /// The Conductor itself.
        var main: Bool?
        var asks: Bool { state == "ask" }
        /// From its own task list. Nil: it keeps none.
        var steps: String? {
            guard let done, let total, total > 0, done >= 0, done <= total else { return nil }
            return "\(done) of \(total) step\(total == 1 ? "" : "s")"
        }
    }
    var at: Double
    var needsYou: Int
    var working: Int
    /// The whole Mac.
    var cpu: Int?
    var projects: [WorkFacts.ByProject.Project]
    var sessions: [Session]

    struct Group: Identifiable, Equatable {
        var project: WorkFacts.ByProject.Project
        var sessions: [Session]
        var id: String { project.id }
    }
    /// As on the card: who waits for the person first, then the busiest. In each the same, the longest at work first.
    var groups: [Group] {
        let known = WorkFacts.ByProject(list: projects, more: 0).checked.list
        let byId = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return (known.map(\.id) + sessions.map(\.project)).filter { seen.insert($0).inserted }.map { id in
            let of = sessions.filter { $0.project == id }.sorted { a, b in
                a.asks != b.asks ? a.asks : a.at ?? .infinity != b.at ?? .infinity ? a.at ?? .infinity < b.at ?? .infinity : a.chat < b.chat
            }
            return Group(project: byId[id] ?? .init(id: id, n: 0, q: 0), sessions: of)
        }.sorted { a, b in
            let (x, y) = (a.project, b.project)
            return (x.q > 0) != (y.q > 0) ? x.q > 0 : x.n != y.n ? x.n > y.n : x.q != y.q ? x.q > y.q : x.id < y.id
        }
    }
}

/// What a tap on the card's rows opens. `project`: shown first.
struct WorkSessionsRequest: Identifiable, Equatable {
    var machineId: String
    var project: String?
    var id: String { machineId + "|" + (project ?? "") }
}

struct WorkSessionsSheet: View {
    let connection: Connection
    let request: WorkSessionsRequest
    /// Everything that waits, one after another: the same sheet a tap on "8 waiting for you" opens.
    var answer: () -> Void
    var open: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var now: WorkSessions?
    /// By this phone's clock.
    @State private var heard = Date.distantPast
    @State private var refused = false
    /// The Mac was silent for longer than this: its numbers are of then.
    static let fresh: TimeInterval = 15

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 5)) { t in
                ScrollViewReader { page in
                    ScrollView {
                        WorkSessionsList(now: now, old: now != nil && t.date.timeIntervalSince(heard) > Self.fresh, heard: heard, connected: connection.state == .connected,
                                         refused: refused, name: name, answer: { dismiss(); answer() }, open: { dismiss(); open($0) })
                            .padding(.horizontal, 16).padding(.vertical, 12)
                    }
                    .onChange(of: now == nil) { if let id = request.project { page.scrollTo(id, anchor: .top) } }
                }
            }
            .background(Theme.content)
            .navigationTitle("Running now").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close").accessibilityIdentifier("sessions-close")
                }
            }
        }
        .accessibilityIdentifier("work-sessions")
        .task { await follow() }
    }
    private func name(_ id: String) -> String {
        id.isEmpty ? "Chats" : connection.tree.flatMap(\.workspaces).first { $0.id == id }?.name ?? CardProject.name(id) ?? "A project"
    }
    private func follow() async {
        while !Task.isCancelled {
            do {
                let got = try await connection.workSessions()
                guard !Task.isCancelled else { return }
                (now, heard, refused) = (got, .now, false)
            } catch let e as RpcError where e.code == "bad-params" || e.code == "unknown-method" { refused = true } catch {}
            try? await Task.sleep(for: .seconds(now == nil ? 1 : 3))
        }
    }
}

/// Over whatever is on screen. What was chosen in it opens once it is gone: two sheets cannot change places at once.
struct WorkSessionsPlace: ViewModifier {
    @Environment(AppState.self) private var app
    @State private var then: (() -> Void)?
    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { app.workSessions }, set: { app.workSessions = $0 }), onDismiss: { then?(); then = nil }) { request in
            if let machine = app.machines.first(where: { $0.id == request.machineId }) {
                WorkSessionsSheet(connection: app.connection(for: machine), request: request,
                                  answer: { then = { app.summaryElsewhere = []; app.summaryRequest = RequestToAnswer(everythingOn: request.machineId, chatId: "") } },
                                  open: { chat in then = { app.openChatId = chat } })
            } else { Text("This Mac is no longer paired.") }
        }
    }
}

extension Connection {
    func workSessions() async throws -> WorkSessions {
        #if DEBUG
        if machine.id == "harness" { return .sample() }
        #endif
        return try await rpc("activity.sessions", .object([:]), as: WorkSessions.self)
    }
}

/// The list itself.
struct WorkSessionsList: View {
    var now: WorkSessions?
    /// Not of now any more: no number stands as if it were.
    var old = false
    var heard = Date.distantPast
    var connected = true
    var refused = false
    var name: (String) -> String
    var answer: () -> Void = {}
    var open: (String) -> Void = { _ in }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    private var look: CardLook { CardLook(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let now {
                if old { note("As of \(heard.formatted(date: .omitted, time: .shortened)). \(connected ? "Your Mac has not answered since." : "Not connected to your Mac.")") }
                if now.needsYou > 0 {
                    Button(action: answer) {
                        HStack {
                            Text("\(now.needsYou) waiting for you").superFont(16, weight: .semibold)
                            Spacer(minLength: 8)
                            Text("Answer").superFont(15, weight: .semibold)
                            Image(systemName: "chevron.right").superFont(12, weight: .semibold)
                        }
                        .foregroundStyle(.black.opacity(0.85)).padding(.horizontal, 14).padding(.vertical, 12)
                        .background(look.askAmber, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain).accessibilityIdentifier("sessions-answer")
                }
                if now.sessions.isEmpty { note("Nothing is running right now.") }
                ForEach(now.groups) { group($0).id($0.id) }
                if !now.sessions.isEmpty { footer(now) }
            } else {
                HStack(spacing: 8) {
                    if !refused { ProgressView() }
                    note(refused ? "Update Superagent on your Mac to see every session here." : connected ? "Asking your Mac…" : "Not connected to your Mac. This fills in once it is back.")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func note(_ t: String) -> some View { Text(t).superFont(14).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true) }

    private func footer(_ now: WorkSessions) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !old, let cpu = now.cpu {
                HStack { Text("Whole Mac"); Spacer(minLength: 8); Text("CPU \(cpu)%").monospacedDigit() }
                    .superFont(15, weight: .semibold).foregroundStyle(Theme.textPrimary)
            }
            note((old ? "" : "CPU is a share of the whole Mac over the last half minute. What the Conductors do not add up to is everything else on it. ") + "Steps are from each session’s own task list.")
        }
        .padding(.horizontal, 2)
    }

    private func group(_ g: WorkSessions.Group) -> some View {
        let p = g.project
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                CardProjectIcon(project: .init(id: p.id, n: p.n, q: 0), size: 36, look: look, behind: look.ground)
                line(title: Text(name(p.id)).superFont(17, weight: .semibold),
                     under: Text([p.n > 0 ? "\(p.n) working" : nil, p.q > 0 ? "\(p.q) waiting for you" : nil].compactMap(\.self).joined(separator: ", ")),
                     steps: p.steps.map { "\($0.done) of \($0.total) steps" }, cpu: p.c)
            }
            .padding(14).accessibilityElement(children: .combine)
            ForEach(g.sessions, id: \.chat) { s in
                Rectangle().fill(Theme.border).frame(height: 0.5).padding(.leading, 14)
                Button { open(s.chat) } label: {
                    line(title: Text(s.main == true ? "The Conductor itself" : s.title).superFont(15, weight: .medium), under: state(s), steps: s.steps ?? (s.main == true ? nil : "No task list"), cpu: s.c, chevron: true)
                        .padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityIdentifier("session-\(s.chat)")
            }
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func state(_ s: WorkSessions.Session) -> Text {
        let since = s.at.map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .omitted, time: .shortened) }
        if s.asks { return Text("Waiting for you" + (since.map { " since \($0)" } ?? "")).foregroundStyle(look.ask) }
        return Text("Working" + (since.map { " since \($0)" } ?? ""))
    }
    /// Name and state on the left, the two numbers on the right; one under the other where the text is large.
    private func line(title: some View, under: Text, steps: String?, cpu: Double?, chevron: Bool = false) -> some View {
        let words = VStack(alignment: .leading, spacing: 3) {
            title.foregroundStyle(Theme.textPrimary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            under.superFont(13).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }.multilineTextAlignment(.leading)
        let share = old ? nil : WorkFacts.percent(cpu).map { "CPU \(WorkFacts.percentWords($0))" }
        return HStack(spacing: 10) {
            if textSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    words
                    if let steps { Text(steps).superFont(13) }
                    if let share { Text(share).superFont(13) }
                }.foregroundStyle(Theme.textSecondary)
                Spacer(minLength: 0)
            } else {
                words
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    if let steps { Text(steps).superFont(14).foregroundStyle(steps == "No task list" ? Theme.textTertiary : Theme.textPrimary) }
                    if let share { Text(share).superFont(13).foregroundStyle(Theme.textSecondary) }
                }.monospacedDigit().lineLimit(1).fixedSize()
            }
            if chevron { Image(systemName: "chevron.right").superFont(12, weight: .semibold).foregroundStyle(Theme.textTertiary) }
        }
    }
}

extension CardLook { var askAmber: Color { CardLook(dark: true).askEdge } }

#if DEBUG
extension WorkSessions {
    /// Made up. Its numbers add up.
    static func sample(now: Date = .now) -> WorkSessions {
        let ms = now.timeIntervalSince1970 * 1000, min = 60_000.0
        func s(_ chat: String, _ project: String, _ title: String, _ ago: Double, _ done: Int?, _ total: Int?, _ c: Double?, state: String = "work", main: Bool? = nil) -> Session {
            .init(chat: chat, project: project, title: title, state: state, at: ms - ago * min, done: done, total: total, c: c, main: main)
        }
        return .init(at: ms, needsYou: 2, working: 6, cpu: 46, projects: [
            .init(id: "w1", n: 3, q: 1, d: 21, t: 33, c: 24.9), .init(id: "w2", n: 2, q: 1, d: 5, t: 9, c: 9.1), .init(id: "", n: 1, q: 0, c: 0.3),
        ], sessions: [
            s("s1", "w1", "Checkout in one page", 48, 7, 12, 14.2), s("s2", "w1", "Gift cards", 21, 5, 9, 8.4), s("s3", "w1", "Delivery times in every language the shop is sold in", 6, nil, nil, 1.9),
            s("s4", "w1", "Which photo goes on the poster?", 22, 9, 12, 0, state: "ask"), s("s0", "w1", "Conductor", 2, nil, nil, 0.4, main: true),
            s("c6", "w2", "Offline maps", 64, 3, 5, 9.1), s("s6", "w2", "Route planner", 9, nil, nil, 0), s("s7", "w2", "Two dates for the opening", 35, 2, 4, 0, state: "ask"),
            s("s8", "", "Notes for Monday", 3, nil, nil, 0.3),
        ])
    }
}
#endif
