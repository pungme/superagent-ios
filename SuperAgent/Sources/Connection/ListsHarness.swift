import Foundation

#if DEBUG
/// `-macLists 0`: the same lists from a Mac from before this package. `-macLists 1` with `-sidebarHarness`: a stand-in Mac for package C. Chats have their own copies, one chat and one
/// project are archived, and what is kept, thrown away, moved or deleted stays so.
/// `-branchUnread`: the Mac cannot read a branch. `-chatClash`: Keep clashes. `-chatWorking`: the agent is at work. `-projectBusy`: a project will not archive.
/// `-changesLoose`: a folder of repos with a repository and notes beside them. `-changesForeign`: the copy is on main.
struct ListsHarness {
    var done: Set<String> = []
    var archivedAt: [String: Double] = [:]
    /// Opened on the Mac while the iPad's own change was on its way.
    var macWindows: [String] = []
    var asked: [String: JSONValue] = [:]
    var ahead: [String: WireAheadBehind] = ["w-site": .init(ahead: 2, behind: 0), "w-ios": .init(ahead: 1, behind: 3)]
}

extension Connection {
    func seedHarnessLists(level: Int) {
        info?.packages = level > 0 ? .init(lists: level) : nil
        if !tree.flatMap(\.workspaces).contains(where: { $0.id == "w-site" }) { seedRealShapeBranches() }
        guard level > 0 else { return }
        let now = Date().timeIntervalSince1970 * 1000
        for i in chats.indices where chats[i].conductor == nil && chats[i].workspaceId != "__desktop_chat__" {
            if chats[i].id == "c6" { chats[i].cwd = "/Users/you/landing-page/.worktrees/wt-footer" } else if chats[i].cwd == nil { chats[i].cwd = "" }
        }
        // Real-shaped data carries no archive: its oldest plain chat and its last project stand in for one.
        let plain = chats.filter { $0.conductor == nil && !$0.isPinned && !$0.isFavorite && $0.id != "c6" }.min { $0.updatedAt < $1.updatedAt }
        if let i = chats.firstIndex(where: { $0.id == plain?.id }) { chats[i].archived = true; listsState.harness.archivedAt[chats[i].id] = now - 86_400_000 }
        if let g = tree.indices.last, let w = tree[g].workspaces.lastIndex(where: { !$0.isBrowser && !$0.isComputer }), tree[g].workspaces.count > 1 {
            tree[g].workspaces[w].archived = true
            listsState.harness.archivedAt[tree[g].workspaces[w].id] = now - 3 * 86_400_000
        }
        for ws in tree.flatMap(\.workspaces) where ws.id == "w-site" {
            worktreeLists[ws.id] = [
                WireWorktree(path: ws.path, branch: "main", main: true, chatId: "c1"),
                WireWorktree(path: "/Users/you/landing-page/.worktrees/wt-footer", branch: "superagent/darken-the-footer", main: false, base: "main", chatId: "c6"),
                WireWorktree(path: "/Users/you/landing-page/.worktrees/wt-old", branch: "superagent/old-pricing-table", main: false, base: "main")
            ]
        }
    }

    /// Real-shaped data names projects and chats only: its first small project without a Conductor gets branches and commits to push, and a few
    /// projects a group of their own, so that every kind of row is there to look at.
    private func seedRealShapeBranches() {
        func plain(_ ws: WireWorkspace) -> [WireChat] { chats.filter { $0.workspaceId == ws.id && $0.conductor == nil }.sorted { $0.updatedAt > $1.updatedAt } }
        guard let g = tree.lastIndex(where: { $0.workspaces.count > 12 }) else { return }
        // The loose chats came as a project, and hundreds of rows would only be scrolled past: each project keeps its latest.
        tree[g].workspaces.removeAll { $0.id == "__desktop_chat__" }
        let latest = Set(tree[g].workspaces.flatMap { plain($0).prefix(3).map(\.id) })
        chats.removeAll { $0.conductor == nil && !$0.isPinned && !$0.isFavorite && !latest.contains($0.id) }
        let picked = Array(tree[g].workspaces[8..<12])
        tree[g].workspaces.removeAll { picked.contains($0) }
        tree.append(WireGroup(id: "real-clients", name: "Clients", color: "#fff", workspaces: picked))
        guard let ws = tree[g].workspaces.first(where: { ws in !ws.isComputer && (2...12).contains(plain(ws).count) && !chats.contains { $0.workspaceId == ws.id && $0.conductor != nil } }) else { return }
        listsState.harness.ahead = [ws.id: WireAheadBehind(ahead: 2, behind: 1)]
        let own = Array(plain(ws).prefix(2))
        worktreeLists[ws.id] = [WireWorktree(path: ws.path, branch: "main", main: true)] + own.enumerated().map { i, c in
            WireWorktree(path: ws.path + "/.worktrees/wt-\(i)", branch: c.title.map { $0.lowercased().split(separator: " ").prefix(4).joined(separator: "-") }, main: false, base: "main", chatId: c.id)
        } + [WireWorktree(path: ws.path + "/.worktrees/wt-old", branch: "old-pricing-table", main: false, base: "main")]
        for i in chats.indices { if let n = own.firstIndex(where: { $0.id == chats[i].id }) { chats[i].cwd = ws.path + "/.worktrees/wt-\(n)" } }
    }

    func harnessLists(_ method: String, _ p: [String: JSONValue]) async throws -> Data {
        try await Task.sleep(for: .milliseconds(120))
        let args = ProcessInfo.processInfo.arguments
        func s(_ k: String) -> String { if case let .string(v)? = p[k] { return v }; return "" }
        func say<T: Encodable>(_ v: T) throws -> Data { try JSONEncoder().encode(v) }
        let h = listsState.harness
        switch method {
        case "chat.archive", "lists.archiveProject":
            if method == "lists.archiveProject", args.contains("-projectBusy") {
                throw RpcError(code: "unavailable", message: "“Tighten the hero copy” is still working. Wait until it is done, or stop it first.")
            }
            var id = s("workspaceId")
            if case let .array(ids)? = p["chatIds"], case let .string(v)? = ids.first { id = v }
            listsState.harness.archivedAt[id] = Date().timeIntervalSince1970 * 1000
            return try say(["ok": true])
        case "lists.archived":
            return try say(WireArchive(chats: h.archivedAt.map { .init(id: $0.key, archivedAt: $0.value) },
                                       projects: h.archivedAt.map { id, at in .init(id: id, archivedAt: at, chats: chats.filter { $0.workspaceId == id }.count) }))
        case "lists.changes":
            if h.done.contains(s("chatId")) { return try say(WireChatChanges(state: "none", base: "main", commits: 0, files: [], total: 0, rev: "0")) }
            if args.contains("-changesForeign") {
                return try say(WireChatChanges(state: "unknown", base: "dev", commits: 2, files: [], total: 0, rev: "r",
                    why: "This chat's copy is on “main”, not on “darken-the-footer”, the branch it was made with, so “main” itself would be moved back. Ask its agent to switch to the chat's own branch first."))
            }
            if args.contains("-changesLoose") {
                let paths = ["web/src/components/Footer.tsx", "tool (a git repository of its own)", "tool/README.md", "tool/src/convert.ts", "notes/launch/plan.md"]
                return try say(WireChatChanges(state: "changes", base: "main", commits: 1, files: paths.map { .init(path: $0, how: "added") }, total: 5, rev: "r1"))
            }
            return try say(WireChatChanges(state: "changes", base: "main", commits: 2, files: [
                .init(path: "src/components/Footer.tsx", how: "changed"), .init(path: "src/styles/footer.css", how: "changed"),
                .init(path: "src/styles/tokens-dark.css", how: "added"), .init(path: "public/footer-old.svg", how: "deleted")
            ], total: 4, rev: "r1", working: args.contains("-chatWorking") ? true : nil))
        case "lists.keepChanges":
            if args.contains("-chatClash") {
                return try say(WireKeepResult(kept: false, why: "These changes clash with the project as it is now: the same lines were changed there, by other work or by an earlier Keep from this chat. Ask the agent in this chat to resolve it, then keep again. Nothing was changed.", clash: true))
            }
            listsState.harness.done.insert(s("chatId"))
            return try say(WireKeepResult(kept: true))
        case "lists.throwChanges":
            if args.contains("-changesLoose") {
                return try say(WireThrowResult(thrown: false, why: "tool in this chat is a git repository of its own, and its history may be nowhere else. Nothing was thrown away. Move it out of the chat's copy on the Mac first."))
            }
            listsState.harness.done.insert(s("chatId"))
            return try say(WireThrowResult(thrown: true))
        case "lists.aheadBehind":
            return try say(h.ahead)
        case "lists.branchInfo":
            if s("branch") == "main" { return try say(WireBranchLoss(branch: "main", base: nil, commits: 0, subjects: [], unsaved: 0, rev: "r", refused: "main is the project's main line. It is never deleted from here.")) }
            if args.contains("-branchUnread") {
                return try say(WireBranchLoss(branch: s("branch"), base: "spring-sale", commits: 0, subjects: [], unsaved: 0, rev: "r",
                                              refused: "The branch it was started from, “spring-sale”, no longer exists, so the Mac can't tell what would be lost with \(s("branch")). It is not deleted from here.", unknown: true))
            }
            return try say(WireBranchLoss(branch: s("branch"), base: "main", commits: 2, subjects: ["Pricing table: three tiers side by side", "Pricing table: yearly switch"],
                                          unsaved: 1, folder: "/Users/you/landing-page/.worktrees/wt-old", rev: "r", canMerge: true))
        case "lists.mergeBranch", "lists.deleteBranch":
            worktreeLists[s("workspaceId")]?.removeAll { $0.branch == s("branch") }
            return try method == "lists.mergeBranch" ? say(WireKeepResult(kept: true)) : say(WireThrowResult(thrown: true))
        case "lists.saveSplit":
            listsState.harness.asked = p
            var ids: [JSONValue] = []
            if case let .array(v)? = p["chatIds"] { ids = v }
            return try say(["id": .string(s("id").isEmpty ? "split-ipad" : s("id")), "chatIds": .array(ids + h.macWindows.map { .string($0) })] as [String: JSONValue])
        default:
            return try say(["ok": true])
        }
    }
}
#endif
