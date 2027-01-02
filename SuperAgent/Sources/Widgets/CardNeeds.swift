import Foundation

/// What the Live Activity's number counted, as the Mac has it now (`activity.needs`): the decisions of every project, and
/// the permissions of chats that are in no Conductor's list. A tap on "5 questions for you" finds these five.
struct CardNeeds: Codable, Hashable, Sendable {
    struct Need: Codable, Hashable, Sendable {
        var chat: String
        var project: String
        var title: String
        /// As the Mac's list of decisions names it. Missing: the one thing of that agent (a sign-in).
        var id: String?
        var request: String?
        var plain: Bool?
        var at: Double?
    }
    var needs: [Need]

    /// The projects whose decisions are to be read.
    var projects: Set<String> { Set(needs.filter { $0.plain != true }.map(\.project)) }
    func of(_ project: String) -> [Need] { needs.filter { $0.project == project && $0.plain != true } }

    /// The decisions themselves. Only the counted ones: an agent the person put on Later stays in its project's list.
    /// What was counted and cannot be shown here is a row that opens its chat. `old`: projects whose list is from before
    /// these needs, so what it lacks may only be new.
    func decisions(_ states: [String: WireConductorState], in workspaces: [WireWorkspace], old: Set<String> = []) -> [Decision] {
        let places = Dictionary(workspaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var all: [Decision] = [], chats = Set<String>()
        func chatOnly(_ n: Need) {
            if chats.insert(n.chat).inserted { all.append(Decision(chat: n.chat, title: n.title, project: places[n.project])) }
        }
        for (project, state) in states {
            let open = Decision.open(state)
            var shown = Set<String>()
            for n in of(project) {
                let found = open.filter { $0.session.chatId == n.chat && (n.id == nil || n.id == $0.id) }
                if found.isEmpty, !old.contains(project) { chatOnly(n) }
                for var d in found where shown.insert(d.id).inserted {
                    d.project = places[project]
                    all.append(d)
                }
            }
        }
        for n in needs where n.plain == true {
            if let request = n.request { all.append(Decision(chat: n.chat, title: n.title, request: request, project: places[n.project])) }
            else { chatOnly(n) }
        }
        return Decision.inOrder(all)
    }
}

/// Everything that waits, put together as it comes in: each project is read on its own, so one that fails or says nothing
/// hides none of the others, and it is read again only when what it needs has changed.
@MainActor @Observable
final class CardBoard {
    private(set) var needs: CardNeeds?
    /// Goes up with everything new.
    private(set) var news = 0
    /// Each project's last list, and the needs it was read for. Kept when a later read fails.
    private var read: [String: (needs: [CardNeeds.Need], state: WireConductorState)] = [:]
    private var reading: Set<String> = []
    /// Could not be read, or has not answered for a while.
    private var missing: Set<String> = []
    /// So long a project may take before the sheet says so.
    var patience: Duration = .seconds(4)

    func hear(_ now: CardNeeds) {
        needs = now
        read = read.filter { now.projects.contains($0.key) }
        missing.formIntersection(now.projects)
        news += 1
    }

    /// The projects to read now, each at once and by itself.
    func catchUp(_ state: @escaping @MainActor (String) async throws -> WireConductorState) async {
        guard let now = needs else { return }
        await withTaskGroup(of: Void.self) { group in
            for id in now.projects where !reading.contains(id) && (missing.contains(id) || read[id]?.needs != now.of(id)) {
                reading.insert(id)
                group.addTask { await self.one(id, for: now.of(id), state) }
            }
        }
    }
    private func one(_ id: String, for asked: [CardNeeds.Need], _ state: @MainActor (String) async throws -> WireConductorState) async {
        let slow = Task { [patience] in
            try await Task.sleep(for: patience)
            missing.insert(id)
        }
        let got = try? await state(id)
        slow.cancel()
        reading.remove(id)
        guard !Task.isCancelled, needs?.projects.contains(id) == true else { return }
        if let got { read[id] = (asked, got); missing.remove(id) } else { missing.insert(id) }
        news += 1
    }

    func decisions(in workspaces: [WireWorkspace]) -> [Decision] {
        guard let needs else { return [] }
        let old = Set(read.keys.filter { missing.contains($0) || read[$0]?.needs != needs.of($0) })
        return needs.decisions(read.mapValues(\.state), in: workspaces, old: old)
    }

    struct Unread: Identifiable, Hashable { let id: String, waiting: Int, chat: String }
    /// In the Mac's own order.
    var unread: [Unread] {
        guard let needs else { return [] }
        var seen = Set<String>()
        return needs.needs.filter { $0.plain != true && missing.contains($0.project) && seen.insert($0.project).inserted }
            .map { Unread(id: $0.project, waiting: needs.of($0.project).count, chat: $0.chat) }
    }
    /// Some of it is still to come.
    var incomplete: Bool { !missing.isEmpty || !reading.isEmpty }
    /// The Mac's own list is empty: everything was answered.
    var nothing: Bool { needs?.needs.isEmpty == true }
}

extension Connection {
    /// Throws without a link, and with a Mac that does not know of it.
    func hearNeeds(_ board: CardBoard) async throws {
        #if DEBUG
        if machine.id == "harness", HarnessApprovals.decisions {
            let open = Decision.open(try await conductorState(workspaceId: "w-site"))
            return board.hear(CardNeeds(needs: open.map { .init(chat: $0.session.chatId, project: "w-site", title: $0.session.title, id: $0.id) }))
        }
        #endif
        board.hear(try await rpc("activity.needs", .object([:]), as: CardNeeds.self))
    }
    func readNeeds(_ board: CardBoard) async { await board.catchUp { try await self.conductorState(workspaceId: $0) } }
    func cardDecisions(_ board: CardBoard = CardBoard()) async throws -> [Decision] {
        try await hearNeeds(board)
        await readNeeds(board)
        return board.decisions(in: tree.flatMap(\.workspaces))
    }
}
