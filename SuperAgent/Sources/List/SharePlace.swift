import Foundation

/// Where a share goes: a project's Conductor, one of its agents, a conversation, or a new one.
struct SharePlace: Identifiable, Hashable {
    enum Kind: Hashable { case conductor, agent, chat, newChat }

    var kind: Kind
    var machineId: String
    var workspaceId: String
    /// nil for a new chat.
    var chatId: String?
    /// The workspace a new chat with no project is filed in.
    var spaceId: String?
    /// The conversation's title; the project's name for a Conductor.
    var title: String
    /// Its project; nil for a conversation in Chats.
    var project: String?

    /// Kept as the last place used. A conversation's is what builds before 2026-12-27 kept for a Conductor.
    var id: String { machineId + "|" + (chatId ?? Self.newMark + workspaceId + (spaceId.map { "@" + $0 } ?? "")) }
    private static let newMark = "new:"

    /// As a sentence says it: "landing-page's Conductor", "“Fix the header”", "a new chat in api".
    var words: String {
        switch kind {
        case .conductor: "\(title)'s Conductor"
        case .agent, .chat: "“\(title.count > 44 ? title.prefix(43) + "…" : Substring(title))”"
        case .newChat: project.map { "a new chat in \($0)" } ?? "a new chat"
        }
    }

    private static let lastKey = "share.lastConductor"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: ShareInbox.groupId) }
    static var lastUsed: String? {
        get { defaults?.string(forKey: lastKey) }
        set { defaults?.set(newValue, forKey: lastKey) }
    }

    /// The Mac and the rest of a kept id.
    static func parts(_ id: String) -> (machine: String, place: String)? {
        guard let bar = id.firstIndex(of: "|") else { return nil }
        return (String(id[..<bar]), String(id[id.index(after: bar)...]))
    }

    fileprivate static func newChat(_ place: String) -> (workspaceId: String, spaceId: String?)? {
        guard place.hasPrefix(newMark) else { return nil }
        let p = place.dropFirst(newMark.count).split(separator: "@", maxSplits: 1).map(String.init)
        return p.first.map { ($0, p.count > 1 ? p[1] : nil) }
    }
}

extension Connection {
    private func project(_ id: String) -> WireWorkspace? { tree.flatMap(\.workspaces).first { $0.id == id } }
    private func named(_ ws: WireWorkspace?) -> String? {
        ws.flatMap { $0.isComputer || $0.id == ListRules.looseProject ? nil : $0.isBrowser ? ($0.host ?? $0.name) : $0.name }
    }

    func place(of chat: WireChat) -> SharePlace {
        let name = named(project(chat.workspaceId))
        return SharePlace(kind: chat.isConductorMain ? .conductor : chat.conductor == "session" ? .agent : .chat,
                          machineId: machine.id, workspaceId: chat.workspaceId, chatId: chat.id, spaceId: nil,
                          title: chat.isConductorMain ? (name ?? "Conductor") : chat.displayTitle, project: name)
    }

    /// A new conversation in this project; in Chats it is filed in the workspace on screen, as the app's is.
    func newChatPlace(in ws: WireWorkspace, space: String? = nil) -> SharePlace {
        let loose = ws.isComputer || ws.id == ListRules.looseProject
        return SharePlace(kind: .newChat, machineId: machine.id, workspaceId: ws.id, chatId: nil,
                          spaceId: loose ? (space ?? currentSpaceId) : nil, title: "New chat", project: named(ws))
    }

    /// The place a kept id names, while this Mac still has it.
    func place(id: String) -> SharePlace? {
        guard let p = SharePlace.parts(id), p.machine == machine.id else { return nil }
        if let new = SharePlace.newChat(p.place) {
            guard let ws = project(new.workspaceId) else { return nil }
            let space = new.spaceId.flatMap { s in spaces.contains { $0.id == s } ? s : nil }
            return newChatPlace(in: ws, space: space)
        }
        return chats.first { $0.id == p.place && !$0.isClosedSession }.map(place(of:))
    }

    /// Nothing was shared yet, or the last place is gone: the busiest Conductor, else the newest conversation.
    /// `at` is when it last moved, to choose between Macs.
    func busiestPlace() -> (place: SharePlace, at: Double)? {
        let known = Set(tree.flatMap(\.workspaces).map(\.id))
        var latest: [String: Double] = [:]
        for c in chats { latest[c.workspaceId] = max(latest[c.workspaceId] ?? 0, c.updatedAt) }
        let mains = chats.filter { $0.isConductorMain && known.contains($0.workspaceId) }
        if let m = mains.max(by: { (latest[$0.workspaceId] ?? 0) < (latest[$1.workspaceId] ?? 0) }) {
            return (place(of: m), latest[m.workspaceId] ?? 0)
        }
        return chats.filter { $0.conductor == nil }.max { $0.updatedAt < $1.updatedAt }.map { (place(of: $0), $0.updatedAt) }
    }

    /// Every place whose name or project has these words, in every workspace: what the phone knows without asking.
    func places(matching query: String) -> (conductors: [SharePlace], projects: [WireWorkspace], chats: [WireChat], agents: [WireChat]) {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return ([], [], [], []) }
        let all = tree.flatMap(\.workspaces)
        let names = Dictionary(all.map { ($0.id, named($0) ?? "") }, uniquingKeysWith: { a, _ in a })
        let hit = { (texts: [String]) in words.allSatisfy { w in texts.contains { $0.localizedStandardContains(w) } } }
        let newest = chats.sorted { $0.updatedAt > $1.updatedAt }
        return (newest.filter { $0.isConductorMain && names[$0.workspaceId] != nil && hit([names[$0.workspaceId] ?? "", "Conductor"]) }.map(place(of:)),
                all.filter { !$0.isComputer && $0.id != ListRules.looseProject && hit([names[$0.id] ?? "", $0.name]) },
                newest.filter { $0.conductor == nil && hit([$0.title ?? "", names[$0.workspaceId] ?? ""]) },
                newest.filter { $0.conductor == "session" && !$0.isClosedSession && hit([$0.title ?? "", $0.ticket.map { "#\($0)" } ?? "", names[$0.workspaceId] ?? ""]) })
    }
}

/// A launch-time decision from every paired Mac's kept list, across all workspaces.
/// Retain this value for the whole share: fresh lists must not change its navigation.
@MainActor
struct ShareOpening {
    let listFirst: Bool
    let connection: Connection?
    let target: SharePlace?

    init(lists: [Connection], last: String?) {
        let conductors = Set(lists.flatMap { c in
            let known = Set(c.tree.flatMap(\.workspaces).filter { !$0.isArchived }.map(\.id))
            return c.chats.filter { $0.isConductorMain && !$0.isArchived && known.contains($0.workspaceId) }
                .map { c.place(of: $0).id }
        })
        listFirst = conductors.count > 1
        let previous = lists.lazy.compactMap { c in last.flatMap(c.place(id:)).map { (c, $0) } }.first
        let busiest = lists.compactMap { c in c.busiestPlace().map { (c, $0) } }
            .max { $0.1.at < $1.1.at }.map { ($0.0, $0.1.place) }
        let preferred = previous ?? busiest
        connection = preferred?.0 ?? lists.first { !$0.tree.isEmpty } ?? lists.first
        target = listFirst ? nil : preferred?.1
    }
}
