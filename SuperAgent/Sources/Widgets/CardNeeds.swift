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
    }
    var needs: [Need]

    /// The projects whose decisions are to be read.
    var projects: Set<String> { Set(needs.filter { $0.plain != true }.map(\.project)) }

    /// The decisions themselves. Only the counted ones: an agent the person put on Later stays in its project's list.
    func decisions(_ states: [String: WireConductorState], in workspaces: [WireWorkspace]) -> [Decision] {
        let places = Dictionary(workspaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var all: [Decision] = []
        for (project, state) in states {
            let counted = needs.filter { $0.project == project && $0.plain != true }
            all += Decision.open(state).filter { d in counted.contains { $0.chat == d.session.chatId && ($0.id == nil || $0.id == d.id) } }
                .map { var d = $0; d.project = places[project]; return d }
        }
        for n in needs where n.plain == true {
            if let request = n.request { all.append(Decision(chat: n.chat, title: n.title, request: request, project: places[n.project])) }
        }
        return Decision.inOrder(all)
    }
}

extension Connection {
    /// Throws without a link, and with a Mac that does not know of it.
    func cardDecisions() async throws -> [Decision] {
        let now = try await rpc("activity.needs", .object([:]), as: CardNeeds.self)
        var states: [String: WireConductorState] = [:]
        try await withThrowingTaskGroup(of: (String, WireConductorState).self) { group in
            for id in now.projects { group.addTask { (id, try await self.conductorState(workspaceId: id)) } }
            for try await (id, state) in group { states[id] = state }
        }
        return now.decisions(states, in: tree.flatMap(\.workspaces))
    }
}
