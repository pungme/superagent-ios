import Foundation
import Testing
@testable import SuperAgent

/// Package C: what is archived, your own order, a split shared with the Mac, and the words before anything is lost.
@MainActor
struct ListsPackageTests {
    private func ws(_ id: String, archived: Bool? = nil, kind: String = "app") -> WireWorkspace {
        var w = WireWorkspace(id: id, name: id, path: "/" + id, kind: kind, status: .idle)
        w.archived = archived
        return w
    }
    private func chat(_ id: String, _ ws: String, archived: Bool? = nil, live: Bool = false, conductor: String? = nil) -> WireChat {
        var c = WireChat(id: id, workspaceId: ws, title: id, updatedAt: 10, live: live, conductor: conductor)
        c.archived = archived
        return c
    }
    private func group(_ id: String, _ name: String, _ w: [WireWorkspace]) -> WireGroup { WireGroup(id: id, name: name, color: "#fff", workspaces: w) }

    // MARK: Archive

    @Test func anArchivedProjectLeavesTheListsWithItsChats() {
        let s = ArchiveSplit(tree: [group("g", "Work", [ws("a"), ws("b", archived: true)])],
                             chats: [chat("1", "a"), chat("2", "a", archived: true), chat("3", "b"), chat("4", "b", archived: true)])
        #expect(s.tree[0].workspaces.map(\.id) == ["a"])
        #expect(s.chats.map(\.id) == ["1"])
        #expect(s.archivedProjects.map(\.id) == ["b"])
        #expect(s.archivedChats.map(\.id) == ["2"], "a chat of an archived project comes back with it, not by itself")
    }

    @Test func theMarkIsReadFromTheMac() throws {
        let c = try JSONDecoder().decode(WireChat.self, from: Data(#"{"id":"1","workspaceId":"a","updatedAt":1,"live":false,"archived":true}"#.utf8))
        #expect(c.isArchived)
        let old = try JSONDecoder().decode(WireChat.self, from: Data(#"{"id":"1","workspaceId":"a","updatedAt":1,"live":false}"#.utf8))
        #expect(!old.isArchived)
    }

    @Test func archiveAndBackOnAConnection() async throws {
        let c = Connection.sidebarHarness()
        c.info?.packages = .init(lists: 1)
        try await c.setArchived(projectId: "w-api", true)
        #expect(!c.visibleTree.flatMap(\.workspaces).contains { $0.id == "w-api" })
        #expect(!c.visibleChats.contains { $0.workspaceId == "w-api" })
        #expect(c.archivedProjects.map(\.id) == ["w-api"])
        try await c.setArchived(projectId: "w-api", false)
        #expect(c.visibleTree.flatMap(\.workspaces).contains { $0.id == "w-api" })
        #expect(c.visibleChats.contains { $0.workspaceId == "w-api" })
    }

    @Test func anOlderMacOffersNothingNew() {
        let c = Connection.sidebarHarness()
        #expect(c.listsLevel == 0)
        #expect(!c.canArchive(chat("1", "a")))
        #expect(c.canArchive(chat("1", "a", archived: true)), "chat.archive is older than the package: it can still come back")
        #expect(PaletteAct.offered(chat: chat("1", "a"), project: ws("a"), hasConductor: true, canRemoveConductor: false, lists: 0).isEmpty)
    }

    // MARK: Order

    private var tree: [WireGroup] {
        [group("computer", "Computer", [ws("c", kind: "desktop")]), group("w", "Work", [ws("a"), ws("b")]), group("tabs", "__tabs", [ws("t", kind: "browser")]),
         group("flat", "__flat", [ws("x"), ws("y")]), group("h", "Hobby", [ws("z")])]
    }
    // 0 (no group) 1 x 2 y 3 Work 4 a 5 b 6 Hobby 7 z

    @Test func theListIsGroupsWithTheirProjects() {
        #expect(ArrangeRules.rows(tree).map(\.id) == ["group:flat", "project:x", "project:y", "group:w", "project:a", "project:b", "group:h", "project:z"])
    }

    @Test func aDragSaysWhereItWent() {
        let r = ArrangeRules.rows(tree)
        #expect(ArrangeRules.move(r, from: 5, to: 4) == .project("b", group: "w", before: "a"))
        #expect(ArrangeRules.move(r, from: 1, to: 6) == .project("x", group: "w", before: nil))
        #expect(ArrangeRules.move(r, from: 1, to: 8) == .project("x", group: "h", before: nil))
        #expect(ArrangeRules.move(r, from: 7, to: 0) == .project("z", group: "flat", before: "x"))
        #expect(ArrangeRules.move(r, from: 2, to: 3) == nil)
        #expect(ArrangeRules.move(r, from: 4, to: 3) == .project("a", group: "flat", before: nil))
        #expect(ArrangeRules.move(r, from: 6, to: 1) == .group("h", before: "w"))
        #expect(ArrangeRules.move(r, from: 3, to: 8) == .group("w", before: nil))
        #expect(ArrangeRules.move(r, from: 3, to: 5) == nil, "into its own projects")
        #expect(ArrangeRules.move(r, from: 0, to: 5) == nil)
    }

    @Test func theListShowsItAtOnce() {
        let moved = ArrangeRules.apply(.project("x", group: "w", before: "b"), to: tree)
        #expect(moved.first { $0.id == "w" }?.workspaces.map(\.id) == ["a", "x", "b"])
        #expect(moved.first { $0.id == "flat" }?.workspaces.map(\.id) == ["y"])
        #expect(ArrangeRules.apply(.group("h", before: "w"), to: tree).map(\.id) == ["computer", "h", "w", "tabs", "flat"])
    }

    // MARK: Split

    @Test func theWindowsFollowTheMac() {
        let split = WireSplit(id: "s", name: nil, tiles: ["1", "2"].map { .init(workspaceId: "a", chatId: $0) })
        #expect(SplitLink.follow(windows: ["1", "2"], id: "s", splits: [split], unsaved: false) == .keep)
        #expect(SplitLink.follow(windows: ["1", "3"], id: "s", splits: [split], unsaved: false) == .take(["1", "2"]))
        #expect(SplitLink.follow(windows: ["1", "3"], id: "s", splits: [split], unsaved: true) == .keep, "the iPad's own change is on its way")
        #expect(SplitLink.follow(windows: ["1", "2"], id: "s", splits: [], unsaved: false) == .gone)
        #expect(SplitLink.follow(windows: ["1", "2"], id: nil, splits: [], unsaved: false) == .keep)
        #expect(!SplitLink.fits(split, shown: 1), "a chat this iPad cannot show must not be closed on the Mac")
    }

    @Test func aSplitMadeHereIsTheMacsToo() async throws {
        let c = Connection.sidebarHarness()
        c.info?.packages = .init(lists: 1)
        c.sharedSplitId = nil
        c.listsState.splitWanted = ["c1", "c2"]
        await c.saveSplit()
        #expect(c.sharedSplitId == "split-ipad")
        #expect(c.splits.first?.tiles.map(\.chatId) == ["c1", "c2"])
        #expect(c.listsState.splitWanted == nil)
        c.endSharedSplit(was: ["c1", "c2"])
        #expect(c.splits.isEmpty && c.sharedSplitId == nil)
    }

    /// Review of #684: saving replaced the Mac's windows, so one opened there meanwhile was closed.
    @Test func aWindowOpenedOnTheMacMeanwhileStays() async throws {
        let c = Connection.sidebarHarness()
        c.info?.packages = .init(lists: 1)
        c.sharedSplitId = "s"
        c.splits = [WireSplit(id: "s", name: nil, tiles: ["c1", "c2"].map { .init(workspaceId: "w-site", chatId: $0) })]
        c.listsState.harness.macWindows = ["c4"]
        c.listsState.splitWanted = ["c1", "c3"]
        c.listsState.splitBase = ["c1", "c2"]
        await c.saveSplit()
        #expect(c.listsState.harness.asked["was"] == .array([.string("c1"), .string("c2")]), "the Mac needs what the iPad knew")
        #expect(SplitLink.follow(windows: ["c1", "c3"], id: c.sharedSplitId, splits: c.splits, unsaved: false) == .take(["c1", "c3", "c4"]))
        #expect(c.listsState.splitAnswers == 1, "the windows look again even when the list had come first")
        c.sharedSplitId = nil
    }

    // MARK: Words

    @Test func whatIsLostIsCounted() {
        let c = WireChatChanges(state: "changes", base: "main", commits: 2, files: ["a/1.ts", "2.ts", "3.ts"].map { .init(path: $0, how: "changed") }, total: 5, rev: "r")
        #expect(ListsWords.throwAway(c) == "This chat's changes to 5 files and 2 commits are lost: 1.ts, 2.ts, 3.ts and 2 more. They can't be brought back. The chat stays.")
        #expect(ListsWords.deleteBranch(WireBranchLoss(branch: "x", base: "main", commits: 1, subjects: [], unsaved: 2, rev: "r"))
                == "This loses 1 commit that is not in main and 2 files never committed. It can't be brought back.")
        #expect(ListsWords.deleteBranch(WireBranchLoss(branch: "x", base: "main", commits: 0, subjects: [], unsaved: 0, rev: "r")) == "Nothing is lost: everything on it is in main.")
    }

    @Test func aheadAndBehind() {
        #expect(WireAheadBehind(ahead: 2, behind: 1).mark == "↑2 ↓1")
        #expect(WireAheadBehind(ahead: 0, behind: 0).mark == nil)
    }

    // MARK: Smaller actions

    @Test func unreadByHand() {
        let u = Unread(machineId: "lists-" + UUID().uuidString)
        let c = chat("1", "a")
        u.markSeen(c)
        #expect(!u.isUnread(c))
        u.markUnread(c)
        #expect(u.isUnread(c))
        u.note([c])
        #expect(u.isUnread(c), "the next list from the Mac does not read it for you")
    }

    @Test func commandKKnowsWhatIsOnScreen() {
        let live = chat("1", "a", live: true)
        #expect(PaletteAct.offered(chat: live, project: ws("a"), hasConductor: false, canRemoveConductor: true, lists: 1)
                == [.stop(live), .startConductor(ws("a")), .archiveChat(live), .archiveProject(ws("a"))])
        let main = chat("m", "a", conductor: "main")
        #expect(PaletteAct.offered(chat: main, project: ws("a"), hasConductor: true, canRemoveConductor: true, lists: 1)
                == [.removeConductor(ws("a")), .archiveProject(ws("a"))])
        let found = CommandPaletteModel.items(query: "archive", chats: [], workspaces: [], current: nil, acts: [.archiveChat(live)])
        #expect(found.map(\.id) == ["act:archive-chat"])
    }

    @Test func noTwoShortcutsShareAKey() {
        #expect(Set(Shortcut.all.map(\.keys)).count == Shortcut.all.count)
        #expect(Shortcut.step([1, 2, 3], from: 3, by: 1) == 1)
        #expect(Shortcut.step([1, 2, 3], from: nil, by: -1) == 3)
    }
}
