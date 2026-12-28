import Foundation
import Observation

/// Phone work package C. Lists and branches: tidy projects and chats from the phone (rows 6, 9, 28 to 31).
/// The Mac's side is desktop `main/companion/lists-rpc.ts`.

/// What a menu asked to show. A menu cannot hold a sheet, so it is put here and shown over the whole app (ListsLayer).
enum ListsSheet: Identifiable, Hashable {
    case archive
    case changes(chatId: String)
    case arrange
    case branch(workspaceId: String, name: String)
    case removeConductor(WireRemovePreview)
    case shortcuts

    var id: String {
        switch self {
        case .archive: "archive"
        case let .changes(chatId): "changes:" + chatId
        case .arrange: "arrange"
        case let .branch(ws, name): "branch:\(ws):\(name)"
        case let .removeConductor(p): "conductor:" + p.workspaceId
        case .shortcuts: "shortcuts"
        }
    }
}

/// "Archived “Darken the footer”", with Undo, for a few seconds.
struct ListsNote: Equatable {
    enum Undo: Equatable { case chat(String), project(String), conductor(String) }
    var text: String
    var undo: Undo?
    var at = Date()
}

/// What this package keeps while the app runs. An extension cannot hold properties of its own, so
/// they go here and `Connection.listsState` holds the one copy.
@MainActor
@Observable
final class ListsState {
    var sheet: ListsSheet?
    var note: ListsNote?
    var error: String?
    /// The chat whose Clear waits for a yes.
    var clearing: WireChat?
    var archive: WireArchive?
    /// Commits to push and to pull, per project, as of the Mac's last fetch.
    var aheadBehind: [String: WireAheadBehind] = [:]

    // The split on this iPad, as one of the Mac's (SplitLink).
    /// The windows the Mac has not saved yet; nil when it has them all.
    @ObservationIgnored var splitWanted: [String]?
    /// The windows both had before that change, so that the Mac can tell what was opened or closed over there since.
    @ObservationIgnored var splitBase: [String]?
    @ObservationIgnored var splitSaving = false
    /// Goes up when the Mac has answered: what it says now is for the windows here to follow.
    var splitAnswers = 0
    #if DEBUG
    @ObservationIgnored var harness = ListsHarness()
    #endif
}

extension Connection {
    /// How much of this package the Mac answers (`machine.packages.lists`). 0 from a Mac from before:
    /// show nothing of it and ask nothing.
    var listsLevel: Int { info?.packages?.lists ?? 0 }

    /// `lists.*` and `chat.archive`, through one door, so the harness's stand-in Mac answers them too.
    private func lists<T: Decodable>(_ method: String, _ params: [String: JSONValue] = [:], as type: T.Type = JSONValue.self) async throws -> T {
        #if DEBUG
        if machine.id == "harness" {
            let data = try await harnessLists(method, params)
            return try JSONDecoder().decode(T.self, from: data)
        }
        #endif
        return try await rpc(method, .object(params), as: T.self)
    }

    // MARK: Archive

    /// Only a chat of the person's own: a Conductor and its agents have Close and Remove.
    func canArchive(_ chat: WireChat) -> Bool { chat.conductor == nil && (listsLevel >= 1 || chat.isArchived) }

    func setArchived(chatId: String, _ on: Bool) async throws {
        _ = try await lists("chat.archive", ["chatIds": .array([.string(chatId)]), "archived": .bool(on)])
        chats = chats.map { var c = $0; if c.id == chatId { c.archived = on ? true : nil }; return c }
    }

    func setArchived(projectId: String, _ on: Bool) async throws {
        _ = try await lists("lists.archiveProject", ["workspaceId": .string(projectId), "archived": .bool(on)])
        tree = tree.map { g in
            var g = g
            for i in g.workspaces.indices where g.workspaces[i].id == projectId { g.workspaces[i].archived = on ? true : nil }
            return g
        }
    }

    /// When each was archived. An older Mac does not say; the Archive then sorts by last activity.
    func loadArchive() async {
        guard listsLevel >= 1 else { return }
        if let a = try? await lists("lists.archived", as: WireArchive.self) { listsState.archive = a }
    }

    // MARK: A chat's changes

    func chatChanges(_ chatId: String) async throws -> WireChatChanges {
        try await lists("lists.changes", ["chatId": .string(chatId)], as: WireChatChanges.self)
    }
    func keepChanges(_ chatId: String) async throws -> WireKeepResult {
        let r = try await lists("lists.keepChanges", ["chatId": .string(chatId)], as: WireKeepResult.self)
        // One more commit in the project: its count says so at once.
        Task { await loadAheadBehind() }
        return r
    }
    /// `rev`: the changes the person was shown. More than those, and the Mac refuses.
    func throwChanges(_ chatId: String, rev: String) async throws -> WireThrowResult {
        try await lists("lists.throwChanges", ["chatId": .string(chatId), "rev": .string(rev)], as: WireThrowResult.self)
    }

    // MARK: Order

    func moveProject(_ id: String, group: String, before: String?) async throws {
        _ = try await lists("lists.moveProject", ["workspaceId": .string(id), "groupId": .string(group), "before": before.map { .string($0) } ?? .null])
    }
    func moveGroup(_ id: String, before: String?) async throws {
        _ = try await lists("lists.moveGroup", ["groupId": .string(id), "before": before.map { .string($0) } ?? .null])
    }

    // MARK: Smaller actions

    func loadAheadBehind() async {
        guard listsLevel >= 1 else { return }
        if let r = try? await lists("lists.aheadBehind", as: [String: WireAheadBehind].self), r != listsState.aheadBehind { listsState.aheadBehind = r }
    }

    func clearChat(_ chatId: String) async throws {
        _ = try await lists("lists.clearChat", ["chatId": .string(chatId)])
    }

    func branchLoss(_ workspaceId: String, _ branch: String) async throws -> WireBranchLoss {
        try await lists("lists.branchInfo", ["workspaceId": .string(workspaceId), "branch": .string(branch)], as: WireBranchLoss.self)
    }
    /// `into`: the branch the person was told it lands on; on another one now, the Mac refuses.
    func mergeBranch(_ workspaceId: String, _ branch: String, into: String?) async throws -> WireKeepResult {
        var params: [String: JSONValue] = ["workspaceId": .string(workspaceId), "branch": .string(branch)]
        if let into { params["into"] = .string(into) }
        let r = try await lists("lists.mergeBranch", params, as: WireKeepResult.self)
        await loadWorktrees()
        Task { await loadAheadBehind() }
        return r
    }
    func deleteBranch(_ workspaceId: String, _ branch: String, rev: String) async throws -> WireThrowResult {
        let r = try await lists("lists.deleteBranch", ["workspaceId": .string(workspaceId), "branch": .string(branch), "rev": .string(rev)], as: WireThrowResult.self)
        await loadWorktrees()
        return r
    }

    // MARK: The split, shared with the Mac

    private var splitKey: String { "split.shared." + machine.id }
    /// Which of the Mac's splits the iPad's windows are; nil when they are only the iPad's.
    var sharedSplitId: String? {
        get { UserDefaults.standard.string(forKey: splitKey) }
        set { UserDefaults.standard.set(newValue, forKey: splitKey) }
    }

    /// The person changed the windows from `before`: the Mac's split follows, or a new one is made there.
    func shareSplit(_ chatIds: [String], from before: [String]) {
        guard listsLevel >= 1, chatIds.count >= 2 else { return }
        if listsState.splitWanted == nil { listsState.splitBase = before }
        listsState.splitWanted = chatIds
        Task { await saveSplit() }
    }

    /// Sends what the Mac does not have yet. Also asked when the link comes back.
    func saveSplit() async {
        let s = listsState
        guard !s.splitSaving else { return }
        s.splitSaving = true
        defer { s.splitSaving = false }
        struct R: Decodable { var id: String?; var gone: Bool?; var chatIds: [String]? }
        while let wanted = s.splitWanted {
            var params: [String: JSONValue] = ["chatIds": .array(wanted.map { .string($0) })]
            if let id = sharedSplitId {
                params["id"] = .string(id)
                if let base = s.splitBase { params["was"] = .array(base.map { .string($0) }) }
            }
            do {
                let r = try await lists("lists.saveSplit", params, as: R.self)
                // Taken apart on the Mac meanwhile: these windows stay, and are the iPad's own.
                sharedSplitId = r.id
                s.splitBase = wanted
                if s.splitWanted == wanted || r.id == nil { s.splitWanted = nil }
                // With what was opened on the Mac meanwhile: the windows here take that over (SplitLink.follow).
                if let id = r.id { keepSplit(id, r.chatIds ?? wanted) }
                if s.splitWanted == nil { s.splitAnswers += 1 }
            } catch {
                // No link: kept for when it is back. Refused: asking again would not help.
                if let e = error as? RpcError, !["timeout", RpcError.dropped, RpcError.notConnected.code].contains(e.code), s.splitWanted == wanted { s.splitWanted = nil; s.splitAnswers += 1 }
                return
            }
        }
    }

    /// The last window but one was closed: there is no split any more, on either.
    func endSharedSplit(was: [String]) {
        listsState.splitWanted = nil
        guard let id = sharedSplitId else { return }
        sharedSplitId = nil
        splits.removeAll { $0.id == id }
        Task { _ = try? await lists("lists.removeSplit", ["id": .string(id), "was": .array(was.map { .string($0) })]) }
    }

    private func keepSplit(_ id: String, _ chatIds: [String]) {
        let tiles = chatIds.map { id in WireSplit.Tile(workspaceId: chats.first { $0.id == id }?.workspaceId ?? "", chatId: id) }
        if let i = splits.firstIndex(where: { $0.id == id }) { splits[i].tiles = tiles } else { splits.insert(WireSplit(id: id, name: nil, tiles: tiles), at: 0) }
    }
}
