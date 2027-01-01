import Foundation

/// What the app's own list holds, and in which order: Conductors, Pinned, Favorites, Chats, Projects, groups.
/// The sidebar and the share sheet's place picker both ask here, so what one lists the other lists too.

enum ListRules {
    /// Chats shows this many before "Show all".
    static let chatsShown = 6
    static let favoritesShown = 8
    static let tabsGroup = "__tabs"
    /// Projects under no group: the Mac draws them with no header, so does the phone.
    static let flatGroup = "__flat"
    static let looseProject = "__desktop_chat__"
}

/// What is listed under a project: the branches cut from it, then its conversations with no branch.
struct ProjectTree {
    /// Every conversation of the project but its Conductor's and that one's agents, pinned first, newest first.
    var chats: [WireChat]
    var branches: [WireWorktree]
    var loose: [WireChat]
    var isEmpty: Bool { branches.isEmpty && loose.isEmpty }
}

extension Connection {
    // MARK: Projects

    var computerProject: WireWorkspace? { visibleTree.first { $0.id == "computer" }?.workspaces.first }
    var tabProjects: [WireWorkspace] { visibleTree.first { $0.name == ListRules.tabsGroup }?.workspaces ?? [] }
    var flatGroup: WireGroup? { visibleTree.first { $0.name == ListRules.flatGroup } }
    var flatProjects: [WireWorkspace] { flatGroup?.workspaces ?? [] }
    var projectGroups: [WireGroup] {
        visibleTree.filter { $0.id != "computer" && $0.name != ListRules.tabsGroup && $0.name != ListRules.flatGroup }
    }

    /// The folders of the workspace on screen, as the Mac counts them (no browser tabs, not the Computer row).
    var projectCount: Int {
        visibleTree.filter { $0.id != "computer" }.flatMap(\.workspaces).filter { !$0.isBrowser }.count
    }

    var projectNames: [String: String] {
        var out: [String: String] = [:]
        for ws in visibleTree.flatMap(\.workspaces) { out[ws.id] = ws.isBrowser ? (ws.host ?? ws.name) : ws.name }
        return out
    }

    /// Main and its agents have their own section, as on the Mac: not in the project's chat list.
    func projectTree(_ ws: WireWorkspace) -> ProjectTree {
        let chats = visibleChats.filter { $0.workspaceId == ws.id && $0.conductor == nil }.sorted {
            $0.isPinned == $1.isPinned ? $0.updatedAt > $1.updatedAt : $0.isPinned
        }
        // One conversation is the project's own row: no list. The same rule the Mac follows.
        guard let trees = worktreeLists[ws.id] else {
            return ProjectTree(chats: chats, branches: [], loose: chats.count > 1 ? chats : [])
        }
        // Conversations with no branch of their own yet, and none of the copies git knows about. A chat
        // waiting for its first message is one of these; so is one whose copy has been merged away.
        let claimed = Set(trees.compactMap(\.chatId))
        // An archived chat takes its branch out of the list with it.
        let archived = Set(archivedChats.map(\.id))
        return ProjectTree(chats: chats, branches: trees.filter { !$0.main && !($0.chatId.map(archived.contains) ?? false) }, loose: chats.filter { !claimed.contains($0.id) })
    }

    /// The conversation a project's own row is — the one in the folder itself.
    /// Nil when there is none to name.
    func folderChat(of ws: WireWorkspace) -> WireChat? {
        let chats = projectTree(ws).chats
        if chats.contains(where: { $0.cwd != nil }) { return chats.first(where: { $0.isFolderChat }) }
        if let id = worktreeLists[ws.id]?.first(where: { $0.main })?.chatId { return chats.first { $0.id == id } }
        return chats.count == 1 ? chats.first : nil
    }

    /// What a tap on the project's row opens; nil shows its list, where "New chat" is.
    ///
    /// The Mac says which copy of the project each chat is in, so this is the same test the desktop makes on the
    /// project row: the chat whose copy IS the folder. A Mac too old to say: the worktree list already loaded, and
    /// failing that the most recent conversation. A guess, but never a new one, and never a wait.
    func chatOpened(by ws: WireWorkspace) -> WireChat? {
        let chats = projectTree(ws).chats
        if chats.contains(where: { $0.cwd != nil }) { return chats.first(where: { $0.isFolderChat }) }
        return folderChat(of: ws) ?? chats.first
    }

    // MARK: Conversations

    /// The conversations that belong to no project, newest first. Pinned ones are already under Pinned.
    var looseChats: [WireChat] {
        guard let c = computerProject else { return [] }
        return visibleChats.filter { $0.workspaceId == c.id && !$0.isPinned }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Pinned chats in the Mac's order: when each was pinned (or put in place),
    /// newest first. Sorting by last activity reshuffled them on every reply
    /// and ignored the order set on the Mac.
    var pinnedChats: [WireChat] {
        visibleChats.filter(\.isPinned).sorted { ($0.pinnedAt ?? $0.updatedAt) > ($1.pinnedAt ?? $1.updatedAt) }
    }

    /// Favorites of the workspace on screen, newest first, pinned ones left to Pinned (the Mac's list).
    var favoriteChats: [WireChat] {
        visibleChats
            .filter { $0.isFavorite && !$0.isPinned && $0.conductor == nil }
            .sorted { ($0.favoriteAt ?? 0) != ($1.favoriteAt ?? 0) ? ($0.favoriteAt ?? 0) > ($1.favoriteAt ?? 0) : ($0.title ?? "") < ($1.title ?? "") }
    }

    /// The workspace a conversation is in: its project's, or its own for a Computer-row chat.
    func spaceOf(_ chat: WireChat) -> String? {
        if chat.workspaceId == ListRules.looseProject { return chat.spaceId ?? spaces.first?.id }
        return tree.flatMap(\.workspaces).first { $0.id == chat.workspaceId }?.spaceId
    }

    // MARK: Conductors

    /// The rows to show: what the Mac's overview said, else read from the chat list (which the phone already holds,
    /// so the section is there at launch and while the Mac is away, not only after the first answer).
    /// The Mac's order is the person's (dragged in its sidebar, ⌃⌥⌘↑/↓): keep it. Rows read from the chat
    /// list alone have no order, so those put who needs you first.
    var conductorSectionRows: [WireConductorOverview] {
        let scoped = inCurrentSpace(conductorList)
        if !scoped.isEmpty { return scoped }
        return conductorRowsFromChats().sorted { ($0.needsYou, $0.working, $0.total) > ($1.needsYou, $1.working, $1.total) }
    }

    /// A Conductor's agents, in the groups its own Agents list has: the state the Mac's overview gives, else
    /// (an older Mac, or past the overview's 24) no state, under "Agents".
    func agentGroups(of row: WireConductorOverview) -> [(title: String, agents: [WireOverviewAgent])] {
        let open = chats.filter { $0.workspaceId == row.workspaceId && $0.conductor == "session" && !$0.isClosedSession && !$0.isArchived }
        let known = Dictionary((row.agents ?? []).map { ($0.chatId, $0) }, uniquingKeysWith: { a, _ in a })
        let all = open.sorted { $0.updatedAt > $1.updatedAt }.map { c in
            var a = known[c.id] ?? WireOverviewAgent(chatId: c.id, title: c.displayTitle, ticket: c.ticket, key: nil, state: "", icon: nil)
            a.title = c.displayTitle
            return a
        }
        let order: [(String, AgentGroup)] = [("needs-you", .needsYou), ("working", .working), ("later", .later),
                                             ("waiting", .idle), ("ready", .ready), ("done", .done), ("idle", .stopped)]
        var out = order.compactMap { state, group -> (title: String, agents: [WireOverviewAgent])? in
            let mine = all.filter { $0.state == state }
            return mine.isEmpty ? nil : (title: group.label, agents: mine)
        }
        let states = Set(order.map(\.0))
        let rest = all.filter { !states.contains($0.state) }
        if !rest.isEmpty { out.append((title: out.isEmpty ? "Agents" : "More agents", agents: rest)) }
        return out
    }
}
