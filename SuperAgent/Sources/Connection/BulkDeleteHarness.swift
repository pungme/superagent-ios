#if DEBUG
import Foundation

/// `-bulkDelete` with `-sidebarHarness`: a stand-in Mac asks to delete closed agents, checks them, takes the answer
/// and lets it be undone, with the same frames a real Mac sends. `-bulkDeleteAnswered`: it is cancelled on the Mac
/// after two seconds. Nothing real is behind it.
extension Connection {
    static let harnessBulkId = "bulk-harness"

    func harnessBulkStart() {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-bulkDelete") else { return }
        let names = ["WD-284 Tighten the hero copy", "Darken the footer", "WD-301 Fix the invoice rounding", "Investigate the slow search",
                     "Fix the flaky auth test", "Release notes for 2.1.4", "Sidebar pinned chats keep their icon",
                     "Relay reconnect after sleep", "Board card images on iPad", "Usage popover bars"]
        let day = 86_400_000.0
        let items = (0..<33).map { i in
            WireBulkItem(chatId: "bd\(i)", ticket: 101 + i, title: names[i % names.count], closedAt: Date.now.timeIntervalSince1970 * 1000 - Double(i) * day,
                         outcome: i == 0 ? "refuse" : i < 8 ? "tick" : "go", flag: i == 0 ? "still running" : i < 8 ? "2 commits not on main" : nil)
        }
        bulkDelete.apply(.ask(WireBulkAsk(requestId: Self.harnessBulkId, workspaceId: "w-site", filter: "closed", by: "agent", items: items, missing: [],
                                          projectEdits: .init(count: 9, files: ["app/src/Sidebar.tsx", "app/src/main.css"], beforeAgents: true))))
        if args.contains("-bulkDeleteAnswered") {
            Task {
                try? await Task.sleep(for: .seconds(4))
                bulkDelete.apply(.settled(requestId: Self.harnessBulkId, how: "cancelled"))
            }
        }
    }

    func harnessBulkCheck(_ id: String) async {
        for i in 0..<7 {
            bulkDelete.apply(.progress(requestId: id, .init(done: i, total: 7)))
            try? await Task.sleep(for: .milliseconds(350))
        }
        let found = (1..<8).map { i in
            WireBulkFound(chatId: "bd\(i)", verdict: i < 3 ? "ask" : "clear",
                          words: i < 3 ? "It made \(i + 1) files that never reached your main code. Saved first on the branch rescue/\(101 + i)-work, so nothing is lost."
                              : "Its work is already on main.",
                          details: i < 3 ? ["src/footer.css", "src/theme.ts", "Saved on rescue/\(101 + i)-work"] : [], recommend: i < 3 ? "delete" : nil)
        }
        bulkDelete.apply(.sorted(requestId: id, items: found, failed: false))
    }

    func harnessBulkAnswer(_ id: String, ids: [String]?) -> BulkAnswer {
        guard let ask = bulkDelete.asks.first(where: { $0.requestId == id }) else { return .gone }
        bulkDelete.apply(.settled(requestId: id, how: ids == nil ? "cancelled" : "confirmed"))
        guard let ids else { return .sent }
        let all = ask.items.filter { $0.outcome == "go" }.map(\.chatId) + ids
        bulkDelete.apply(.pending(WireBulkUndo(batchId: id + "-b", workspaceId: ask.workspaceId, ids: all, ms: 8000)))
        Task {
            try? await Task.sleep(for: .seconds(8))
            guard bulkDelete.note?.undo == id + "-b" else { return }
            bulkDelete.apply(.done(batchId: id + "-b", undone: false, removed: all.count, kept: 0, label: nil))
        }
        return .sent
    }

    func harnessBulkUndo(_ batchId: String) -> Bool {
        guard bulkDelete.note?.undo == batchId else { return false }
        bulkDelete.apply(.done(batchId: batchId, undone: true, removed: 0, kept: 0, label: nil))
        return true
    }
}
#endif
