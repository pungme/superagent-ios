import XCTest
@testable import SuperAgent

/// The share sheet's list: the app's own, from the same files and by the same rules, and where it sends.
@MainActor
final class ShareListTests: XCTestCase {
    private func machine() -> PairedMachine {
        PairedMachine(id: "list-\(UUID().uuidString)", name: "MacBook Pro", relay: "wss://example.invalid", deviceId: "d",
                      secret: Data(repeating: 7, count: 32), token: "t", pairedAt: .now)
    }
    private func chat(_ id: String, _ ws: String, _ title: String, _ at: Double, _ change: (inout WireChat) -> Void = { _ in }) -> WireChat {
        var c = WireChat(id: id, workspaceId: ws, title: title, updatedAt: at, live: false)
        change(&c)
        return c
    }

    /// Two workspaces, a group, a browser tab, branches, loose chats, a Conductor with agents.
    private var tree: [WireGroup] {
        func ws(_ id: String, _ name: String, _ space: String, kind: String = "code") -> WireWorkspace {
            WireWorkspace(id: id, name: name, path: "/" + name, kind: kind, status: .idle, spaceId: space)
        }
        return [
            WireGroup(id: "computer", name: "Computer", color: "", workspaces: [WireWorkspace(id: "__desktop_chat__", name: "Computer", path: "", kind: "desktop", status: .idle)]),
            WireGroup(id: "t", name: "__tabs", color: "", workspaces: [ws("w-tab", "Tab", "work", kind: "browser")]),
            WireGroup(id: "f", name: "__flat", color: "", workspaces: [ws("w-portal", "wepush-portal", "work"), ws("w-app", "wepush-app", "work"), ws("w-site", "landing", "hobby")]),
            WireGroup(id: "g", name: "Clients", color: "", workspaces: [ws("w-shop", "shop", "work")]),
        ]
    }
    private var chats: [WireChat] {
        [chat("m-portal", "w-portal", "Main", 100) { $0.conductor = "main" },
         chat("a1", "w-portal", "Fix header", 900) { $0.conductor = "session"; $0.ticket = 12 },
         chat("a2", "w-portal", "Old agent", 950) { $0.conductor = "session"; $0.closed = true },
         chat("root", "w-portal", "Portal work", 300) { $0.cwd = "" },
         chat("branch", "w-portal", "Invoices", 400) { $0.cwd = "/wt/invoices" },
         chat("app", "w-app", "App work", 500) { $0.cwd = "" },
         chat("shop", "w-shop", "Shop work", 510) { $0.cwd = "/wt/shop"; $0.pinned = true; $0.pinnedAt = 5 },
         chat("fav", "w-app", "Liked", 520) { $0.cwd = "/wt/liked"; $0.favorite = true; $0.favoriteAt = 9 },
         chat("m-site", "w-site", "Main", 800) { $0.conductor = "main" },
         chat("site", "w-site", "Site", 990) { $0.cwd = "" },
         chat("loose", "__desktop_chat__", "Groceries", 700) { $0.spaceId = "work" },
         chat("loose-hobby", "__desktop_chat__", "Guitar", 710) { $0.spaceId = "hobby" }]
    }
    private let spaces = WireSpaces(spaces: [
        WireSpace(id: "work", name: "WePush", position: 0, icon: .init(kind: "letters", text: "W")),
        WireSpace(id: "hobby", name: "Hobby", position: 1, icon: .init(kind: "letters", text: "H"))], active: "work")

    /// What the app keeps, written where it writes it.
    private func keep(_ m: PairedMachine) async throws {
        OfflineCache.save(m.id, "tree", tree)
        OfflineCache.save(m.id, "chats", chats)
        OfflineCache.save(m.id, "spaces", spaces)
        OfflineCache.save(m.id, "worktrees", ["w-portal": [
            WireWorktree(path: "/wepush-portal", branch: "main", main: true, chatId: "root"),
            WireWorktree(path: "/wt/invoices", branch: "invoices", main: false, chatId: "branch"),
            WireWorktree(path: "/wt/empty", branch: "empty", main: false)]])
        var row = WireConductorOverview(workspaceId: "w-portal", name: "wepush-portal", mainChatId: "m-portal", total: 1, needsYou: 1, working: 0)
        row.agents = [WireOverviewAgent(chatId: "a1", title: "Fix header", ticket: 12, key: nil, state: "needs-you", icon: nil)]
        OfflineCache.save(m.id, "conductors", [row, WireConductorOverview(workspaceId: "w-site", name: "landing", mainChatId: "m-site", total: 0, needsYou: 0, working: 0)])
        for _ in 0..<100 {
            if OfflineCache.load(m.id, "conductors", as: [WireConductorOverview].self) != nil, OfflineCache.load(m.id, "chats", as: [WireChat].self) != nil,
               OfflineCache.load(m.id, "worktrees", as: [String: [WireWorktree]].self) != nil, OfflineCache.load(m.id, "tree", as: [WireGroup].self) != nil,
               OfflineCache.load(m.id, "spaces", as: WireSpaces.self) != nil { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("the list was not kept")
    }

    /// One line per row, as the list draws them.
    private func outline(_ c: Connection) -> [String] {
        var out = c.conductorSectionRows.map { "conductor " + $0.name }
        out += c.pinnedChats.map { "pinned " + $0.id } + c.favoriteChats.map { "favorite " + $0.id } + c.looseChats.map { "chat " + $0.id }
        for ws in c.tabProjects + c.flatProjects + c.projectGroups.flatMap(\.workspaces) {
            let t = c.projectTree(ws)
            out.append("project \(ws.name) -> \(c.chatOpened(by: ws)?.id ?? "its list")")
            out += t.branches.map { "  branch " + ($0.chatId ?? "none") } + t.loose.map { "  loose " + $0.id }
        }
        return out
    }

    func testTheSheetListsWhatTheAppLists() async throws {
        let m = machine()
        defer { OfflineCache.remove(m.id) }
        try await keep(m)
        let app = Connection(machine: m)
        app.conductorList = OfflineCache.load(m.id, "conductors", as: [WireConductorOverview].self) ?? []
        let sheet = Connection(machine: m)
        sheet.sendOnly = true
        sheet.loadKeptList()
        XCTAssertEqual(outline(sheet), [
            "conductor wepush-portal", "pinned shop", "favorite fav", "chat loose",
            "project Tab -> its list",
            "project wepush-portal -> root", "  branch branch", "  branch none",
            "project wepush-app -> app", "  loose fav", "  loose app",
            "project shop -> its list"])
        // The other workspace.
        sheet.selectSpace("hobby")
        defer { UserDefaults.standard.removeObject(forKey: "space.active.\(m.id)") }
        XCTAssertEqual(outline(sheet), ["conductor landing", "chat loose-hobby", "project landing -> site"])
        app.selectSpace("hobby")
        XCTAssertEqual(app.conductorSectionRows.map(\.name), ["landing"])
        XCTAssertEqual(app.looseChats.map(\.id), sheet.looseChats.map(\.id))
    }

    func testAgentsAreListedInTheirGroupsWithoutTheClosedOnes() async throws {
        let m = machine()
        defer { OfflineCache.remove(m.id) }
        try await keep(m)
        let c = Connection(machine: m)
        c.loadKeptList()
        let groups = c.agentGroups(of: c.conductorSectionRows[0])
        XCTAssertEqual(groups.map(\.title), ["Needs you"])
        XCTAssertEqual(groups[0].agents.map(\.chatId), ["a1"])
    }

    func testAPlaceIsFoundAgainByWhatWasKept() async throws {
        let m = machine()
        defer { OfflineCache.remove(m.id) }
        try await keep(m)
        let c = Connection(machine: m)
        c.loadKeptList()
        // As builds before kept a Conductor.
        let main = try XCTUnwrap(c.place(id: m.id + "|m-portal"))
        XCTAssertEqual(main.kind, .conductor)
        XCTAssertEqual(main.words, "wepush-portal's Conductor")
        let agent = try XCTUnwrap(c.place(id: m.id + "|a1"))
        XCTAssertEqual(agent.kind, .agent)
        XCTAssertEqual(agent.words, "“Fix header”")
        let portal = try XCTUnwrap(c.flatProjects.first), computer = try XCTUnwrap(c.computerProject)
        for new in [c.newChatPlace(in: portal), c.newChatPlace(in: computer), c.newChatPlace(in: computer, space: "hobby")] {
            XCTAssertEqual(c.place(id: new.id), new)
        }
        XCTAssertEqual(c.newChatPlace(in: portal).words, "a new chat in wepush-portal")
        XCTAssertEqual(c.newChatPlace(in: computer).words, "a new chat")
        XCTAssertEqual(c.newChatPlace(in: computer).spaceId, "work")
        // Gone, closed, or another Mac's.
        XCTAssertNil(c.place(id: m.id + "|gone"))
        XCTAssertNil(c.place(id: m.id + "|a2"))
        XCTAssertNil(c.place(id: "other|m-portal"))
        // Never used: the Conductor of the project that moved last.
        XCTAssertEqual(c.busiestPlace()?.place.chatId, "m-site")
    }

    func testSearchFindsEveryKindInEveryWorkspace() async throws {
        let m = machine()
        defer { OfflineCache.remove(m.id) }
        try await keep(m)
        let c = Connection(machine: m)
        c.loadKeptList()
        XCTAssertEqual(c.places(matching: "land").conductors.map(\.title), ["landing"])
        XCTAssertEqual(c.places(matching: "land").projects.map(\.name), ["landing"])
        XCTAssertEqual(c.places(matching: "guitar").chats.map(\.id), ["loose-hobby"])
        XCTAssertEqual(c.places(matching: "portal header").agents.map(\.id), ["a1"])
        XCTAssertEqual(c.places(matching: "#12").agents.map(\.id), ["a1"])
        XCTAssertTrue(c.places(matching: "old agent").agents.isEmpty)
        XCTAssertTrue(c.places(matching: "  ").chats.isEmpty)
    }

    /// Updated and shared before the app was opened: the older, shorter list stands in.
    func testTheOlderListStandsInUntilTheAppHasRun() throws {
        guard ShareInbox.dir != nil else { throw XCTSkip("no app group in this test host") }
        let m = machine()
        ShareSnapshot.update(machine: .init(id: m.id, name: "Mac", workspaces: [.init(id: "w", name: "api", groupId: "f", spaceId: "s")],
                                            chats: [.init(id: "c", workspaceId: "w", title: "Hi", updatedAt: 1), .init(id: "m", workspaceId: "w", updatedAt: 2, conductor: "main"),
                                                    .init(id: "l", workspaceId: "__desktop_chat__", title: "Loose", updatedAt: 3)],
                                            groups: [.init(id: "f", name: "__flat")], spaces: [.init(id: "s", name: "Work")]))
        defer { ShareSnapshot.remove(machineId: m.id) }
        let c = Connection(machine: m)
        XCTAssertTrue(c.tree.isEmpty)
        c.loadKeptList()
        XCTAssertEqual(outline(c), ["conductor api", "chat l", "project api -> c"])
    }

    /// The folds, the workspace and what is read cross to the sheet; nothing crosses back.
    func testHowTheListWasLeftIsLent() throws {
        guard UserDefaults(suiteName: ShareInbox.groupId) != nil else { throw XCTSkip("no app group in this test host") }
        let app = try XCTUnwrap(UserDefaults(suiteName: "look-app")), sheet = try XCTUnwrap(UserDefaults(suiteName: "look-sheet"))
        defer { app.removePersistentDomain(forName: "look-app"); sheet.removePersistentDomain(forName: "look-sheet"); ListLook.lend("mm", from: .standard); ListLook.forget("mm") }
        app.set("a\u{1}b", forKey: "sidebar.foldedProjects")
        app.set("hobby", forKey: "space.active.mm")
        app.set(["c": 5.0], forKey: "seen:mm")
        sheet.set(true, forKey: "sidebar.chatsCollapsed")
        ListLook.lend("mm", from: app)
        ListLook.borrow("mm", to: sheet)
        XCTAssertEqual(sheet.string(forKey: "sidebar.foldedProjects"), "a\u{1}b")
        XCTAssertEqual(sheet.string(forKey: "space.active.mm"), "hobby")
        XCTAssertEqual(sheet.dictionary(forKey: "seen:mm") as? [String: Double], ["c": 5])
        XCTAssertNil(sheet.object(forKey: "sidebar.chatsCollapsed"))
    }

    func testMessagePutsTheNoteAboveWhatWasShared() {
        XCTAssertEqual(ShareInbox.message(note: " look at this ", shared: "https://example.com"), "look at this\n\nhttps://example.com")
        XCTAssertEqual(ShareInbox.message(note: "", shared: "https://example.com"), "https://example.com")
        XCTAssertEqual(ShareInbox.message(note: "only words", shared: ""), "only words")
    }

    func testQueuedItemRoundTripsItsFilesAndPlace() throws {
        guard ShareInbox.dir != nil else { throw XCTSkip("no app group in this test host") }
        let item = try XCTUnwrap(ShareInbox.save(
            text: "https://example.com", imageDatas: [Data([1, 2, 3])], sharedFiles: [(name: "brief.pdf", data: Data([9]))],
            destination: .init(id: "", text: "", imageFile: nil, ts: 0, machineId: "mac", workspaceId: "w", chatId: "m", note: "n", conductor: true, spaceId: "s", place: "“X”")))
        defer { ShareInbox.remove(item) }
        let back = try XCTUnwrap(ShareInbox.items().first { $0.id == item.id })
        XCTAssertEqual(back.conductor, true)
        XCTAssertEqual(back.chatId, "m")
        XCTAssertEqual(back.spaceId, "s")
        XCTAssertEqual(back.place, "“X”")
        XCTAssertEqual(ShareInbox.fileDatas(back).map(\.name), ["brief.pdf"])
        XCTAssertEqual(ShareInbox.imageDatas(back), [Data([1, 2, 3])])
        XCTAssertEqual(ShareDelivery.localId(back, chat: "any"), "share-" + item.id)
        // Sent by the app meanwhile: writing its destination must not bring it back.
        ShareInbox.remove(item)
        ShareInbox.update(back)
        XCTAssertFalse(ShareInbox.items().contains { $0.id == item.id })
    }
}
