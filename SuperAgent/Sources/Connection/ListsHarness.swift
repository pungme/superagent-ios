import Foundation

#if DEBUG
/// `-macLists 1` with `-sidebarHarness`: a stand-in Mac for package C. Chats have their own copies, one chat and one
/// project are archived, and what is kept, thrown away, moved or deleted stays so.
/// `-chatClash`: Keep clashes. `-chatWorking`: the agent is at work. `-projectBusy`: a project will not archive.
struct ListsHarness {
    var done: Set<String> = []
    var archivedAt: [String: Double] = [:]
}

extension Connection {
    func seedHarnessLists(level: Int) {
        info?.packages = .init(lists: level)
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
            listsState.harness.done.insert(s("chatId"))
            return try say(WireThrowResult(thrown: true))
        case "lists.aheadBehind":
            return try say(["w-site": WireAheadBehind(ahead: 2, behind: 0), "w-ios": WireAheadBehind(ahead: 1, behind: 3)])
        case "lists.branchInfo":
            if s("branch") == "main" { return try say(WireBranchLoss(branch: "main", base: nil, commits: 0, subjects: [], unsaved: 0, rev: "r", refused: "main is the project's main line. It is never deleted from here.")) }
            return try say(WireBranchLoss(branch: s("branch"), base: "main", commits: 2, subjects: ["Pricing table: three tiers side by side", "Pricing table: yearly switch"],
                                          unsaved: 1, folder: "/Users/you/landing-page/.worktrees/wt-old", rev: "r", canMerge: true))
        case "lists.mergeBranch", "lists.deleteBranch":
            worktreeLists[s("workspaceId")]?.removeAll { $0.branch == s("branch") }
            return try method == "lists.mergeBranch" ? say(WireKeepResult(kept: true)) : say(WireThrowResult(thrown: true))
        case "lists.saveSplit":
            return try say(["id": s("id").isEmpty ? "split-ipad" : s("id")])
        default:
            return try say(["ok": true])
        }
    }
}
#endif
